# -*- coding: utf-8 -*-
"""实盘/模拟盘通用动态链式网格引擎（与 QuantMobile App 规则完全同步）。

已定型规则：
  1. 开仓优先跳 3 格找空位 + 单价硬上限 <= 2 笔
  2. 止盈同价合并排队上限 <= 3 笔（超出才外推 1 tick）
  3. 随持仓自动调档（做多 7/6→7/7→6/7→5/7→5/8，做空支持对称镜像）
  4. 被套步长放大（50/60/70/80/90% 开仓步长 +1~+5 tick，止盈间距不变）
  5. 90% 滚动移单（低仓 <10%/≥15%，满仓 ≥90%/≤85%，盈利池达标搬最浅套单）
  6. 真空重排（持仓占比 <= rearrange_max_occ 且 60~90s 无成交 + 上下 8tick 真空，拉远端开仓单接链）
  7. 默认计划持仓：p2705/y2705 100手 2t(4点)；白银 ag2703 25手（平衡版）+ ATR15m/万分比自适应步长止盈 + 5d/25d均线体制过滤 + 25%估值帽 + 6%浮亏熔断
  8. 收盘前 1 分钟自动撤单待机并重置真空计时（10:14 / 11:29 / 14:59 / 22:59 / 贵金属 02:29），收盘前10分钟只平不开
  9. 补齐 DCE.y2705 做多/做空策略，移除 rb2705
 10. 实盘安全栓：涨跌停板校验（B5防连拒熔断）、SHFE/INE 平今平昨区分、可平量校验、跳空冻结、异步撤单互斥
"""

from __future__ import annotations

import json
import math
import os
import threading
import time
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Callable, Dict, List, Optional, Tuple


def safe_float(val: Any, default: float = 0.0) -> float:
    try:
        f = float(val)
        return default if (math.isnan(f) or math.isinf(f)) else f
    except (TypeError, ValueError):
        return default


def opt_float(val: Any) -> Optional[float]:
    try:
        f = float(val)
        return None if (math.isnan(f) or math.isinf(f)) else f
    except (TypeError, ValueError):
        return None


def safe_int(val: Any, default: int = 0) -> int:
    try:
        f = float(val)
        return default if (math.isnan(f) or math.isinf(f)) else int(f)
    except (TypeError, ValueError):
        return default


def round_to_tick(price: float, tick: float) -> float:
    if tick <= 0:
        return round(price, 4)
    return round(round(price / tick) * tick, 6)


def normalize_ui_symbol(sym: str) -> str:
    s = str(sym or "").strip()
    if s == "DCE.SPC y2705&p2705":
        return "SPC y2705&p2705"
    return s


def resolve_tq_symbol(sym: str) -> str:
    s = str(sym or "").strip()
    if s == "SPC y2705&p2705":
        return "DCE.SPC y2705&p2705"
    return s


def is_in_call_auction(dt: Optional[datetime] = None) -> bool:
    """08:59-09:01 与 20:59-21:01 集合竞价及开盘首分钟严格禁报新单"""
    now = dt or datetime.now()
    hm = now.hour * 100 + now.minute
    return (859 <= hm < 901) or (2059 <= hm < 2101)


def is_in_trading_session(symbol: str, dt: Optional[datetime] = None) -> bool:
    """国内期货交易时段（提前 1 分钟截止，留足撤单窗口）。"""
    now = dt or datetime.now()
    wd = now.weekday()  # Mon=0 .. Sun=6
    hm = now.hour * 100 + now.minute
    low = symbol.lower()
    is_metal = ("ag" in low) or ("au" in low)

    if wd == 6:  # Sunday: closed all day
        return False
    if wd == 5:  # Saturday: only Friday night-session tail 00:00-02:29 for precious metals
        return is_metal and (0 <= hm < 229)

    # Mon..Fri daytime
    if "cffex." in low:
        return (930 <= hm < 1129) or (1300 <= hm < 1459)
    is_day = (900 <= hm < 1014) or (1030 <= hm < 1129) or (1330 <= hm < 1459)
    if is_day:
        return True

    # Night session
    if "gfex." in low:
        return False
    if is_metal:
        # Tue..Fri 00:00-02:29 (Mon 00:00-02:29 is closed because Sun has no night session)
        if wd >= 1 and 0 <= hm < 229:
            return True
        return hm >= 2100
    return 2100 <= hm < 2259


@dataclass
class DynamicGridEntry:
    id: int
    entry_price: float
    target_close_price: float
    volume: int
    tp_order_id: Optional[str] = None
    tp_price: Optional[float] = None
    tp_cancelling: bool = False

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "entry_price": self.entry_price,
            "target_close_price": self.target_close_price,
            "volume": self.volume,
            "tp_order_id": self.tp_order_id,
            "tp_price": self.tp_price,
        }

    @classmethod
    def from_dict(cls, d: Dict[str, Any]) -> "DynamicGridEntry":
        return cls(
            id=safe_int(d.get("id"), 1),
            entry_price=safe_float(d.get("entry_price")),
            target_close_price=safe_float(d.get("target_close_price")),
            volume=max(1, safe_int(d.get("volume"), 1)),
            tp_order_id=d.get("tp_order_id"),
            tp_price=opt_float(d.get("tp_price")),
            tp_cancelling=False,
        )


@dataclass
class DynamicGridStrategy:
    id: str
    symbol: str
    name: str
    direction: str  # "Long" | "Short"
    plan_lots: int = 100
    lots_per_order: int = 1
    grid_step_points: int = 4
    sell_gap: int = 7
    buy_gap: int = 5
    gear_enable: bool = True
    step_widen_enable: bool = True
    roll_enable: bool = True
    roll_pool_pct: int = 100
    roll_deposit_pct: int = 100
    rearrange_enable: bool = True
    rearrange_full_enable: bool = False
    no_fill_rearrange_sec: int = 60
    auto_session_enable: bool = True
    px_floor: Optional[float] = None
    px_ceil: Optional[float] = None
    active: bool = False
    stealth_open: bool = True
    flow_dodge_ticks: int = 6
    breakdown_pause_enable: bool = True
    overbought_guard_enable: bool = True
    # 白银及高波动品种增强风控/自适应参数（默认关闭以保持 p2705/y2705 原规则完全不变）
    symmetric_short_gear: bool = False
    wide_gear_scale: float = 1.0
    step_bps: float = 0.0
    tp_gap_bps: float = 0.0
    refill_gap_bps: float = 0.0
    atr_step_mult: float = 0.0
    atr_tp_mult: float = 0.0
    atr_rf_mult: float = 0.0
    atr_flow_mult: float = 0.0
    rearrange_max_occ: float = 1.0
    recenter_with_step: bool = False
    ema_fast_15m: int = 0
    ema_slow_15m: int = 0
    trend_band_bps: float = 0.0
    trend_open_filter: bool = False
    bubble_cap_pct: float = 0.0
    port_stop_bps: float = 0.0
    stop_cooldown_min: int = 120
    stop_wait_trend: bool = False
    gap_freeze_bps: float = 0.0
    gap_freeze_min: int = 20
    pre_close_no_open_min: int = 0
    keep_active_after_close: bool = False
    step_widen_scale: float = 1.0
    gamma_tp_ratio: float = 0.0
    opt_symbol: str = ""
    opt_lots: int = 0
    opt_call_symbol: str = ""
    opt_call_lots: int = 0
    opt_auto_enable: bool = False
    opt_roll_up_pct: float = 4.0
    opt_trim_price: float = 0.0
    opt_trim_pct: int = 50
    opt_trimmed: bool = False
    vac_pts: float = 0.0
    trend_mode: str = "pause"
    position_mode: str = "normal"
    max_margin_cny: float = 0.0

    # Runtime state
    next_open_price: float = 0.0
    active_sell_gap: int = 7
    active_buy_gap: int = 6
    effective_step_ticks: int = 4
    entries: List[DynamicGridEntry] = field(default_factory=list)
    pair_count: int = 0
    realized_points: float = 0.0
    roll_acc_pts: float = 0.0
    roll_need_pts: float = 0.0
    roll_side: str = ""
    roll_count: int = 0
    rearrange_count: int = 0
    last_fill_ms: int = 0
    last_rearrange_ms: int = 0
    last_roll_ms: int = 0
    last_event: str = ""

    # Gateway order tracking
    open_order_id: Optional[str] = None
    open_order_price: Optional[float] = None
    open_cancelling: bool = False
    stop_order_id: Optional[str] = None
    emergency_flattening: bool = False
    reject_streak: int = 0
    last_retry_ts: float = 0.0
    flow_hold_until: float = 0.0
    gap_hold_until: float = 0.0
    stop_hold_until: float = 0.0
    port_stop_count: int = 0
    reconciled_on_start: bool = False
    breakdown_paused: bool = False
    overbought_paused: bool = False
    trend_paused: bool = False
    bubble_paused: bool = False

    @property
    def held_lots(self) -> int:
        return sum(e.volume for e in self.entries)

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "symbol": self.symbol,
            "name": self.name,
            "direction": self.direction,
            "plan_lots": self.plan_lots,
            "lots_per_order": self.lots_per_order,
            "grid_step_points": self.grid_step_points,
            "sell_gap": self.sell_gap,
            "buy_gap": self.buy_gap,
            "gear_enable": self.gear_enable,
            "step_widen_enable": self.step_widen_enable,
            "roll_enable": self.roll_enable,
            "roll_pool_pct": self.roll_pool_pct,
            "roll_deposit_pct": self.roll_deposit_pct,
            "rearrange_enable": self.rearrange_enable,
            "rearrange_full_enable": self.rearrange_full_enable,
            "no_fill_rearrange_sec": self.no_fill_rearrange_sec,
            "auto_session_enable": self.auto_session_enable,
            "px_floor": self.px_floor,
            "px_ceil": self.px_ceil,
            "active": self.active,
            "stealth_open": self.stealth_open,
            "flow_dodge_ticks": self.flow_dodge_ticks,
            "breakdown_pause_enable": self.breakdown_pause_enable,
            "breakdown_paused": self.breakdown_paused,
            "overbought_guard_enable": self.overbought_guard_enable,
            "overbought_paused": self.overbought_paused,
            "symmetric_short_gear": self.symmetric_short_gear,
            "wide_gear_scale": self.wide_gear_scale,
            "step_bps": self.step_bps,
            "tp_gap_bps": self.tp_gap_bps,
            "refill_gap_bps": self.refill_gap_bps,
            "atr_step_mult": self.atr_step_mult,
            "atr_tp_mult": self.atr_tp_mult,
            "atr_rf_mult": self.atr_rf_mult,
            "atr_flow_mult": self.atr_flow_mult,
            "rearrange_max_occ": self.rearrange_max_occ,
            "recenter_with_step": self.recenter_with_step,
            "ema_fast_15m": self.ema_fast_15m,
            "ema_slow_15m": self.ema_slow_15m,
            "trend_band_bps": self.trend_band_bps,
            "trend_open_filter": self.trend_open_filter,
            "bubble_cap_pct": self.bubble_cap_pct,
            "port_stop_bps": self.port_stop_bps,
            "stop_cooldown_min": self.stop_cooldown_min,
            "stop_wait_trend": self.stop_wait_trend,
            "gap_freeze_bps": self.gap_freeze_bps,
            "gap_freeze_min": self.gap_freeze_min,
            "pre_close_no_open_min": self.pre_close_no_open_min,
            "keep_active_after_close": self.keep_active_after_close,
            "step_widen_scale": self.step_widen_scale,
            "gamma_tp_ratio": self.gamma_tp_ratio,
            "opt_symbol": self.opt_symbol,
            "opt_lots": self.opt_lots,
            "opt_call_symbol": self.opt_call_symbol,
            "opt_call_lots": self.opt_call_lots,
            "opt_auto_enable": self.opt_auto_enable,
            "opt_roll_up_pct": self.opt_roll_up_pct,
            "opt_trim_price": self.opt_trim_price,
            "opt_trim_pct": self.opt_trim_pct,
            "opt_trimmed": self.opt_trimmed,
            "vac_pts": self.vac_pts,
            "trend_mode": self.trend_mode,
            "position_mode": self.position_mode,
            "max_margin_cny": self.max_margin_cny,
            "trend_paused": self.trend_paused,
            "bubble_paused": self.bubble_paused,
            "port_stop_count": self.port_stop_count,
            "next_open_price": self.next_open_price,
            "active_sell_gap": self.active_sell_gap,
            "active_buy_gap": self.active_buy_gap,
            "effective_step_ticks": self.effective_step_ticks,
            "entries": [e.to_dict() for e in self.entries],
            "pair_count": self.pair_count,
            "realized_points": round(self.realized_points, 4),
            "roll_acc_pts": round(self.roll_acc_pts, 4),
            "roll_need_pts": round(self.roll_need_pts, 4),
            "roll_side": self.roll_side,
            "roll_count": self.roll_count,
            "rearrange_count": self.rearrange_count,
            "last_fill_ms": self.last_fill_ms,
            "last_rearrange_ms": self.last_rearrange_ms,
            "last_roll_ms": self.last_roll_ms,
            "last_event": self.last_event,
            "flow_hold_rem_sec": max(0, int(round(self.flow_hold_until - time.time()))),
            "open_order_id": self.open_order_id,
            "open_order_price": self.open_order_price,
        }

    @classmethod
    def from_dict(cls, d: Dict[str, Any]) -> "DynamicGridStrategy":
        direction = "Short" if str(d.get("direction", "Long")).lower() == "short" else "Long"
        entries_raw = d.get("entries") or []
        entries = [DynamicGridEntry.from_dict(e) for e in entries_raw if isinstance(e, dict)]
        g = cls(
            id=str(d.get("id") or ""),
            symbol=normalize_ui_symbol(str(d.get("symbol") or "DCE.p2705")),
            name=str(d.get("name") or ""),
            direction=direction,
            plan_lots=max(0, safe_int(d.get("plan_lots", d.get("planLots")), 100)),
            lots_per_order=max(1, safe_int(d.get("lots_per_order", d.get("lotsPerOrder")), 1)),
            grid_step_points=max(1, safe_int(d.get("grid_step_points", d.get("gridStepPoints")), 4)),
            sell_gap=max(1, safe_int(d.get("sell_gap", d.get("sellGap")), 7)),
            buy_gap=max(1, safe_int(d.get("buy_gap", d.get("buyGap")), 5)),
            gear_enable=bool(d.get("gear_enable", d.get("gearEnable", True))),
            step_widen_enable=bool(d.get("step_widen_enable", d.get("stepWidenEnable", True))),
            roll_enable=bool(d.get("roll_enable", d.get("rollEnable", True))),
            roll_pool_pct=max(0, min(100, safe_int(d.get("roll_pool_pct", d.get("rollPoolPct")), 100))),
            roll_deposit_pct=max(0, min(100, safe_int(d.get("roll_deposit_pct", d.get("rollDepositPct")), 100))),
            rearrange_enable=bool(d.get("rearrange_enable", d.get("rearrangeEnable", True))),
            rearrange_full_enable=bool(d.get("rearrange_full_enable", d.get("rearrangeFullEnable", False))),
            no_fill_rearrange_sec=max(5, safe_int(d.get("no_fill_rearrange_sec", d.get("noFillRearrangeSec")), 60)),
            auto_session_enable=bool(d.get("auto_session_enable", d.get("autoSessionEnable", True))),
            px_floor=opt_float(d.get("px_floor", d.get("pxFloor"))),
            px_ceil=opt_float(d.get("px_ceil", d.get("pxCeil"))),
            active=bool(d.get("active", False)),
            stealth_open=bool(d.get("stealth_open", d.get("stealthOpen", True))),
            flow_dodge_ticks=max(1, safe_int(d.get("flow_dodge_ticks", d.get("flowDodgeTicks")), 6)),
            breakdown_pause_enable=bool(d.get("breakdown_pause_enable", d.get("breakdownPauseEnable", True))),
            overbought_guard_enable=bool(d.get("overbought_guard_enable", d.get("overboughtGuardEnable", True))),
            symmetric_short_gear=bool(d.get("symmetric_short_gear", d.get("symmetricShortGear", False))),
            wide_gear_scale=max(0.5, safe_float(d.get("wide_gear_scale", d.get("wideGearScale")), 1.0)),
            step_bps=max(0.0, safe_float(d.get("step_bps", d.get("stepBps")), 0.0)),
            tp_gap_bps=max(0.0, safe_float(d.get("tp_gap_bps", d.get("tpGapBps")), 0.0)),
            refill_gap_bps=max(0.0, safe_float(d.get("refill_gap_bps", d.get("refillGapBps")), 0.0)),
            atr_step_mult=max(0.0, safe_float(d.get("atr_step_mult", d.get("atrStepMult")), 0.0)),
            atr_tp_mult=max(0.0, safe_float(d.get("atr_tp_mult", d.get("atrTpMult")), 0.0)),
            atr_rf_mult=max(0.0, safe_float(d.get("atr_rf_mult", d.get("atrRfMult")), 0.0)),
            atr_flow_mult=max(0.0, safe_float(d.get("atr_flow_mult", d.get("atrFlowMult")), 0.0)),
            rearrange_max_occ=max(0.0, min(1.0, safe_float(d.get("rearrange_max_occ", d.get("rearrangeMaxOcc")), 1.0))),
            recenter_with_step=bool(d.get("recenter_with_step", d.get("recenterWithStep", False))),
            ema_fast_15m=max(0, safe_int(d.get("ema_fast_15m", d.get("emaFast15m")), 0)),
            ema_slow_15m=max(0, safe_int(d.get("ema_slow_15m", d.get("emaSlow15m")), 0)),
            trend_band_bps=max(0.0, safe_float(d.get("trend_band_bps", d.get("trendBandBps")), 0.0)),
            trend_open_filter=bool(d.get("trend_open_filter", d.get("trendOpenFilter", False))),
            bubble_cap_pct=max(0.0, safe_float(d.get("bubble_cap_pct", d.get("bubbleCapPct")), 0.0)),
            port_stop_bps=max(0.0, safe_float(d.get("port_stop_bps", d.get("portStopBps")), 0.0)),
            stop_cooldown_min=max(1, safe_int(d.get("stop_cooldown_min", d.get("stopCooldownMin")), 120)),
            stop_wait_trend=bool(d.get("stop_wait_trend", d.get("stopWaitTrend", False))),
            gap_freeze_bps=max(0.0, safe_float(d.get("gap_freeze_bps", d.get("gapFreezeBps")), 0.0)),
            gap_freeze_min=max(0, safe_int(d.get("gap_freeze_min", d.get("gapFreezeMin")), 20)),
            pre_close_no_open_min=max(0, safe_int(d.get("pre_close_no_open_min", d.get("preCloseNoOpenMin")), 0)),
            keep_active_after_close=bool(d.get("keep_active_after_close", d.get("keepActiveAfterClose", False))),
            step_widen_scale=max(0.0, safe_float(d.get("step_widen_scale", d.get("stepWidenScale")), 1.0)),
            gamma_tp_ratio=max(0.0, safe_float(d.get("gamma_tp_ratio", d.get("gammaTpRatio")), 0.0)),
            opt_symbol=str(d.get("opt_symbol", d.get("optSymbol", "")) or "").strip(),
            opt_lots=max(0, safe_int(d.get("opt_lots", d.get("optLots")), 0)),
            opt_call_symbol=str(d.get("opt_call_symbol", d.get("optCallSymbol", "")) or "").strip(),
            opt_call_lots=max(0, safe_int(d.get("opt_call_lots", d.get("optCallLots")), 0)),
            opt_auto_enable=bool(d.get("opt_auto_enable", d.get("optAutoEnable", False))),
            opt_roll_up_pct=max(1.0, safe_float(d.get("opt_roll_up_pct", d.get("optRollUpPct")), 4.0)),
            opt_trim_price=max(0.0, safe_float(d.get("opt_trim_price", d.get("optTrimPrice")), 0.0)),
            opt_trim_pct=max(0, min(100, safe_int(d.get("opt_trim_pct", d.get("optTrimPct")), 50))),
            opt_trimmed=bool(d.get("opt_trimmed", d.get("optTrimmed", False))),
            vac_pts=max(0.0, safe_float(d.get("vac_pts", d.get("vacPts")), 0.0)),
            trend_mode=str(d.get("trend_mode", d.get("trendMode", "pause")) or "pause"),
            position_mode=str(d.get("position_mode", d.get("positionMode", "normal")) or "normal"),
            max_margin_cny=max(0.0, safe_float(d.get("max_margin_cny", d.get("maxMarginCny")), 0.0)),
            port_stop_count=max(0, safe_int(d.get("port_stop_count", d.get("portStopCount")), 0)),
            next_open_price=safe_float(d.get("next_open_price", d.get("nextOpenPrice")), 0.0),
            active_sell_gap=safe_int(d.get("active_sell_gap", d.get("activeSellGap")), 7 if direction == "Long" else 6),
            active_buy_gap=safe_int(d.get("active_buy_gap", d.get("activeBuyGap")), 6 if direction == "Long" else 7),
            effective_step_ticks=safe_int(d.get("effective_step_ticks", d.get("effectiveStepTicks")), 4),
            entries=entries,
            pair_count=safe_int(d.get("pair_count", d.get("pairCount")), 0),
            realized_points=safe_float(d.get("realized_points", d.get("realizedPoints")), 0.0),
            roll_acc_pts=safe_float(d.get("roll_acc_pts", d.get("rollAccPts")), 0.0),
            roll_need_pts=safe_float(d.get("roll_need_pts", d.get("rollNeedPts")), 0.0),
            roll_side=str(d.get("roll_side", d.get("rollSide")) or ""),
            roll_count=safe_int(d.get("roll_count", d.get("rollCount")), 0),
            rearrange_count=safe_int(d.get("rearrange_count", d.get("rearrangeCount")), 0),
            last_fill_ms=safe_int(d.get("last_fill_ms", d.get("lastFillMs")), 0),
            last_rearrange_ms=safe_int(d.get("last_rearrange_ms", d.get("lastRearrangeMs")), 0),
            last_roll_ms=safe_int(d.get("last_roll_ms", d.get("lastRollMs")), 0),
            last_event=str(d.get("last_event", d.get("lastEvent")) or ""),
            open_order_id=d.get("open_order_id"),
            open_order_price=opt_float(d.get("open_order_price")),
        )
        return g


DEFAULT_DYNAMIC_STRATEGIES: List[Dict[str, Any]] = [
    {
        "id": "STR_P_LONG",
        "symbol": "DCE.p2705",
        "name": "LongP2705 做多动态网格",
        "direction": "Long",
        "planLots": 40,
        "lotsPerOrder": 1,
        "gridStepPoints": 4,
        "sellGap": 8,
        "buyGap": 7,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 60,
        "autoSessionEnable": True,
        "lastEvent": "p2705 做多 · 40手 · 步长4点 · 7/8",
    },
    {
        "id": "STR_P_SHORT",
        "symbol": "DCE.p2705",
        "name": "ShortP2705 做空动态网格",
        "direction": "Short",
        "planLots": 25,
        "lotsPerOrder": 1,
        "gridStepPoints": 5,
        "sellGap": 10,
        "buyGap": 10,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 60,
        "autoSessionEnable": True,
        "lastEvent": "p2705 做空 · 25手 · 步长5点 · 10/10",
    },
    {
        "id": "STR_Y_LONG",
        "symbol": "DCE.y2705",
        "name": "LongY2705 做多动态网格",
        "direction": "Long",
        "planLots": 100,
        "lotsPerOrder": 1,
        "gridStepPoints": 4,
        "sellGap": 7,
        "buyGap": 5,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 60,
        "autoSessionEnable": True,
        "lastEvent": "y2705 专属 · 2t默认步长 · 100手",
    },
    {
        "id": "STR_Y_SHORT",
        "symbol": "DCE.y2705",
        "name": "ShortY2705 做空动态网格",
        "direction": "Short",
        "planLots": 100,
        "lotsPerOrder": 1,
        "gridStepPoints": 4,
        "sellGap": 7,
        "buyGap": 5,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 60,
        "autoSessionEnable": True,
        "lastEvent": "y2705 专属 · 2t默认步长 · 100手",
    },
    {
        "id": "STR_AG_LONG",
        "symbol": "SHFE.ag2703",
        "name": "ag2703 白银20手做多(震荡脉冲)",
        "direction": "Long",
        "planLots": 20,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 17,
        "buyGap": 12,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 90,
        "autoSessionEnable": True,
        "flowDodgeTicks": 15,
        "symmetricShortGear": True,
        "wideGearScale": 3.0,
        "stepBps": 12.5,
        "tpGapBps": 22.0,
        "refillGapBps": 15.0,
        "atrStepMult": 0.55,
        "atrTpMult": 1.10,
        "atrRfMult": 0.68,
        "atrFlowMult": 0.40,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 185,
        "emaSlow15m": 925,
        "trendBandBps": 400.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.25,
        "portStopBps": 600.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": True,
        "lastEvent": "ag2703 20手主力 · 10t/12.5bp+ATR · 底部震荡脉冲版",
    },
    {
        "id": "STR_AG_SHORT",
        "symbol": "SHFE.ag2703",
        "name": "ag2703 白银20手做空(震荡脉冲)",
        "direction": "Short",
        "planLots": 20,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 17,
        "buyGap": 12,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 90,
        "autoSessionEnable": True,
        "flowDodgeTicks": 15,
        "symmetricShortGear": True,
        "wideGearScale": 3.0,
        "stepBps": 12.5,
        "tpGapBps": 22.0,
        "refillGapBps": 15.0,
        "atrStepMult": 0.55,
        "atrTpMult": 1.10,
        "atrRfMult": 0.68,
        "atrFlowMult": 0.40,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 185,
        "emaSlow15m": 925,
        "trendBandBps": 100.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.25,
        "portStopBps": 600.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": True,
        "lastEvent": "ag2703 20手主力 · 对称档位17/12t+ATR · 底部震荡脉冲版",
    },
    {
        "id": "STR_AG15_LONG",
        "symbol": "SHFE.ag2703",
        "name": "ag2703 白银15手做多(宽格低回撤)",
        "direction": "Long",
        "planLots": 15,
        "lotsPerOrder": 1,
        "gridStepPoints": 12,
        "sellGap": 20,
        "buyGap": 14,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 90,
        "autoSessionEnable": True,
        "flowDodgeTicks": 15,
        "symmetricShortGear": True,
        "wideGearScale": 3.0,
        "stepBps": 15.0,
        "tpGapBps": 26.0,
        "refillGapBps": 18.0,
        "atrStepMult": 0.65,
        "atrTpMult": 1.30,
        "atrRfMult": 0.80,
        "atrFlowMult": 0.40,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 185,
        "emaSlow15m": 925,
        "trendBandBps": 400.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.25,
        "portStopBps": 600.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": True,
        "lastEvent": "ag2703 15手低回撤 · 12t/15bp+ATR · 底部震荡脉冲版",
    },
    {
        "id": "STR_AG15_SHORT",
        "symbol": "SHFE.ag2703",
        "name": "ag2703 白银15手做空(宽格低回撤)",
        "direction": "Short",
        "planLots": 15,
        "lotsPerOrder": 1,
        "gridStepPoints": 12,
        "sellGap": 20,
        "buyGap": 14,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 90,
        "autoSessionEnable": True,
        "flowDodgeTicks": 15,
        "symmetricShortGear": True,
        "wideGearScale": 3.0,
        "stepBps": 15.0,
        "tpGapBps": 26.0,
        "refillGapBps": 18.0,
        "atrStepMult": 0.65,
        "atrTpMult": 1.30,
        "atrRfMult": 0.80,
        "atrFlowMult": 0.40,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 185,
        "emaSlow15m": 925,
        "trendBandBps": 100.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.25,
        "portStopBps": 600.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": True,
        "lastEvent": "ag2703 15手低回撤 · 对称档位20/14t+ATR · 底部震荡脉冲版",
    },
    {
        "id": "STR_LC_LONG",
        "symbol": "GFEX.lc2705",
        "name": "碳酸锂 lc2705 做多(10手)",
        "direction": "Long",
        "planLots": 10,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 18,
        "buyGap": 14,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": False,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 180,
        "autoSessionEnable": True,
        "flowDodgeTicks": 12,
        "symmetricShortGear": True,
        "wideGearScale": 2.0,
        "stepBps": 45.0,
        "tpGapBps": 80.0,
        "refillGapBps": 60.0,
        "atrStepMult": 0.45,
        "atrTpMult": 0.80,
        "atrRfMult": 0.60,
        "atrFlowMult": 0.20,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 12,
        "emaSlow15m": 36,
        "trendBandBps": 25.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.02,
        "portStopBps": 800.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 120.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 15,
        "keepActiveAfterClose": False,
        "lastEvent": "lc2705 10手稳健预设 · 45/80/60bp+ATR+8%熔断 · 禁用重排+尾盘15m只平",
    },
    {
        "id": "STR_LC_SHORT",
        "symbol": "GFEX.lc2705",
        "name": "碳酸锂 lc2705 做空(10手)",
        "direction": "Short",
        "planLots": 10,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 18,
        "buyGap": 14,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": False,
        "rearrangeFullEnable": False,
        "noFillRearrangeSec": 180,
        "autoSessionEnable": True,
        "flowDodgeTicks": 12,
        "symmetricShortGear": True,
        "wideGearScale": 2.0,
        "stepBps": 45.0,
        "tpGapBps": 80.0,
        "refillGapBps": 60.0,
        "atrStepMult": 0.45,
        "atrTpMult": 0.80,
        "atrRfMult": 0.60,
        "atrFlowMult": 0.20,
        "rearrangeMaxOcc": 0.20,
        "recenterWithStep": True,
        "emaFast15m": 12,
        "emaSlow15m": 36,
        "trendBandBps": 25.0,
        "trendOpenFilter": True,
        "bubbleCapPct": 0.02,
        "portStopBps": 800.0,
        "stopCooldownMin": 120,
        "stopWaitTrend": True,
        "gapFreezeBps": 120.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 15,
        "keepActiveAfterClose": False,
        "lastEvent": "lc2705 10手稳健预设 · 45/80/60bp+ATR+8%熔断 · 禁用重排+尾盘15m只平",
    },
    {
        "id": "STR_IM_C1_LONG",
        "symbol": "CFFEX.IM2703",
        "name": "组合1 IM多(10手·日内)",
        "direction": "Long",
        "planLots": 10,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 175,
        "buyGap": 125,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 25.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 30.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 50,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 80.0,
        "atrStepMult": 1.40,
        "atrTpMult": 1.10,
        "atrRfMult": 0.75,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 35.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 0.0,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": False,
        "positionMode": "intraday",
        "lastEvent": "组合1 IM多10手(intraday) · 80bp+1.4ATR · 35bp均线过滤",
    },
    {
        "id": "STR_IC_C1_SHORT",
        "symbol": "CFFEX.IC2703",
        "name": "组合1 IC空(4手·零平今)",
        "direction": "Short",
        "planLots": 4,
        "lotsPerOrder": 1,
        "gridStepPoints": 11,
        "sellGap": 175,
        "buyGap": 120,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 25.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 30.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 45,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 90.0,
        "atrStepMult": 1.50,
        "atrTpMult": 1.10,
        "atrRfMult": 0.75,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 90.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 350.0,
        "stopCooldownMin": 240,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": True,
        "positionMode": "zero_ct",
        "lastEvent": "组合1 IC空4手(zero_ct零平今) · 90bp+3.5%熔断",
    },
    {
        "id": "STR_IM_C2_LONG",
        "symbol": "CFFEX.IM2703",
        "name": "组合2 IM平衡多(10手·日内)",
        "direction": "Long",
        "planLots": 10,
        "lotsPerOrder": 1,
        "gridStepPoints": 10,
        "sellGap": 175,
        "buyGap": 125,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 25.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 30.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 50,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 80.0,
        "atrStepMult": 1.40,
        "atrTpMult": 1.10,
        "atrRfMult": 0.75,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 35.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 0.0,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": False,
        "positionMode": "intraday",
        "lastEvent": "组合2 IM平衡多10手(intraday)",
    },
    {
        "id": "STR_IM_C2_SHORT",
        "symbol": "CFFEX.IM2703",
        "name": "组合2 IM平衡空(6手·日内)",
        "direction": "Short",
        "planLots": 6,
        "lotsPerOrder": 1,
        "gridStepPoints": 12,
        "sellGap": 200,
        "buyGap": 140,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 25.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 36.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 50,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 85.0,
        "atrStepMult": 1.50,
        "atrTpMult": 1.15,
        "atrRfMult": 0.80,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 90.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 350.0,
        "stopCooldownMin": 240,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": False,
        "positionMode": "intraday",
        "lastEvent": "组合2 IM平衡空6手(intraday) · 85bp+3.5%熔断",
    },
    {
        "id": "STR_IM_C3_LONG",
        "symbol": "CFFEX.IM2703",
        "name": "组合3 IM低回撤多(10手·日内)",
        "direction": "Long",
        "planLots": 10,
        "lotsPerOrder": 1,
        "gridStepPoints": 11,
        "sellGap": 190,
        "buyGap": 130,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 35.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 33.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 50,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 100.0,
        "atrStepMult": 1.60,
        "atrTpMult": 1.10,
        "atrRfMult": 0.75,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 35.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 0.0,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": False,
        "positionMode": "zero_ct",
        "maxMarginCny": 1500000.0,
        "lastEvent": "组合3 IM低回撤多10手(zero_ct) · 100bp+1.6ATR+W35",
    },
    {
        "id": "STR_IM_C3_SHORT",
        "symbol": "CFFEX.IM2703",
        "name": "组合3 IM低回撤空(6手·日内)",
        "direction": "Short",
        "planLots": 6,
        "lotsPerOrder": 1,
        "gridStepPoints": 12,
        "sellGap": 200,
        "buyGap": 140,
        "active": False,
        "stealthOpen": True,
        "gearEnable": True,
        "stepWidenEnable": True,
        "stepWidenScale": 25.0,
        "wideGearScale": 10.0,
        "symmetricShortGear": True,
        "rollEnable": True,
        "rollPoolPct": 100,
        "rearrangeEnable": True,
        "rearrangeFullEnable": False,
        "rearrangeMaxOcc": 0.0,
        "noFillRearrangeSec": 90,
        "recenterWithStep": True,
        "vacPts": 36.0,
        "autoSessionEnable": True,
        "flowDodgeTicks": 50,
        "atrFlowMult": 0.40,
        "overboughtGuardEnable": True,
        "breakdownPauseEnable": False,
        "stepBps": 85.0,
        "atrStepMult": 1.50,
        "atrTpMult": 1.15,
        "atrRfMult": 0.80,
        "emaFast15m": 80,
        "emaSlow15m": 400,
        "trendBandBps": 90.0,
        "trendOpenFilter": True,
        "trendMode": "pause",
        "portStopBps": 350.0,
        "stopCooldownMin": 240,
        "stopWaitTrend": True,
        "gapFreezeBps": 80.0,
        "gapFreezeMin": 20,
        "preCloseNoOpenMin": 3,
        "keepActiveAfterClose": False,
        "positionMode": "zero_ct",
        "maxMarginCny": 1500000.0,
        "lastEvent": "组合3 IM低回撤空6手(zero_ct) · 85bp+3.5%熔断",
    },
]


class DynamicGridManager(object):
    """管理全部动态网格策略，按真实挂单 + 成交驱动在 TqApi 上实盘/模拟执行。"""

    def __init__(self, state_path: Optional[str] = None, strategies_json_path: Optional[str] = None) -> None:
        here = os.path.dirname(os.path.abspath(__file__))
        self.state_path = state_path or os.path.join(here, "state", "dynamic_grids_state.json")
        self.strategies_json_path = strategies_json_path or os.path.join(
            os.path.dirname(here), "preview_web", "release", "strategies.json"
        )
        self.lock = threading.RLock()
        self.state_rev: int = 1
        self.strategies: List[DynamicGridStrategy] = []
        self._entry_seq = 1
        self._adv_seq = 1
        self._order_meta: Dict[str, Dict[str, Any]] = {}
        self._known_oids: List[str] = []
        self._last_ledger_check_ts: Dict[str, float] = {}
        self._seen_trades: set[str] = set()
        self._baseline_done = False
        self._last_trades_ref: Any = None
        self._last_trades_len: int = -1
        self._flow_windows: Dict[str, List[Tuple[float, float]]] = {}
        self._flow_windows_60s: Dict[str, List[Tuple[float, float]]] = {}
        self._bars_15m: Dict[str, List[List[float]]] = {}
        self._sym_atr_15m: Dict[str, float] = {}
        self._sym_atr_prev_close: Dict[str, float] = {}
        self._sym_atr_last_bucket: Dict[str, int] = {}
        self._sym_last_quote: Dict[str, Tuple[float, float]] = {}
        self._strat_ema_state: Dict[str, Dict[str, Any]] = {}
        self._strat_last_15m_bucket: Dict[str, int] = {}
        self._info_day_key: str = ""
        self._sym_info_vol: Dict[str, int] = {}
        self._info_warn_bucket: Dict[str, int] = {}
        self._bars_15m_seed: Dict[str, List[List[float]]] = {}
        self._load_or_seed()

    def next_entry_id(self) -> int:
        eid = self._entry_seq
        self._entry_seq += 1
        return eid

    # ------------------------------------------------------------ 规则计算
    @staticmethod
    def resolve_gear(g: DynamicGridStrategy, held_lots: int) -> Tuple[int, int]:
        bs = max(1, g.sell_gap)
        bb = max(1, g.buy_gap)
        if not g.gear_enable:
            return (bs, bb)
        ratio = (held_lots / g.plan_lots) if g.plan_lots > 0 else 0.0
        if g.direction == "Long":
            if ratio >= 0.80:
                return (max(1, bs - 2), bb + 2)
            if ratio >= 0.60:
                return (max(1, bs - 2), bb + 1)
            if ratio >= 0.40:
                return (max(1, bs - 1), bb + 1)
            if ratio >= 0.20:
                return (bs, bb + 1)
            return (bs, bb)
        else:
            if ratio >= 0.80:
                return (bs + 2, max(1, bb - 2))
            if ratio >= 0.60:
                return (bs + 1, max(1, bb - 2))
            if ratio >= 0.40:
                return (bs + 1, max(1, bb - 1))
            if ratio >= 0.20:
                return (bs + 1, bb)
            return (bs, bb)

    @staticmethod
    def resolve_step_ticks(g: DynamicGridStrategy, held_lots: int) -> int:
        if not g.step_widen_enable or g.plan_lots <= 0:
            return g.grid_step_points
        ratio = held_lots / g.plan_lots
        extra = 0
        if ratio >= 0.90:
            extra = 6
        elif ratio >= 0.80:
            extra = 5
        elif ratio >= 0.70:
            extra = 4
        elif ratio >= 0.60:
            extra = 3
        elif ratio >= 0.50:
            extra = 2
        elif ratio >= 0.40:
            extra = 1
        if g.step_widen_scale != 1.0 and extra > 0:
            extra = max(1, int(round(extra * max(0.0, g.step_widen_scale))))
        return g.grid_step_points + extra

    def _base_step_pts(
        self,
        g: DynamicGridStrategy,
        ref_px: float,
        tick: float,
        tq_sym: str,
    ) -> float:
        base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
        if g.step_bps > 0 and ref_px > 0:
            base_pts = max(base_pts, max(tick, round_to_tick(ref_px * g.step_bps / 10000.0, tick)))
        atr_15m = self._sym_atr_15m.get(tq_sym)
        if g.atr_step_mult > 0 and atr_15m is not None:
            base_pts = max(base_pts, max(tick, round_to_tick(atr_15m * g.atr_step_mult, tick)))
        return base_pts

    def _widened_step_pts(
        self,
        g: DynamicGridStrategy,
        held_lots: int,
        ref_px: float,
        tick: float,
        tq_sym: str,
    ) -> Tuple[float, int]:
        base_pts = self._base_step_pts(g, ref_px, tick, tq_sym)
        extra = self.resolve_step_ticks(g, held_lots) - g.grid_step_points
        step_pts = round_to_tick(base_pts + extra * tick, tick)
        eff_label = int(round(base_pts)) + extra
        return step_pts, eff_label

    def _resolve_gear_dyn(
        self,
        g: DynamicGridStrategy,
        held_lots: int,
        ref_px: float = 0.0,
        tick: float = 1.0,
        tq_sym: str = "",
    ) -> Tuple[int, int]:
        adaptive = (
            g.tp_gap_bps > 0
            or g.refill_gap_bps > 0
            or g.atr_tp_mult > 0
            or g.atr_rf_mult > 0
            or g.symmetric_short_gear
            or g.wide_gear_scale != 1.0
        )
        if not adaptive:
            return self.resolve_gear(g, held_lots)

        is_long = g.direction == "Long"
        atr_15m = self._sym_atr_15m.get(tq_sym) if tq_sym else None
        base_tp = max(1, g.sell_gap if (is_long or g.symmetric_short_gear) else g.buy_gap)
        base_rf = max(1, g.buy_gap if (is_long or g.symmetric_short_gear) else g.sell_gap)
        if g.tp_gap_bps > 0 and ref_px > 0 and tick > 0:
            base_tp = max(2, int(round(ref_px * g.tp_gap_bps / 10000.0 / tick)))
        if g.refill_gap_bps > 0 and ref_px > 0 and tick > 0:
            base_rf = max(2, int(round(ref_px * g.refill_gap_bps / 10000.0 / tick)))
        if g.atr_tp_mult > 0 and atr_15m is not None and tick > 0:
            base_tp = max(base_tp, int(round(atr_15m * g.atr_tp_mult / tick)))
        if g.atr_rf_mult > 0 and atr_15m is not None and tick > 0:
            base_rf = max(base_rf, int(round(atr_15m * g.atr_rf_mult / tick)))

        if not g.gear_enable or g.plan_lots <= 0:
            return (base_tp, base_rf) if is_long else (base_rf, base_tp)

        ratio = held_lots / g.plan_lots
        d1 = max(1, int(round(1.0 * g.wide_gear_scale)))
        d2 = max(2, int(round(2.0 * g.wide_gear_scale)))
        min_tp = 2 if (g.tp_gap_bps > 0 or g.atr_tp_mult > 0) else 1
        if ratio >= 0.80:
            tp_g, rf_g = max(min_tp, base_tp - d2), base_rf + d2
        elif ratio >= 0.60:
            tp_g, rf_g = max(min_tp, base_tp - d2), base_rf + d1
        elif ratio >= 0.40:
            tp_g, rf_g = max(min_tp, base_tp - d1), base_rf + d1
        elif ratio >= 0.20:
            tp_g, rf_g = base_tp, base_rf + d1
        else:
            tp_g, rf_g = base_tp, base_rf
        return (tp_g, rf_g) if is_long else (rf_g, tp_g)

    def seed_15m_bars(self, symbol: str, bars: List[List[float]]) -> None:
        """启动预热：按历史已收盘 15 分钟 K 线 [bucket, o, h, l, c] 初始化 ATR14 与双均线。"""
        tq_sym = resolve_tq_symbol(symbol)
        cleaned = sorted(
            [[int(b[0]), float(b[1]), float(b[2]), float(b[3]), float(b[4])] for b in bars if len(b) >= 5],
            key=lambda x: x[0],
        )
        if not cleaned:
            return
        with self.lock:
            self._bars_15m_seed[tq_sym] = cleaned
            self._bars_15m[tq_sym] = [list(x) for x in cleaned[-32:]]
            # Compute ATR14 across full seeded sequence
            atr_val: Optional[float] = None
            prev_c: Optional[float] = None
            last_b = -1
            for b, _, h, l, c in cleaned:
                if b <= last_b:
                    continue
                tr = max(h - l, abs(h - prev_c) if prev_c is not None else (h - l), abs(l - prev_c) if prev_c is not None else (h - l))
                atr_val = tr if atr_val is None else (atr_val * 13.0 + tr) / 14.0
                prev_c = c
                last_b = b
            if atr_val is not None:
                self._sym_atr_15m[tq_sym] = atr_val
            if prev_c is not None:
                self._sym_atr_prev_close[tq_sym] = prev_c
            self._sym_atr_last_bucket[tq_sym] = last_b
            # Reset strategy EMAs for this symbol so they recompute cleanly from full seeded history
            for g in self.strategies:
                if resolve_tq_symbol(g.symbol) == tq_sym:
                    self._strat_ema_state.pop(g.id, None)
                    self._ensure_strategy_ema_seeded(g, tq_sym)

    def _ensure_strategy_ema_seeded(self, g: DynamicGridStrategy, tq_sym: str) -> Dict[str, Any]:
        st = self._strat_ema_state.get(g.id)
        if st is not None and st.get("fast_n") == g.ema_fast_15m and st.get("slow_n") == g.ema_slow_15m and st.get("sym") == tq_sym:
            return st
        st = {
            "sym": tq_sym,
            "fast_n": g.ema_fast_15m,
            "slow_n": g.ema_slow_15m,
            "fast": None,
            "slow": None,
            "last_bucket": -1,
        }
        seed_bars = self._bars_15m_seed.get(tq_sym) or []
        af = (2.0 / (g.ema_fast_15m + 1.0)) if g.ema_fast_15m > 0 else 0.0
        as_ = (2.0 / (g.ema_slow_15m + 1.0)) if g.ema_slow_15m > 0 else 0.0
        for b, _, _, _, bc in seed_bars:
            if b <= st["last_bucket"]:
                continue
            if af > 0:
                st["fast"] = bc if st["fast"] is None else (bc * af + st["fast"] * (1.0 - af))
            if as_ > 0:
                st["slow"] = bc if st["slow"] is None else (bc * as_ + st["slow"] * (1.0 - as_))
            st["last_bucket"] = b
        self._strat_ema_state[g.id] = st
        return st

    @staticmethod
    def count_entries_at_price(entries: List[DynamicGridEntry], px: float, tick: float) -> int:
        tol = max(tick * 0.4, 1e-6)
        return sum(1 for e in entries if abs(e.entry_price - px) < tol)

    @staticmethod
    def count_tp_at_price(entries: List[DynamicGridEntry], px: float, tick: float) -> int:
        tol = max(tick * 0.4, 1e-6)
        return sum(1 for e in entries if abs(e.target_close_price - px) < tol)

    @classmethod
    def next_empty_open_price(
        cls,
        candidate: float,
        is_long: bool,
        step_pts: float,
        tick: float,
        occupied: List[DynamicGridEntry],
    ) -> float:
        """开仓优先向前跳最多 3 格找完全空价位 (==0)；若都有单则回退基准位按硬上限 <= 2 笔找空位。"""
        base = round_to_tick(candidate, tick)
        step = max(tick, round_to_tick(step_pts, tick))
        px = base
        for _ in range(4):  # k = 0..3
            if cls.count_entries_at_price(occupied, px, tick) == 0:
                return px
            px = round_to_tick(px - step if is_long else px + step, tick)
        px = base
        for _ in range(50):
            if cls.count_entries_at_price(occupied, px, tick) < 2:
                return px
            px = round_to_tick(px - step if is_long else px + step, tick)
        return px

    @classmethod
    def next_empty_close_price(
        cls,
        candidate: float,
        is_long: bool,
        tick: float,
        occupied: List[DynamicGridEntry],
    ) -> float:
        """止盈同价合并排队上限 <= 2 笔，满 2 笔才向外推 1 tick。"""
        px = round_to_tick(candidate, tick)
        for _ in range(20):
            if cls.count_tp_at_price(occupied, px, tick) < 2:
                return px
            px = round_to_tick(px + tick if is_long else px - tick, tick)
        return px

    # ------------------------------------------------------------ 初始化/持久化
    def _load_or_seed(self) -> None:
        loaded = False
        if os.path.exists(self.state_path):
            try:
                raw = json.loads(open(self.state_path, encoding="utf-8").read())
                rows = raw.get("strategies") or []
                saved_oids = raw.get("known_oids") or []
                self._known_oids = [str(x) for x in saved_oids if x][-500:]
                for r in rows:
                    g = DynamicGridStrategy.from_dict(r)
                    if g.id:
                        # 保留持久化在场挂单标记并恢复 _order_meta，随后由 _reconcile_dead_orders 与 _cleanup_orphan_strategy_orders 对账
                        g.open_cancelling = False
                        if g.open_order_id:
                            self._order_meta[g.open_order_id] = {
                                "gid": g.id,
                                "kind": "open",
                                "price": g.open_order_price or g.next_open_price,
                            }
                        for e in g.entries:
                            e.tp_cancelling = False
                            if e.tp_order_id:
                                self._order_meta[e.tp_order_id] = {
                                    "gid": g.id,
                                    "kind": "tp",
                                    "entry_id": e.id,
                                    "price": e.tp_price or e.target_close_price,
                                }
                            if e.id >= self._entry_seq:
                                self._entry_seq = e.id + 1
                        self.strategies.append(g)
                loaded = len(self.strategies) > 0
            except Exception:
                self.strategies = []
                loaded = False

        if not loaded:
            seed_rows = list(DEFAULT_DYNAMIC_STRATEGIES)
            if os.path.exists(self.strategies_json_path):
                try:
                    j = json.loads(open(self.strategies_json_path, encoding="utf-8").read())
                    if isinstance(j.get("strategies"), list) and j["strategies"]:
                        seed_rows = j["strategies"]
                except Exception:
                    pass
            for r in seed_rows:
                g = DynamicGridStrategy.from_dict(r)
                sg, bg = self.resolve_gear(g, g.held_lots)
                g.active_sell_gap = sg
                g.active_buy_gap = bg
                g.effective_step_ticks = self.resolve_step_ticks(g, g.held_lots)
                self.strategies.append(g)
            existing_ids = {g.id for g in self.strategies}
            for r in DEFAULT_DYNAMIC_STRATEGIES:
                if r["id"] not in existing_ids:
                    g = DynamicGridStrategy.from_dict(r)
                    sg, bg = self.resolve_gear(g, 0)
                    g.active_sell_gap = sg
                    g.active_buy_gap = bg
                    g.effective_step_ticks = self.resolve_step_ticks(g, 0)
                    self.strategies.append(g)
        else:
            # 补齐新定型策略（例如新增 DCE.y2705、移除空仓停用的 rb2705）
            existing_ids = {g.id for g in self.strategies}
            for r in DEFAULT_DYNAMIC_STRATEGIES:
                if r["id"] not in existing_ids:
                    g = DynamicGridStrategy.from_dict(r)
                    sg, bg = self.resolve_gear(g, 0)
                    g.active_sell_gap = sg
                    g.active_buy_gap = bg
                    g.effective_step_ticks = self.resolve_step_ticks(g, 0)
                    self.strategies.append(g)
            self.strategies = [
                g for g in self.strategies
                if not (g.id.startswith(("STR_RB_", "STR_SPC_")) and not g.active and not g.entries)
            ]

    def save_state(self) -> None:
        try:
            os.makedirs(os.path.dirname(os.path.abspath(self.state_path)), exist_ok=True)
            tmp = self.state_path + ".tmp"
            with self.lock:
                self.state_rev += 1
                payload = {
                    "saved_at": time.strftime("%Y-%m-%d %H:%M:%S"),
                    "state_rev": self.state_rev,
                    "known_oids": self._known_oids[-500:],
                    "strategies": [g.to_dict() for g in self.strategies],
                }
            with open(tmp, "w", encoding="utf-8") as fh:
                json.dump(payload, fh, ensure_ascii=False, indent=2)
            os.replace(tmp, self.state_path)
        except Exception:
            pass

    def snapshot_with_rev(self) -> Tuple[int, List[Dict[str, Any]]]:
        with self.lock:
            return self.state_rev, [g.to_dict() for g in self.strategies]

    # ------------------------------------------------------------ 命令接口（App/WS/HTTP）
    def list_dicts(self) -> List[Dict[str, Any]]:
        with self.lock:
            return [g.to_dict() for g in self.strategies]

    def find(self, gid: str) -> Optional[DynamicGridStrategy]:
        with self.lock:
            for g in self.strategies:
                if g.id == gid:
                    return g
            return None

    def toggle(
        self,
        gid: str,
        api: Any = None,
        quotes: Optional[Dict[str, Any]] = None,
        now_dt: Optional[datetime] = None,
        desired_active: Optional[bool] = None,
    ) -> Optional[DynamicGridStrategy]:
        with self.lock:
            g = self.find(gid)
            if g is None:
                return None
            g.active = (not g.active) if desired_active is None else bool(desired_active)
            g.reject_streak = 0
            if g.active:
                if g.next_open_price == 0 and quotes:
                    tq_sym = resolve_tq_symbol(g.symbol)
                    q = quotes.get(tq_sym) or quotes.get(g.symbol)
                    if q is not None:
                        tick = safe_float(getattr(q, "price_tick", 1.0), 1.0)
                        last_p = safe_float(getattr(q, "last_price", 0.0), 0.0)
                        if last_p == 0:
                            last_p = safe_float(getattr(q, "pre_settlement", 0.0), 0.0)
                        step_pts, _ = self._widened_step_pts(g, g.held_lots, last_p, tick, tq_sym)
                        is_long = g.direction == "Long"
                        cand = last_p - step_pts if is_long else last_p + step_pts
                        g.next_open_price = self.next_empty_open_price(cand, is_long, step_pts, tick, g.entries)
                g.last_fill_ms = int(now_dt.timestamp() * 1000) if now_dt is not None else 0
                g.last_event = f"已启动 · 待挂开仓 {g.next_open_price:.2f}"
            else:
                if api is not None:
                    self._cancel_strategy_orders(api, g)
                    self._cleanup_orphan_strategy_orders(api, resolve_tq_symbol(g.symbol))
                g.last_event = "已暂停（已撤本策略挂单）"
            self.save_state()
            return g

    def update_params(self, payload: Dict[str, Any], api: Any = None) -> Optional[DynamicGridStrategy]:
        gid = str(payload.get("id") or "")
        with self.lock:
            g = self.find(gid)
            if g is None:
                return None
            if "symbol" in payload and payload["symbol"] and not g.entries:
                g.symbol = normalize_ui_symbol(str(payload["symbol"]))
            if "name" in payload and payload["name"]:
                g.name = str(payload["name"])
            # 策略方向创建后不可热更新修改，避免误触导致做多/做空腿方向错乱
            if "plan_lots" in payload or "planLots" in payload:
                g.plan_lots = max(0, safe_int(payload.get("plan_lots", payload.get("planLots")), g.plan_lots))
            if "lots_per_order" in payload or "lotsPerOrder" in payload:
                g.lots_per_order = max(1, safe_int(payload.get("lots_per_order", payload.get("lotsPerOrder")), g.lots_per_order))
            if "grid_step_points" in payload or "gridStepPoints" in payload:
                g.grid_step_points = max(1, safe_int(payload.get("grid_step_points", payload.get("gridStepPoints")), g.grid_step_points))
            if "sell_gap" in payload or "sellGap" in payload:
                g.sell_gap = max(1, safe_int(payload.get("sell_gap", payload.get("sellGap")), g.sell_gap))
            if "buy_gap" in payload or "buyGap" in payload:
                g.buy_gap = max(1, safe_int(payload.get("buy_gap", payload.get("buyGap")), g.buy_gap))
            for py_k, js_k in (
                ("gear_enable", "gearEnable"),
                ("step_widen_enable", "stepWidenEnable"),
                ("roll_enable", "rollEnable"),
                ("rearrange_enable", "rearrangeEnable"),
                ("rearrange_full_enable", "rearrangeFullEnable"),
                ("auto_session_enable", "autoSessionEnable"),
                ("overbought_guard_enable", "overboughtGuardEnable"),
                ("breakdown_pause_enable", "breakdownPauseEnable"),
                ("symmetric_short_gear", "symmetricShortGear"),
                ("recenter_with_step", "recenterWithStep"),
                ("trend_open_filter", "trendOpenFilter"),
                ("stop_wait_trend", "stopWaitTrend"),
                ("keep_active_after_close", "keepActiveAfterClose"),
                ("opt_auto_enable", "optAutoEnable"),
            ):
                if py_k in payload or js_k in payload:
                    setattr(g, py_k, bool(payload.get(py_k, payload.get(js_k))))
            if "roll_pool_pct" in payload or "rollPoolPct" in payload:
                g.roll_pool_pct = max(0, min(100, safe_int(payload.get("roll_pool_pct", payload.get("rollPoolPct")), g.roll_pool_pct)))
            if "roll_deposit_pct" in payload or "rollDepositPct" in payload:
                g.roll_deposit_pct = max(0, min(100, safe_int(payload.get("roll_deposit_pct", payload.get("rollDepositPct")), g.roll_deposit_pct)))
            if "no_fill_rearrange_sec" in payload or "noFillRearrangeSec" in payload:
                g.no_fill_rearrange_sec = max(5, safe_int(payload.get("no_fill_rearrange_sec", payload.get("noFillRearrangeSec")), g.no_fill_rearrange_sec))
            if "flow_dodge_ticks" in payload or "flowDodgeTicks" in payload:
                g.flow_dodge_ticks = max(1, safe_int(payload.get("flow_dodge_ticks", payload.get("flowDodgeTicks")), g.flow_dodge_ticks))
            if "px_floor" in payload or "pxFloor" in payload:
                g.px_floor = opt_float(payload.get("px_floor", payload.get("pxFloor")))
            if "px_ceil" in payload or "pxCeil" in payload:
                g.px_ceil = opt_float(payload.get("px_ceil", payload.get("pxCeil")))
            for py_f, js_f, lo_v, hi_v in (
                ("wide_gear_scale", "wideGearScale", 0.5, 10.0),
                ("step_bps", "stepBps", 0.0, 500.0),
                ("tp_gap_bps", "tpGapBps", 0.0, 1000.0),
                ("refill_gap_bps", "refillGapBps", 0.0, 1000.0),
                ("atr_step_mult", "atrStepMult", 0.0, 5.0),
                ("atr_tp_mult", "atrTpMult", 0.0, 5.0),
                ("atr_rf_mult", "atrRfMult", 0.0, 5.0),
                ("atr_flow_mult", "atrFlowMult", 0.0, 5.0),
                ("rearrange_max_occ", "rearrangeMaxOcc", 0.0, 1.0),
                ("trend_band_bps", "trendBandBps", 0.0, 1000.0),
                ("bubble_cap_pct", "bubbleCapPct", 0.0, 2.0),
                ("port_stop_bps", "portStopBps", 0.0, 5000.0),
                ("gap_freeze_bps", "gapFreezeBps", 0.0, 1000.0),
                ("step_widen_scale", "stepWidenScale", 0.0, 100.0),
                ("gamma_tp_ratio", "gammaTpRatio", 0.0, 3.0),
                ("opt_roll_up_pct", "optRollUpPct", 1.0, 20.0),
                ("opt_trim_price", "optTrimPrice", 0.0, 1000000.0),
                ("vac_pts", "vacPts", 0.0, 10000.0),
                ("max_margin_cny", "maxMarginCny", 0.0, 50000000.0),
            ):
                if py_f in payload or js_f in payload:
                    val_f = safe_float(payload.get(py_f, payload.get(js_f)), getattr(g, py_f))
                    setattr(g, py_f, max(lo_v, min(hi_v, val_f)))
            if "next_open_price" in payload or "nextOpenPrice" in payload:
                nop = opt_float(payload.get("next_open_price", payload.get("nextOpenPrice")))
                if nop is not None and nop > 0:
                    g.next_open_price = nop
            for py_s, js_s in (
                ("trend_mode", "trendMode"),
                ("position_mode", "positionMode"),
                ("opt_symbol", "optSymbol"),
                ("opt_call_symbol", "optCallSymbol"),
            ):
                if py_s in payload or js_s in payload:
                    val_s = str(payload.get(py_s, payload.get(js_s)) or "").strip()
                    if val_s or py_s in ("opt_symbol", "opt_call_symbol"):
                        setattr(g, py_s, val_s)
            for py_i, js_i, lo_i in (
                ("ema_fast_15m", "emaFast15m", 0),
                ("ema_slow_15m", "emaSlow15m", 0),
                ("stop_cooldown_min", "stopCooldownMin", 1),
                ("gap_freeze_min", "gapFreezeMin", 0),
                ("pre_close_no_open_min", "preCloseNoOpenMin", 0),
                ("opt_lots", "optLots", 0),
                ("opt_call_lots", "optCallLots", 0),
                ("opt_trim_pct", "optTrimPct", 0),
            ):
                if py_i in payload or js_i in payload:
                    setattr(g, py_i, max(lo_i, safe_int(payload.get(py_i, payload.get(js_i)), getattr(g, py_i))))
            if "opt_trim_price" in payload or "optTrimPrice" in payload:
                g.opt_trimmed = False

            sg, bg = self._resolve_gear_dyn(g, g.held_lots, tq_sym=resolve_tq_symbol(g.symbol))
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            _, g.effective_step_ticks = self._widened_step_pts(g, g.held_lots, 0.0, 1.0, resolve_tq_symbol(g.symbol))
            g.last_event = f"参数已同步 · 计划{g.plan_lots}手 · 步长{g.effective_step_ticks}点"
            self.save_state()
            return g

    def adjust_plan(self, gid: str, delta: int) -> Optional[DynamicGridStrategy]:
        with self.lock:
            g = self.find(gid)
            if g is None:
                return None
            g.plan_lots = max(0, g.plan_lots + int(delta))
            sg, bg = self._resolve_gear_dyn(g, g.held_lots, tq_sym=resolve_tq_symbol(g.symbol))
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            _, g.effective_step_ticks = self._widened_step_pts(g, g.held_lots, 0.0, 1.0, resolve_tq_symbol(g.symbol))
            sign = f"+{delta}" if delta >= 0 else str(delta)
            g.last_event = f"计划持仓热调 {sign} → {g.plan_lots}手"
            self.save_state()
            return g

    def create(self, payload: Dict[str, Any], quotes: Optional[Dict[str, Any]] = None) -> DynamicGridStrategy:
        with self.lock:
            gid = str(payload.get("id") or f"ADV{self._adv_seq:03d}")
            self._adv_seq += 1
            payload = dict(payload)
            payload["id"] = gid
            g = DynamicGridStrategy.from_dict(payload)
            if not g.name:
                g.name = f"{g.symbol} 动态网格"
            if g.next_open_price == 0 and quotes:
                tq_sym = resolve_tq_symbol(g.symbol)
                q = quotes.get(tq_sym) or quotes.get(g.symbol)
                if q is not None:
                    tick = safe_float(getattr(q, "price_tick", 1.0), 1.0)
                    last_p = safe_float(getattr(q, "last_price", 0.0), 0.0)
                    step_pts, _ = self._widened_step_pts(g, 0, last_p, tick, tq_sym)
                    g.next_open_price = round_to_tick(
                        last_p - step_pts if g.direction == "Long" else last_p + step_pts,
                        tick,
                    )
            tq_sym_c = resolve_tq_symbol(g.symbol)
            sg, bg = self._resolve_gear_dyn(g, 0, tq_sym=tq_sym_c)
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            _, g.effective_step_ticks = self._widened_step_pts(g, 0, 0.0, 1.0, tq_sym_c)
            g.last_event = g.last_event or f"已创建 · 下一开仓 {g.next_open_price:.1f}"
            self.strategies.insert(0, g)
            self.save_state()
            return g

    def delete(self, gid: str, api: Any = None) -> bool:
        with self.lock:
            g = self.find(gid)
            if g is None:
                return False
            if api is not None:
                self._cancel_strategy_orders(api, g)
            self.strategies = [x for x in self.strategies if x.id != gid]
            self.save_state()
            return True

    def sync_from_hot_list(self, items: List[Dict[str, Any]]) -> int:
        updated = 0
        with self.lock:
            for m in items:
                if not isinstance(m, dict) or not m.get("id"):
                    continue
                gid = str(m["id"])
                if self.find(gid) is not None:
                    # 热更新已有策略时保护实盘计划手数与启停状态，避免被默认值冲回 100
                    safe_m = {
                        k: v for k, v in m.items()
                        if k not in ("plan_lots", "planLots", "active")
                    }
                    self.update_params(safe_m)
                else:
                    self.create(m)
                updated += 1
            self.save_state()
        return updated

    # ------------------------------------------------------------ 实盘挂单与撤单辅助
    def _resolve_trade_symbol(self, quote: Any, tq_sym: str) -> str:
        underlying = getattr(quote, "underlying_symbol", "")
        return underlying if underlying else tq_sym

    @staticmethod
    def _within_limit_band(price: float, quote: Any) -> bool:
        up = opt_float(getattr(quote, "upper_limit", None))
        lo = opt_float(getattr(quote, "lower_limit", None))
        if up is None or lo is None or up <= lo:
            return True
        if up == 0 and lo == 0:
            return True
        return lo <= price <= up

    @staticmethod
    def _clamp_to_band(price: float, quote: Any, tick: float) -> float:
        up = opt_float(getattr(quote, "upper_limit", None))
        lo = opt_float(getattr(quote, "lower_limit", None))
        px = price
        if up is not None and lo is not None and up > lo and not (up == 0 and lo == 0):
            if px > up:
                px = up
            if px < lo:
                px = lo
        return round_to_tick(px, tick)

    def _close_buckets(self, api: Any, tq_sym: str, direction: str) -> Dict[str, int]:
        try:
            p = api.get_position(tq_sym)
        except Exception:
            return {"his": 0, "today": 0, "total": 0}
        sell = direction == "SELL"
        today = safe_int(getattr(p, "pos_long_today" if sell else "pos_short_today", 0))
        his = safe_int(getattr(p, "pos_long_his" if sell else "pos_short_his", 0))
        pos_total = safe_int(getattr(p, "pos_long" if sell else "pos_short", 0))
        if today == 0 and his == 0 and pos_total > 0:
            his = pos_total

        inflight_his = 0
        inflight_today = 0
        try:
            for o in (api.get_order() or {}).values():
                if str(getattr(o, "status", "")) != "ALIVE":
                    continue
                osym = f"{getattr(o, 'exchange_id', '')}.{getattr(o, 'instrument_id', '')}"
                if osym != tq_sym and normalize_ui_symbol(osym) != normalize_ui_symbol(tq_sym):
                    continue
                if str(getattr(o, "direction", "")).upper() != direction:
                    continue
                off = str(getattr(o, "offset", "")).upper()
                left = safe_int(getattr(o, "volume_left", 0))
                if off == "CLOSETODAY":
                    inflight_today += left
                elif off == "CLOSE":
                    inflight_his += left
        except Exception:
            pass

        if tq_sym.startswith(("SHFE.", "INE.")):
            av_his = max(0, his - inflight_his)
            av_today = max(0, today - inflight_today)
            return {"his": av_his, "today": av_today, "total": av_his + av_today}
        if tq_sym.startswith("CFFEX."):
            inflight_all = inflight_his + inflight_today
            av_his = max(0, his - inflight_all)
            rem_inflight = max(0, inflight_all - his)
            av_today = max(0, today - rem_inflight)
            return {"his": av_his, "today": av_today, "total": av_his + av_today}
        total = max(0, today + his - inflight_his - inflight_today)
        return {"his": total, "today": 0, "total": total}

    def _pick_close_offset(self, api: Any, tq_sym: str, direction: str, want_vol: int) -> Tuple[str, int]:
        bk = self._close_buckets(api, tq_sym, direction)
        if not tq_sym.startswith(("SHFE.", "INE.")):
            return ("CLOSE", bk["total"])
        if bk["today"] >= want_vol:
            return ("CLOSETODAY", bk["today"])
        if bk["his"] >= want_vol:
            return ("CLOSE", bk["his"])
        if bk["today"] > 0:
            return ("CLOSETODAY", bk["today"])
        return ("CLOSE", bk["his"])

    @staticmethod
    def _trading_day_key(now_sec: Optional[float] = None) -> str:
        ts = now_sec if now_sec is not None else time.time()
        dt = datetime.fromtimestamp(ts)
        if dt.hour >= 18:
            dt = datetime.fromtimestamp(ts + 86400.0)
        return dt.strftime("%Y%m%d")

    def _roll_info_day(self, now_sec: Optional[float] = None) -> None:
        dk = self._trading_day_key(now_sec)
        if dk != self._info_day_key:
            self._info_day_key = dk
            self._sym_info_vol.clear()
            self._info_warn_bucket.clear()

    def _bump_info_vol(self, sym: str, delta: int = 1, now_sec: Optional[float] = None) -> int:
        self._roll_info_day(now_sec)
        key = str(sym or "").strip()
        if not key:
            return 0
        nv = self._sym_info_vol.get(key, 0) + delta
        self._sym_info_vol[key] = nv
        if nv >= 3500:
            b = nv // 500
            if b > self._info_warn_bucket.get(key, 0):
                self._info_warn_bucket[key] = b
                print(f"[申报费保护] {key} 今日信息量已达 {nv} (>=3500)，自动降频非必要撤改单以死守4000红线", flush=True)
        return nv

    def _get_info_vol(self, sym: str, now_sec: Optional[float] = None) -> int:
        self._roll_info_day(now_sec)
        return self._sym_info_vol.get(str(sym or "").strip(), 0)

    def daily_info_stats(self) -> Dict[str, int]:
        self._roll_info_day()
        return dict(self._sym_info_vol)

    def _cancel_oid(self, api: Any, oid: Optional[str]) -> bool:
        if not oid:
            return True
        try:
            orders_map = api.get_order() or {}
            ord_obj = orders_map.get(oid)
            if ord_obj is None:
                return True
            if getattr(ord_obj, "is_dead", False) or str(getattr(ord_obj, "status", "")) != "ALIVE":
                return True
            api.cancel_order(ord_obj)
            sym = ""
            ex = getattr(ord_obj, "exchange_id", "")
            ins = getattr(ord_obj, "instrument_id", "")
            if ex and ins:
                sym = f"{ex}.{ins}"
            elif oid in self._order_meta:
                sym = str(self._order_meta[oid].get("sym") or "")
            if sym:
                self._bump_info_vol(sym, 1)
            return bool(getattr(ord_obj, "is_dead", False) or str(getattr(ord_obj, "status", "")) != "ALIVE")
        except Exception:
            return False

    def _cancel_strategy_orders(self, api: Any, g: DynamicGridStrategy) -> int:
        cancelled = 0
        if g.open_order_id:
            if not self._cancel_oid(api, g.open_order_id):
                g.open_cancelling = True
                cancelled += 1
            else:
                g.open_order_id = None
                g.open_order_price = None
                g.open_cancelling = False
        if g.stop_order_id:
            if not self._cancel_oid(api, g.stop_order_id):
                cancelled += 1
            else:
                g.stop_order_id = None
        for e in g.entries:
            if e.tp_order_id:
                if not self._cancel_oid(api, e.tp_order_id):
                    e.tp_cancelling = True
                    cancelled += 1
                else:
                    e.tp_order_id = None
                    e.tp_price = None
                    e.tp_cancelling = False
        return cancelled

    def _cleanup_orphan_strategy_orders(self, api: Any, tq_sym: str) -> int:
        """Cancel any ALIVE order on `tq_sym` created by this strategy manager that is no longer tracked."""
        if not self._known_oids:
            return 0
        tracked = set()
        for g in self.strategies:
            if g.open_order_id:
                tracked.add(g.open_order_id)
            if g.stop_order_id:
                tracked.add(g.stop_order_id)
            for e in g.entries:
                if e.tp_order_id:
                    tracked.add(e.tp_order_id)
        known_set = set(self._known_oids)
        try:
            orders_map = api.get_order() or {}
        except Exception:
            return 0
        cancelled = 0
        for oid, o in orders_map.items():
            if oid in tracked or oid not in known_set:
                continue
            if getattr(o, "is_dead", False) or str(getattr(o, "status", "")) != "ALIVE":
                continue
            sym_str = f"{getattr(o, 'exchange_id', '')}.{getattr(o, 'instrument_id', '')}".strip(".")
            if sym_str and sym_str != tq_sym and not tq_sym.endswith("." + sym_str):
                continue
            try:
                api.cancel_order(o)
                cancelled += 1
            except Exception:
                pass
        return cancelled

    def _insert_order(
        self,
        api: Any,
        trade_sym: str,
        direction: str,
        offset: str,
        volume: int,
        limit_price: float,
        meta: Dict[str, Any],
    ) -> Optional[str]:
        try:
            ord_obj = api.insert_order(
                symbol=trade_sym,
                direction=direction,
                offset=offset,
                volume=int(volume),
                limit_price=float(limit_price),
            )
            if ord_obj is None:
                return None
            oid = str(getattr(ord_obj, "order_id", "") or id(ord_obj))
            meta_copy = dict(meta)
            meta_copy.setdefault("sym", trade_sym)
            self._order_meta[oid] = meta_copy
            self._bump_info_vol(trade_sym, 1)
            if oid not in self._known_oids:
                self._known_oids.append(oid)
                if len(self._known_oids) > 500:
                    self._known_oids = self._known_oids[-500:]
            return oid
        except Exception:
            return None

    # ------------------------------------------------------------ 成交扫描与状态推进
    def _scan_trades(self, api: Any, quotes: Dict[str, Any], now_ms: int) -> bool:
        try:
            trades = api.get_trade() or {}
        except Exception:
            return False
        if not self._baseline_done:
            self._baseline_done = True
            for k, tr in trades.items():
                self._seen_trades.add(str(getattr(tr, "trade_id", "") or k))
            self._last_trades_ref = trades
            self._last_trades_len = len(trades)
            return False
        if trades is self._last_trades_ref and len(trades) == self._last_trades_len:
            return False
        self._last_trades_ref = trades
        self._last_trades_len = len(trades)

        changed = False
        for k, tr in trades.items():
            tid = str(getattr(tr, "trade_id", "") or k)
            if tid in self._seen_trades:
                continue
            self._seen_trades.add(tid)
            oid = str(getattr(tr, "order_id", "") or "")
            meta = self._order_meta.get(oid)
            if meta is None:
                continue
            g = self.find(meta["gid"])
            if g is None:
                continue
            tq_sym = resolve_tq_symbol(g.symbol)
            q = quotes.get(tq_sym) or quotes.get(g.symbol)
            tick = safe_float(getattr(q, "price_tick", 1.0), 1.0) if q is not None else 1.0
            vol = max(1, safe_int(getattr(tr, "volume", 0)))
            px = safe_float(getattr(tr, "price", 0.0), safe_float(meta.get("price"), 0.0))
            if px == 0 and q is not None:
                px = safe_float(getattr(q, "last_price", 0.0))
            is_long = g.direction == "Long"
            changed = True

            if meta["kind"] == "open":
                g.reject_streak = 0
                g.last_fill_ms = now_ms
                sg, bg = self._resolve_gear_dyn(g, g.held_lots, px, tick, tq_sym)
                close_gap = sg if is_long else bg
                if g.gamma_tp_ratio > 0:
                    cur_step, _ = self._widened_step_pts(g, g.held_lots, px, tick, tq_sym)
                    close_gap = max(close_gap, max(1, int(round(cur_step * g.gamma_tp_ratio / tick))))
                raw_close = round_to_tick(px + close_gap * tick if is_long else px - close_gap * tick, tick)
                target_close = self.next_empty_close_price(raw_close, is_long, tick, g.entries)
                ent = DynamicGridEntry(
                    id=self.next_entry_id(),
                    entry_price=round_to_tick(px, tick),
                    target_close_price=target_close,
                    volume=vol,
                )
                g.entries.append(ent)

                # 若整笔开仓单已全部成交或死亡，推进 next_open_price
                ord_obj = (api.get_order() or {}).get(oid)
                vol_left = safe_int(getattr(ord_obj, "volume_left", 0)) if ord_obj is not None else 0
                if ord_obj is None or getattr(ord_obj, "is_dead", False) or vol_left <= 0:
                    g.open_order_id = None
                    g.open_order_price = None
                    g.open_cancelling = False
                    after_step, _ = self._widened_step_pts(g, g.held_lots, px, tick, tq_sym)
                    cand_open = px - after_step if is_long else px + after_step
                    g.next_open_price = self.next_empty_open_price(cand_open, is_long, after_step, tick, g.entries)

                g.last_event = f"{'买开' if is_long else '卖开'} {vol}手 @ {px:.1f} → 待止盈 {target_close:.1f}"

            elif meta["kind"] == "tp":
                g.reject_streak = 0
                g.last_fill_ms = now_ms
                entry_id = meta.get("entry_id")
                target_ent = next((e for e in g.entries if e.id == entry_id), None)
                if target_ent is not None:
                    used_vol = min(vol, target_ent.volume)
                    pts = (px - target_ent.entry_price) * used_vol if is_long else (target_ent.entry_price - px) * used_vol
                    g.realized_points += pts
                    if pts > 0:
                        dep_factor = max(0, min(100, int(g.roll_deposit_pct))) / 100.0
                        g.roll_acc_pts += pts * dep_factor
                    target_ent.volume -= used_vol
                    if target_ent.volume <= 0:
                        g.pair_count += 1
                        g.entries = [e for e in g.entries if e.id != entry_id]
                    else:
                        ord_obj = (api.get_order() or {}).get(oid)
                        if ord_obj is None or getattr(ord_obj, "is_dead", False):
                            target_ent.tp_order_id = None
                            target_ent.tp_price = None
                            target_ent.tp_cancelling = False
                    sg_rem, bg_rem = self._resolve_gear_dyn(g, g.held_lots, px, tick, tq_sym)
                    refill_gap = bg_rem if is_long else sg_rem
                    raw_refill = round_to_tick(px - refill_gap * tick if is_long else px + refill_gap * tick, tick)
                    base_pts = self._base_step_pts(g, px, tick, tq_sym)
                    g.next_open_price = self.next_empty_open_price(raw_refill, is_long, base_pts, tick, g.entries)
                    g.last_event = f"平仓套利 @ {px:.1f} ({pts:+.1f}点) · 回补 {g.next_open_price:.1f}"

            elif meta["kind"] == "stop_close":
                g.reject_streak = 0
                g.last_fill_ms = now_ms
                rem = vol
                while rem > 0 and g.entries:
                    ent = g.entries[0]
                    used = min(rem, ent.volume)
                    pts = (px - ent.entry_price) * used if is_long else (ent.entry_price - px) * used
                    g.realized_points += pts
                    ent.volume -= used
                    rem -= used
                    if ent.volume <= 0:
                        g.pair_count += 1
                        g.entries.pop(0)
                ord_obj = (api.get_order() or {}).get(oid)
                vol_left = safe_int(getattr(ord_obj, "volume_left", 0)) if ord_obj is not None else 0
                if g.stop_order_id == oid and (ord_obj is None or getattr(ord_obj, "is_dead", False) or vol_left <= 0):
                    g.stop_order_id = None
                if not g.entries:
                    g.emergency_flattening = False
                    g.roll_acc_pts = 0.0
                    g.roll_side = ""
                    g.next_open_price = 0.0
                    g.last_event = f"[浮亏熔断完成] 已全平 @ {px:.1f}，锁定等待趋势企稳"
                else:
                    g.last_event = f"[浮亏熔断平仓] @ {px:.1f} 剩余 {g.held_lots}手"
        return changed

    def _reconcile_dead_orders(self, api: Any, g: DynamicGridStrategy, now_sec: Optional[float] = None) -> bool:
        changed = False
        orders_map = api.get_order() or {}
        ts_sec = now_sec if now_sec is not None else time.time()
        if not hasattr(self, "_open_cancel_ts"):
            self._open_cancel_ts: Dict[str, float] = {}
        if not hasattr(self, "_tp_cancel_ts"):
            self._tp_cancel_ts: Dict[int, float] = {}
        if g.open_order_id:
            o = orders_map.get(g.open_order_id)
            if o is None or getattr(o, "is_dead", False) or str(getattr(o, "status", "")) != "ALIVE":
                msg = str(getattr(o, "last_msg", "") or "") if o is not None else ""
                left = safe_int(getattr(o, "volume_left", 0)) if o is not None else 0
                if not g.open_cancelling and o is not None and left > 0 and msg and ("撤" not in msg):
                    g.reject_streak += 1
                    g.last_retry_ts = ts_sec
                    g.last_event = f"开仓拒单({g.reject_streak}/5): {msg}"
                    if g.reject_streak >= 5:
                        g.active = False
                        g.last_event = f"[风控暂停] 连拒5次: {msg}"
                g.open_order_id = None
                g.open_order_price = None
                g.open_cancelling = False
                self._open_cancel_ts.pop(g.id, None)
                changed = True
            elif g.open_cancelling:
                prev_ts = self._open_cancel_ts.get(g.id, 0.0)
                if prev_ts <= 0.0:
                    self._open_cancel_ts[g.id] = ts_sec
                elif ts_sec - prev_ts >= 3.0:
                    self._open_cancel_ts[g.id] = ts_sec
                    if self._cancel_oid(api, g.open_order_id):
                        g.open_order_id = None
                        g.open_order_price = None
                        g.open_cancelling = False
                        self._open_cancel_ts.pop(g.id, None)
                        changed = True
            else:
                self._open_cancel_ts.pop(g.id, None)
        else:
            self._open_cancel_ts.pop(g.id, None)

        if g.stop_order_id:
            o = orders_map.get(g.stop_order_id)
            if o is None or getattr(o, "is_dead", False) or str(getattr(o, "status", "")) != "ALIVE":
                g.stop_order_id = None
                changed = True

        for e in g.entries:
            if e.tp_order_id:
                o = orders_map.get(e.tp_order_id)
                if o is None or getattr(o, "is_dead", False) or str(getattr(o, "status", "")) != "ALIVE":
                    msg = str(getattr(o, "last_msg", "") or "") if o is not None else ""
                    left = safe_int(getattr(o, "volume_left", 0)) if o is not None else 0
                    if not e.tp_cancelling and o is not None and left > 0 and msg and ("撤" not in msg):
                        g.reject_streak += 1
                        g.last_retry_ts = ts_sec
                        g.last_event = f"止盈拒单({g.reject_streak}/5): {msg}"
                        if g.reject_streak >= 5:
                            g.active = False
                            g.last_event = f"[风控暂停] 止盈连拒5次: {msg}"
                    e.tp_order_id = None
                    e.tp_price = None
                    e.tp_cancelling = False
                    self._tp_cancel_ts.pop(e.id, None)
                    changed = True
                elif e.tp_cancelling:
                    prev_tp_ts = self._tp_cancel_ts.get(e.id, 0.0)
                    if prev_tp_ts <= 0.0:
                        self._tp_cancel_ts[e.id] = ts_sec
                    elif ts_sec - prev_tp_ts >= 3.0:
                        self._tp_cancel_ts[e.id] = ts_sec
                        if self._cancel_oid(api, e.tp_order_id):
                            e.tp_order_id = None
                            e.tp_price = None
                            e.tp_cancelling = False
                            self._tp_cancel_ts.pop(e.id, None)
                            changed = True
                else:
                    self._tp_cancel_ts.pop(e.id, None)
        return changed

    @staticmethod
    def _calc_rsi(closes: List[float], period: int = 6) -> Optional[float]:
        if len(closes) < period + 1:
            return None
        gains, losses = 0.0, 0.0
        for i in range(-period, 0):
            diff = closes[i] - closes[i - 1]
            if diff >= 0:
                gains += diff
            else:
                losses -= diff
        if losses == 0:
            return 100.0 if gains > 0 else 50.0
        rs = gains / losses
        return 100.0 - (100.0 / (1.0 + rs))

    def _update_symbol_bars_and_atr(
        self,
        tq_sym: str,
        last_p: float,
        bucket_15m: int,
    ) -> List[List[float]]:
        """每个行情 tick 对同一合约仅更新一次 15m K 线与 ATR14（零未来函数）。"""
        sym_bars = self._bars_15m.setdefault(tq_sym, [])
        if not sym_bars or sym_bars[-1][0] != bucket_15m:
            if sym_bars:
                cb, _, ch, cl, cc = sym_bars[-1]
                if cb > self._sym_atr_last_bucket.get(tq_sym, -1):
                    prev_c = self._sym_atr_prev_close.get(tq_sym)
                    tr = max(
                        ch - cl,
                        abs(ch - prev_c) if prev_c is not None else (ch - cl),
                        abs(cl - prev_c) if prev_c is not None else (ch - cl),
                    )
                    cur_atr = self._sym_atr_15m.get(tq_sym)
                    self._sym_atr_15m[tq_sym] = tr if cur_atr is None else (cur_atr * 13.0 + tr) / 14.0
                    self._sym_atr_prev_close[tq_sym] = cc
                    self._sym_atr_last_bucket[tq_sym] = int(cb)
            sym_bars.append([bucket_15m, last_p, last_p, last_p, last_p])
            if len(sym_bars) > 32:
                sym_bars.pop(0)
        else:
            cur_b = sym_bars[-1]
            if last_p > cur_b[2]:
                cur_b[2] = last_p
            if last_p < cur_b[3]:
                cur_b[3] = last_p
            cur_b[4] = last_p
        return sym_bars

    def _cancel_open_and_tp_orders(self, api: Any, g: DynamicGridStrategy) -> int:
        """撤掉开仓单与全部止盈单（保留 stop_close 紧急平仓单）。"""
        cancelled = 0
        if g.open_order_id and not g.open_cancelling:
            if not self._cancel_oid(api, g.open_order_id):
                g.open_cancelling = True
                cancelled += 1
            else:
                g.open_order_id = None
                g.open_order_price = None
                g.open_cancelling = False
        for e in g.entries:
            if e.tp_order_id and not e.tp_cancelling:
                if not self._cancel_oid(api, e.tp_order_id):
                    e.tp_cancelling = True
                    cancelled += 1
                else:
                    e.tp_order_id = None
                    e.tp_price = None
                    e.tp_cancelling = False
        return cancelled

    def evaluate_all(
        self,
        api: Any,
        quotes: Dict[str, Any],
        now_dt: Optional[datetime] = None,
        auction_blocking: bool = False,
    ) -> None:
        dt = now_dt or datetime.now()
        now_ms = int(dt.timestamp() * 1000)
        now_sec = dt.timestamp()
        bucket_15m = int(now_sec // 900)
        sod_min = dt.hour * 60 + dt.minute

        with self.lock:
            changed = self._scan_trades(api, quotes, now_ms)
            if not hasattr(self, "_flow_windows"):
                self._flow_windows: Dict[str, List[Tuple[float, float]]] = {}
            if not hasattr(self, "_flow_windows_60s"):
                self._flow_windows_60s: Dict[str, List[Tuple[float, float]]] = {}
            if not hasattr(self, "_bars_15m"):
                self._bars_15m: Dict[str, List[List[float]]] = {}  # [bucket_id, o, h, l, c]

            bars_updated_syms: set[str] = set()
            gap_checked_syms: set[str] = set()

            for g in self.strategies:
                if self._reconcile_dead_orders(api, g, now_sec):
                    changed = True

                tq_sym = resolve_tq_symbol(g.symbol)
                held = g.held_lots
                last_q = self._sym_last_quote.get(tq_sym)
                ref_px_hint = last_q[1] if last_q is not None else 0.0
                sg, bg = self._resolve_gear_dyn(g, held, ref_px=ref_px_hint, tick=1.0, tq_sym=tq_sym)
                g.active_sell_gap = sg
                g.active_buy_gap = bg
                _, eff_lbl = self._widened_step_pts(g, held, ref_px_hint, 1.0, tq_sym)
                g.effective_step_ticks = eff_lbl

                if not g.active:
                    g.reconciled_on_start = False
                    continue

                q = quotes.get(tq_sym) or quotes.get(g.symbol)
                if q is None:
                    continue

                # 收盘前 1 分钟自动撤单待机并重置真空计时 / 竞价窗口让位
                if auction_blocking or (g.auto_session_enable and not is_in_trading_session(g.symbol, dt)):
                    c = self._cancel_strategy_orders(api, g)
                    g.last_fill_ms = now_ms  # 重置真空计时
                    if not auction_blocking and dt.hour == 14 and dt.minute >= 59 and not g.keep_active_after_close:
                        g.active = False
                        g.last_event = "[白盘收盘停止] 已撤单停机，下个交易日请手动开启"
                        changed = True
                        continue
                    new_note = (
                        "[让位竞价] 夜盘竞价运行中，21:01 后自动接管"
                        if auction_blocking
                        else "[提前1分撤单] 收盘前1分钟自动撤单待机，开盘后恢复"
                    )
                    if c > 0 or g.last_event != new_note:
                        g.last_event = new_note
                        changed = True
                    continue

                if g.last_fill_ms == 0:
                    g.last_fill_ms = now_ms

                last_p = safe_float(getattr(q, "last_price", 0.0))
                if last_p == 0 and "SPC" not in tq_sym:
                    last_p = safe_float(getattr(q, "pre_settlement", 0.0))
                if (last_p == 0 and "SPC" not in tq_sym) or abs(last_p) >= 1e12:
                    continue
                tick = safe_float(getattr(q, "price_tick", 1.0), 1.0)
                if tick <= 0:
                    tick = 1.0
                ask1 = safe_float(getattr(q, "ask_price1", last_p), last_p)
                bid1 = safe_float(getattr(q, "bid_price1", last_p), last_p)
                if "SPC" not in tq_sym:
                    if ask1 <= 0 or abs(ask1) >= 1e12:
                        ask1 = last_p
                    if bid1 <= 0 or abs(bid1) >= 1e12:
                        bid1 = last_p

                # 涨跌停板保护（触及立即撤单停机，防止封板排队/拒单风暴）
                up_lim = opt_float(getattr(q, "upper_limit", None))
                lo_lim = opt_float(getattr(q, "lower_limit", None))
                if "SPC" not in tq_sym and ((up_lim and last_p >= up_lim) or (lo_lim and last_p <= lo_lim)):
                    self._cancel_strategy_orders(api, g)
                    g.active = False
                    g.last_event = f"[风控暂停] 触及涨跌停({last_p:.1f})，已撤单停机"
                    changed = True
                    continue

                # 开盘大跳空冻结检查（同一合约仅检测一次并广播到同品种所有策略，避免首笔竞价吞没跳空）
                if tq_sym not in gap_checked_syms and not is_in_call_auction(dt):
                    gap_checked_syms.add(tq_sym)
                    prev_q = self._sym_last_quote.get(tq_sym)
                    if prev_q is not None and (now_sec - prev_q[0]) > 1800.0 and prev_q[1] > 0:
                        gap_bps = abs(last_p - prev_q[1]) / prev_q[1] * 10000.0
                        for sg_item in self.strategies:
                            if (
                                resolve_tq_symbol(sg_item.symbol) == tq_sym
                                and sg_item.active
                                and sg_item.gap_freeze_bps > 0
                                and gap_bps >= sg_item.gap_freeze_bps
                            ):
                                sg_item.gap_hold_until = max(
                                    sg_item.gap_hold_until, now_sec + sg_item.gap_freeze_min * 60.0
                                )
                                if sg_item.open_order_id and not sg_item.open_cancelling:
                                    if self._cancel_oid(api, sg_item.open_order_id):
                                        sg_item.open_order_id = None
                                        sg_item.open_order_price = None
                                    else:
                                        sg_item.open_cancelling = True
                                sg_item.last_event = (
                                    f"[跳空冻结] 开盘跳空{gap_bps:.0f}bp≥{sg_item.gap_freeze_bps:.0f}bp，"
                                    f"静默{sg_item.gap_freeze_min}分钟不开新仓"
                                )
                                changed = True
                    self._sym_last_quote[tq_sym] = (now_sec, last_p)

                trade_sym = self._resolve_trade_symbol(q, tq_sym)
                is_long = g.direction == "Long"

                # 15分钟 K 线实时聚合与 ATR14 更新（每个合约每 tick 只聚合一次）
                if tq_sym not in bars_updated_syms:
                    bars_updated_syms.add(tq_sym)
                    sym_bars = self._update_symbol_bars_and_atr(tq_sym, last_p, bucket_15m)
                else:
                    sym_bars = self._bars_15m.setdefault(tq_sym, [])

                # 使用当前最新价与 ATR14 刷新自适应步长与动态档位
                sg, bg = self._resolve_gear_dyn(g, held, last_p, tick, tq_sym)
                g.active_sell_gap, g.active_buy_gap = sg, bg
                step_pts, eff_step_lbl = self._widened_step_pts(g, held, last_p, tick, tq_sym)
                g.effective_step_ticks = eff_step_lbl

                # 启动/唤醒三态持仓对账（先清理孤儿策略单，再核对实盘持仓）
                if not g.reconciled_on_start:
                    self._cleanup_orphan_strategy_orders(api, tq_sym)
                    try:
                        pos = api.get_position(tq_sym)
                    except Exception:
                        pos = None
                    if pos is not None:
                        acct_lots = safe_int(getattr(pos, "pos_long" if is_long else "pos_short", 0))
                        acct_avg = safe_float(
                            getattr(pos, "open_price_long" if is_long else "open_price_short", 0.0)
                            or getattr(pos, "position_price_long" if is_long else "position_price_short", 0.0)
                        )
                        if acct_lots > 0 and acct_avg <= 0 and "SPC" not in tq_sym:
                            g.last_event = "[对账等待] 账户有持仓但均价未就绪，暂缓开单"
                            continue
                        want = min(acct_lots, max(0, g.plan_lots))
                        if g.held_lots > want:
                            excess = g.held_lots - want
                            g.entries.sort(
                                key=lambda e: (e.entry_price - last_p) if is_long else (last_p - e.entry_price)
                            )
                            while excess > 0 and g.entries:
                                ent = g.entries.pop(0)
                                if ent.tp_order_id:
                                    self._cancel_oid(api, ent.tp_order_id)
                                excess -= ent.volume
                            changed = True
                            g.last_event = f"[启动对账] 实盘{acct_lots}手<账本，已核销多余条目对齐至{g.held_lots}手"
                        elif g.held_lots < want:
                            need = want - g.held_lots
                            fill_cost = round_to_tick(acct_avg if acct_avg > 0 else last_p, tick)
                            tp_gap = sg if is_long else bg
                            for _ in range(need):
                                raw_tp = round_to_tick(fill_cost + tp_gap * tick if is_long else fill_cost - tp_gap * tick, tick)
                                tp_px = self.next_empty_close_price(raw_tp, is_long, tick, g.entries)
                                g.entries.append(DynamicGridEntry(
                                    id=self.next_entry_id(),
                                    entry_price=fill_cost,
                                    target_close_price=tp_px,
                                    volume=1,
                                ))
                            changed = True
                            g.last_event = f"[启动对账] 认领实盘{want}手(均价{fill_cost:.1f}，超出计划部分留长持)"
                        held = g.held_lots
                        sg, bg = self._resolve_gear_dyn(g, held, last_p, tick, tq_sym)
                        g.active_sell_gap, g.active_buy_gap = sg, bg
                        step_pts, eff_step_lbl = self._widened_step_pts(g, held, last_p, tick, tq_sym)
                        g.effective_step_ticks = eff_step_lbl
                        g.reconciled_on_start = True
                        self._last_ledger_check_ts[g.id] = now_sec
                elif (not g.emergency_flattening) and now_sec - self._last_ledger_check_ts.get(g.id, 0.0) >= 30.0:
                    # 定期账本自检（每30s）：清理孤儿策略单 + 若账本持仓 > 实盘持仓则自动核销多余条目
                    self._last_ledger_check_ts[g.id] = now_sec
                    orphan_c = self._cleanup_orphan_strategy_orders(api, tq_sym)
                    if orphan_c > 0:
                        changed = True
                    try:
                        pos = api.get_position(tq_sym)
                    except Exception:
                        pos = None
                    if pos is not None:
                        acct_lots = safe_int(getattr(pos, "pos_long" if is_long else "pos_short", 0))
                        if g.held_lots > acct_lots and (now_ms - g.last_fill_ms) >= 5000:
                            excess = g.held_lots - acct_lots
                            g.entries.sort(
                                key=lambda e: (e.entry_price - last_p) if is_long else (last_p - e.entry_price)
                            )
                            while excess > 0 and g.entries:
                                ent = g.entries.pop(0)
                                if ent.tp_order_id:
                                    self._cancel_oid(api, ent.tp_order_id)
                                excess -= ent.volume
                            held = g.held_lots
                            sg, bg = self._resolve_gear_dyn(g, held, last_p, tick, tq_sym)
                            g.active_sell_gap, g.active_buy_gap = sg, bg
                            step_pts, eff_step_lbl = self._widened_step_pts(g, held, last_p, tick, tq_sym)
                            g.effective_step_ticks = eff_step_lbl
                            changed = True
                            g.last_event = f"[账本校验] 实盘{acct_lots}手<账本，已核销多余条目对齐至{held}手"

                # 组合浮亏硬熔断（按计划持仓名义价值的 port_stop_bps 止损全平 + 冷却）
                if g.port_stop_bps > 0 and g.entries and not g.emergency_flattening and last_p > 0 and "SPC" not in tq_sym:
                    mult = safe_float(getattr(q, "volume_multiple", 0.0))
                    if mult <= 0:
                        low_sym = tq_sym.lower()
                        mult = 15.0 if ("ag" in low_sym or "au" in low_sym) else 10.0
                    unr_cny = sum(
                        ((last_p - e.entry_price) if is_long else (e.entry_price - last_p)) * e.volume
                        for e in g.entries
                    ) * mult
                    lim_cny = max(1, g.plan_lots) * last_p * mult * (g.port_stop_bps / 10000.0)
                    if unr_cny <= -lim_cny:
                        self._cancel_open_and_tp_orders(api, g)
                        g.emergency_flattening = True
                        g.port_stop_count += 1
                        g.stop_hold_until = now_sec + g.stop_cooldown_min * 60.0
                        g.last_event = (
                            f"[浮亏熔断#{g.port_stop_count}] 浮亏{unr_cny:,.0f}元≤-{lim_cny:,.0f}元"
                            f"({g.port_stop_bps:.0f}bp)，全平降风险"
                        )
                        changed = True

                # 股指日内模式：14:58 收盘前自动市价/板价全平，避免隔夜跳空与平今高费
                if g.position_mode == "intraday" and tq_sym.startswith("CFFEX.") and 898 <= sod_min < 900 and g.entries and not g.emergency_flattening:
                    self._cancel_open_and_tp_orders(api, g)
                    g.emergency_flattening = True
                    g.last_event = "[日内尾盘清仓] 14:58 触发 CFFEX 日内全平"
                    changed = True

                # 已闭包 15m K 线策略级处理：双均线更新 + 破位停开检测（同一根闭合 K 线每个策略各处理一次）
                ema_st = self._ensure_strategy_ema_seeded(g, tq_sym)
                closed_bars = sym_bars[:-1] if len(sym_bars) >= 2 else []
                af = (2.0 / (g.ema_fast_15m + 1.0)) if g.ema_fast_15m > 0 else 0.0
                as_ = (2.0 / (g.ema_slow_15m + 1.0)) if g.ema_slow_15m > 0 else 0.0
                for cb_row in closed_bars:
                    cb_id = int(cb_row[0])
                    if cb_id > ema_st["last_bucket"]:
                        bc_val = float(cb_row[4])
                        if af > 0:
                            ema_st["fast"] = bc_val if ema_st["fast"] is None else (bc_val * af + ema_st["fast"] * (1.0 - af))
                        if as_ > 0:
                            ema_st["slow"] = bc_val if ema_st["slow"] is None else (bc_val * as_ + ema_st["slow"] * (1.0 - as_))
                        ema_st["last_bucket"] = cb_id
                if closed_bars:
                    latest_cb = int(closed_bars[-1][0])
                    prev_strat_b = self._strat_last_15m_bucket.get(g.id, -1)
                    if latest_cb > prev_strat_b:
                        self._strat_last_15m_bucket[g.id] = latest_cb
                        if g.breakdown_pause_enable and len(sym_bars) >= 10:
                            _, bo, _, _, bc = closed_bars[-1]
                            prev8 = sym_bars[-10:-2]
                            prev4 = sym_bars[-5:-1]
                            mid4 = (max(x[2] for x in prev4) + min(x[3] for x in prev4)) * 0.5
                            if is_long:
                                min8 = min(x[3] for x in prev8)
                                if not g.breakdown_paused and bc < min8:
                                    g.breakdown_paused = True
                                    g.last_event = f"[15m破位停开] 收{bc:.1f}<前8低{min8:.1f}，暂停开新多(止盈照常)"
                                    changed = True
                                elif g.breakdown_paused and bc > bo and bc > mid4:
                                    g.breakdown_paused = False
                                    g.last_event = f"[15m企稳恢复] 阳线站上中轨{mid4:.1f}，恢复开仓"
                                    changed = True
                            else:
                                max8 = max(x[2] for x in prev8)
                                if not g.breakdown_paused and bc > max8:
                                    g.breakdown_paused = True
                                    g.last_event = f"[15m突破停开] 收{bc:.1f}>前8高{max8:.1f}，暂停开新空(止盈照常)"
                                    changed = True
                                elif g.breakdown_paused and bc < bo and bc < mid4:
                                    g.breakdown_paused = False
                                    g.last_event = f"[15m企稳恢复] 阴线跌破中轨{mid4:.1f}，恢复开仓"
                                    changed = True

                # 正在执行组合熔断全平期间，禁止正常止盈与开仓逻辑
                if g.emergency_flattening:
                    if g.open_order_id or any(e.tp_order_id for e in g.entries):
                        if self._cancel_open_and_tp_orders(api, g) > 0:
                            changed = True
                    if not g.entries:
                        g.emergency_flattening = False
                        g.stop_order_id = None
                        changed = True
                        continue
                    if not g.stop_order_id and not is_in_call_auction(dt):
                        close_dir = "SELL" if is_long else "BUY"
                        want_v = g.held_lots
                        close_off, avail = self._pick_close_offset(api, tq_sym, close_dir, want_v)
                        send_v = min(want_v, avail)
                        if send_v > 0:
                            raw_cpx = (bid1 - 2.0 * tick) if is_long else (ask1 + 2.0 * tick)
                            cpx = self._clamp_to_band(raw_cpx, q, tick)
                            oid = self._insert_order(
                                api,
                                trade_sym,
                                close_dir,
                                close_off,
                                send_v,
                                cpx,
                                {"gid": g.id, "kind": "stop_close", "price": cpx},
                            )
                            if oid:
                                g.stop_order_id = oid
                                changed = True
                    continue

                # 流速躲避（仓位阶梯敏感度 + 2秒脉冲 & 60秒逆势单边急冲双窗口；非滑动冷却避免死锁）
                occ_flow = (g.held_lots / g.plan_lots) if g.plan_lots > 0 else 0.0
                if occ_flow >= 0.50:
                    tier_mult, hold_2s, hold_60s = 0.50, 60.0, 90.0
                elif occ_flow >= 0.20:
                    tier_mult, hold_2s, hold_60s = 0.65, 45.0, 60.0
                else:
                    tier_mult, hold_2s, hold_60s = 1.00, 20.0, 60.0

                fw = self._flow_windows.setdefault(g.id, [])
                if not hasattr(self, "_flow_windows_60s"):
                    self._flow_windows_60s: Dict[str, List[Tuple[float, float]]] = {}
                fw60 = self._flow_windows_60s.setdefault(g.id, [])

                if now_sec < g.flow_hold_until:
                    # 静默期内清空滑动窗口，到期后从现价重新起算，避免无休止连续续期
                    fw.clear()
                    fw60.clear()
                else:
                    fw.append((now_sec, last_p))
                    while fw and now_sec - fw[0][0] > 2.0:
                        fw.pop(0)
                    fw60.append((now_sec, last_p))
                    while fw60 and now_sec - fw60[0][0] > 60.0:
                        fw60.pop(0)

                atr_now = self._sym_atr_15m.get(tq_sym)
                flow_thr_base = float(max(1, g.flow_dodge_ticks)) * tick
                if g.atr_flow_mult > 0 and atr_now is not None:
                    flow_thr_base = max(flow_thr_base, atr_now * g.atr_flow_mult)
                flow_thr = max(tick, flow_thr_base * tier_mult)

                triggered_flow_reason = ""
                triggered_hold_sec = 0.0
                if len(fw) >= 2 and now_sec >= g.flow_hold_until:
                    span = max(x[1] for x in fw) - min(x[1] for x in fw)
                    if span >= flow_thr:
                        triggered_flow_reason = f"[流速躲避] 2秒急变{span:.1f}点≥{flow_thr:.1f}点(仓{occ_flow*100:.0f}%)，静默{int(hold_2s)}s"
                        triggered_hold_sec = hold_2s

                if not triggered_flow_reason and len(fw60) >= 2 and now_sec >= g.flow_hold_until:
                    drop_60s = (max(x[1] for x in fw60) - last_p) if is_long else (last_p - min(x[1] for x in fw60))
                    mid_thr = max(tick * 6.0, flow_thr_base * 0.80 * tier_mult, step_pts * 0.50 * tier_mult)
                    if drop_60s >= mid_thr:
                        triggered_flow_reason = f"[波段急冲躲避] 60秒逆势{drop_60s:.1f}点≥{mid_thr:.1f}点(仓{occ_flow*100:.0f}%)，静默{int(hold_60s)}s"
                        triggered_hold_sec = hold_60s

                if triggered_flow_reason:
                    g.flow_hold_until = now_sec + triggered_hold_sec
                    if g.open_order_id and not g.open_cancelling:
                        if self._cancel_oid(api, g.open_order_id):
                            g.open_order_id = None
                            g.open_order_price = None
                        else:
                            g.open_cancelling = True
                    g.last_event = triggered_flow_reason
                    changed = True
                flow_busy = now_sec < g.flow_hold_until

                # 5d/25d 15m 双均线体制过滤与 25% 估值泡沫帽（只限制新开仓，止盈照常）
                ema_fast = ema_st.get("fast")
                ema_slow = ema_st.get("slow")
                new_trend_paused = False
                if g.trend_open_filter and ema_fast is not None and ema_slow is not None and ema_slow > 0:
                    band = ema_slow * (g.trend_band_bps / 10000.0)
                    new_trend_paused = (ema_fast < ema_slow - band) if is_long else (ema_fast > ema_slow + band)
                if new_trend_paused != g.trend_paused:
                    g.trend_paused = new_trend_paused
                    g.last_event = (
                        f"[均线体制停开] 快线{ema_fast:.1f}偏离慢线{ema_slow:.1f}，暂停{'做多' if is_long else '做空'}开仓(止盈照常)"
                        if new_trend_paused
                        else f"[均线体制恢复] 均线回归带宽内，恢复{'做多' if is_long else '做空'}开仓"
                    )
                    changed = True

                new_bubble_paused = False
                if g.bubble_cap_pct > 0 and ema_slow is not None and ema_slow > 0:
                    new_bubble_paused = (
                        (last_p > ema_slow * (1.0 + g.bubble_cap_pct))
                        if is_long
                        else (last_p < ema_slow * (1.0 - g.bubble_cap_pct))
                    )
                if new_bubble_paused != g.bubble_paused:
                    g.bubble_paused = new_bubble_paused
                    g.last_event = (
                        f"[估值泡沫帽] 现价{last_p:.1f}偏离慢线{ema_slow:.1f}超{g.bubble_cap_pct * 100:.0f}%，暂停新开"
                        if new_bubble_paused
                        else f"[估值泡沫解除] 价差回落至安全区间，恢复正常"
                    )
                    changed = True

                stop_wait = now_sec < g.stop_hold_until
                if g.stop_wait_trend and g.port_stop_count > 0 and g.stop_hold_until > 0:
                    if new_trend_paused or (g.breakdown_pause_enable and g.breakdown_paused):
                        stop_wait = True
                    elif now_sec >= g.stop_hold_until:
                        g.stop_hold_until = 0.0
                        stop_wait = False

                pre_close_block = False
                if g.pre_close_no_open_min > 0:
                    n_pre = g.pre_close_no_open_min
                    is_metal = ("ag" in tq_sym.lower()) or ("au" in tq_sym.lower())
                    if is_metal and (150 - n_pre <= sod_min < 150):
                        pre_close_block = True
                    elif 900 - n_pre <= sod_min < 900:
                        pre_close_block = True
                    elif (not is_metal) and (1380 - n_pre <= sod_min < 1380):
                        pre_close_block = True

                pause_open = (
                    flow_busy
                    or (g.breakdown_pause_enable and g.breakdown_paused)
                    or (now_sec < g.gap_hold_until)
                    or stop_wait
                    or g.trend_paused
                    or g.bubble_paused
                    or pre_close_block
                )

                # 15m RSI(6) 短线超买/超卖防追高：回测验证 RSI6>=78(<=65解除) 冻结追高可显著降低套单均价与回撤
                if g.overbought_guard_enable and len(sym_bars) >= 7:
                    rsi6 = self._calc_rsi([b[4] for b in sym_bars[:-1]] + [last_p], 6)
                    if rsi6 is not None:
                        if is_long:
                            if not g.overbought_paused and rsi6 >= 78.0:
                                g.overbought_paused = True
                                g.last_event = f"[15m超买防追] RSI6={rsi6:.1f}≥78，冻结追高重排(止盈照常)"
                                changed = True
                            elif g.overbought_paused and rsi6 <= 65.0:
                                g.overbought_paused = False
                                g.last_event = f"[15m超买解除] RSI6={rsi6:.1f}≤65，恢复正常重排"
                                changed = True
                        else:
                            if not g.overbought_paused and rsi6 <= 22.0:
                                g.overbought_paused = True
                                g.last_event = f"[15m超卖防追] RSI6={rsi6:.1f}≤22，冻结杀跌重排(止盈照常)"
                                changed = True
                            elif g.overbought_paused and rsi6 >= 35.0:
                                g.overbought_paused = False
                                g.last_event = f"[15m超卖解除] RSI6={rsi6:.1f}≥35，恢复正常重排"
                                changed = True
                elif not g.overbought_guard_enable and g.overbought_paused:
                    g.overbought_paused = False
                chase_frozen = pause_open or (g.overbought_guard_enable and g.overbought_paused)

                # 集合竞价 & 开盘首分钟禁止报新单
                if is_in_call_auction(dt):
                    continue

                if g.next_open_price == 0:
                    cand = last_p - step_pts if is_long else last_p + step_pts
                    g.next_open_price = self.next_empty_open_price(cand, is_long, step_pts, tick, g.entries)
                    changed = True

                # 1. 90% 滚动移单（流速躲避期间冻结；双向同时运行则共用移单池两腿之和，单腿独立；扣除本次消耗 + 60秒冷却，退出保留余额）
                occ = (held / g.plan_lots) if g.plan_lots > 0 else 0.0
                if not flow_busy and g.roll_enable and g.plan_lots > 0:
                    if g.roll_side == "low" and (held <= 0 or occ >= 0.15):
                        g.roll_side = ""
                    elif g.roll_side == "high" and occ <= 0.85:
                        g.roll_side = ""

                    if not g.roll_side:
                        if held > 0 and occ < 0.10:
                            g.roll_side = "low"
                        elif occ >= 0.90:
                            g.roll_side = "high"

                    peer = next(
                        (
                            p
                            for p in self.strategies
                            if p.id != g.id and p.symbol == g.symbol and p.active and p.direction != g.direction
                        ),
                        None,
                    )
                    peer_occ = (peer.held_lots / peer.plan_lots) if (peer is not None and peer.plan_lots > 0) else 0.0
                    peer_full = peer is not None and (peer_occ >= 0.90 or peer.roll_side == "high")
                    avail_pool_pts = g.roll_acc_pts + (max(0.0, peer.roll_acc_pts) if peer is not None else 0.0)
                    roll_ready = (now_ms - g.last_roll_ms) >= 60_000

                    def _deduct_roll_pool(cost: float) -> float:
                        if cost > 0:
                            take_self = min(max(0.0, g.roll_acc_pts), cost)
                            g.roll_acc_pts = max(0.0, g.roll_acc_pts - take_self)
                            rem = cost - take_self
                            if rem > 0 and peer is not None:
                                peer.roll_acc_pts = max(0.0, peer.roll_acc_pts - rem)
                        return g.roll_acc_pts + (max(0.0, peer.roll_acc_pts) if peer is not None else 0.0)

                    if not g.roll_side:
                        g.roll_need_pts = 0.0
                    elif g.roll_side == "high":
                        pct_factor = max(0, min(100, g.roll_pool_pct)) / 100.0
                        close_gap = sg if is_long else bg
                        raw_nt = round_to_tick(last_p + close_gap * tick if is_long else last_p - close_gap * tick, tick)
                        trapped = sorted(
                            (
                                ((e.entry_price - last_p) if is_long else (last_p - e.entry_price), e)
                                for e in g.entries
                                if ((e.entry_price - last_p) if is_long else (last_p - e.entry_price)) > 0
                            ),
                            key=lambda x: (-x[0], x[1].id),
                        )
                        cand_ent: Optional[DynamicGridEntry] = None
                        cand_dist = 0.0
                        cand_target = 0.0
                        for dist, e in trapped:
                            others = [x for x in g.entries if x.id != e.id]
                            new_target = self.next_empty_close_price(raw_nt, is_long, tick, others)
                            improves = (new_target < e.target_close_price) if is_long else (new_target > e.target_close_price)
                            if improves:
                                cand_ent = e
                                cand_dist = dist
                                cand_target = new_target
                                break
                        if cand_ent is not None:
                            g.roll_need_pts = cand_dist * cand_ent.volume * pct_factor
                            if roll_ready and avail_pool_pts >= g.roll_need_pts:
                                old_tp = cand_ent.target_close_price
                                cand_ent.target_close_price = cand_target
                                if cand_ent.tp_order_id and not cand_ent.tp_cancelling:
                                    if self._cancel_oid(api, cand_ent.tp_order_id):
                                        cand_ent.tp_order_id = None
                                        cand_ent.tp_price = None
                                    else:
                                        cand_ent.tp_cancelling = True
                                rem_pool = _deduct_roll_pool(g.roll_need_pts)
                                g.last_roll_ms = now_ms
                                g.roll_count += 1
                                g.last_event = f"[滚动移单] 满仓搬最远套单 {old_tp:.1f}→{cand_target:.1f} (耗{g.roll_need_pts:.0f}池余{rem_pool:.0f}点)"
                                changed = True
                        else:
                            g.roll_need_pts = 0.0
                    elif g.roll_side == "low" and not chase_frozen:
                        give_up = abs(last_p - g.next_open_price)
                        pct_factor = max(0, min(100, g.roll_pool_pct)) / 100.0
                        g.roll_need_pts = 0.0 if peer_full else (give_up * g.lots_per_order * pct_factor)
                        if roll_ready and (peer_full or avail_pool_pts >= g.roll_need_pts) and give_up >= tick:
                            cand_px = round_to_tick(last_p, tick)
                            if self.count_entries_at_price(g.entries, cand_px, tick) >= 2:
                                base_pts = self._base_step_pts(g, last_p, tick, tq_sym)
                                cand_px = self.next_empty_open_price(cand_px, is_long, base_pts, tick, g.entries)
                            g.next_open_price = cand_px
                            if g.open_order_id and not g.open_cancelling:
                                if self._cancel_oid(api, g.open_order_id):
                                    g.open_order_id = None
                                    g.open_order_price = None
                                else:
                                    g.open_cancelling = True
                            if peer_full:
                                g.last_roll_ms = now_ms
                                g.last_event = f"[优先留池] 对向满套，轻仓自动移至盘口 {g.next_open_price:.1f} (不扣移单池)"
                            else:
                                rem_pool = _deduct_roll_pool(g.roll_need_pts)
                                g.last_roll_ms = now_ms
                                g.roll_count += 1
                                g.last_event = f"[滚动移单] 低仓拉远单至盘口 {g.next_open_price:.1f} (耗{g.roll_need_pts:.0f}池余{rem_pool:.0f}点)"
                            changed = True
                else:
                    g.roll_side = ""
                    g.roll_need_pts = 0.0

                # 2. 真空重排（受 rearrange_max_occ 上限与每日3500信息量红线保护约束）
                info_cnt = self._get_info_vol(tq_sym, now_sec)
                info_guard = info_cnt >= 3500
                in_band_now = (g.px_ceil is None or last_p <= g.px_ceil) if is_long else (g.px_floor is None or last_p >= g.px_floor)
                if (
                    not chase_frozen
                    and not info_guard
                    and g.rearrange_enable
                    and g.plan_lots > 0
                    and occ <= g.rearrange_max_occ + 1e-9
                    and in_band_now
                    and held + g.lots_per_order <= g.plan_lots
                ):
                    no_fill_sec = (now_ms - g.last_fill_ms) / 1000.0
                    cool_sec = (now_ms - g.last_rearrange_ms) / 1000.0
                    vac = g.vac_pts if g.vac_pts > 0 else (8.0 * tick)
                    has_near_close = any(abs(e.target_close_price - last_p) <= vac for e in g.entries)
                    if (
                        not has_near_close
                        and abs(g.next_open_price - last_p) > vac
                        and no_fill_sec >= g.no_fill_rearrange_sec
                        and cool_sec >= 60.0
                    ):
                        if g.recenter_with_step:
                            target_open = round_to_tick((last_p - step_pts) if is_long else (last_p + step_pts), tick)
                        else:
                            target_open = round_to_tick(ask1 if is_long else bid1, tick)
                        pulls_toward = (target_open > g.next_open_price) if is_long else (target_open < g.next_open_price)
                        if pulls_toward and self.count_entries_at_price(g.entries, target_open, tick) < 2:
                            g.next_open_price = target_open
                            g.last_rearrange_ms = now_ms
                            g.rearrange_count += 1
                            if g.open_order_id and not g.open_cancelling:
                                if self._cancel_oid(api, g.open_order_id):
                                    g.open_order_id = None
                                    g.open_order_price = None
                                else:
                                    g.open_cancelling = True
                            mode_tag = "基准格" if g.recenter_with_step else "对手价"
                            g.last_event = f"[真空重排] 持仓{round(occ * 100)}%且{g.no_fill_rearrange_sec}s真空，拉远单至{mode_tag} {target_open:.1f} 接链"
                            changed = True

                # 3. 维护每笔持仓的止盈排队挂单（近端止盈优先 + close_px防瞬时吃单 + 指数退避）
                backoff_sec = min(30.0, float(2 ** min(5, g.reject_streak))) if g.reject_streak > 0 else 0.0
                close_dir = "SELL" if is_long else "BUY"
                entries_for_tp = sorted(
                    g.entries,
                    key=lambda ent: (ent.target_close_price, ent.id) if is_long else (-ent.target_close_price, ent.id),
                )
                tol = tick * 0.4
                assigned_tps: List[float] = [
                    round_to_tick(ent.tp_price, tick)
                    for ent in entries_for_tp
                    if ent.tp_cancelling and ent.tp_price is not None
                ]
                for e in entries_for_tp:
                    if e.tp_cancelling:
                        continue
                    raw_tp = round_to_tick(e.target_close_price, tick)
                    tp_px = max(raw_tp, round_to_tick(ask1 + tick, tick)) if is_long else min(raw_tp, round_to_tick(bid1 - tick, tick))
                    for _ in range(40):
                        if sum(1 for ap in assigned_tps if abs(ap - tp_px) <= tol) < 2:
                            break
                        tp_px = round_to_tick(tp_px + tick if is_long else tp_px - tick, tick)
                    assigned_tps.append(tp_px)
                    if e.tp_order_id:
                        if e.tp_price is not None:
                            # 止盈重挂防抖：1) 低于 raw_tp 必须立即上调；2) 同价 >=2 笔必须外推；
                            # 3) 盘口偏离需 >= buf_ticks (正常2t / 信息量>=3500为4t / >=3900为8t) 才撤改，避免1tick抖动刷信息量
                            buf_ticks = 8 if info_cnt >= 3900 else (4 if info_guard else 2)
                            worse_than_raw = (e.tp_price < raw_tp - tol) if is_long else (e.tp_price > raw_tp + tol)
                            at_same_cnt = sum(1 for ap in assigned_tps[:-1] if abs(ap - e.tp_price) <= tol)
                            if worse_than_raw or (at_same_cnt >= 2) or (abs(e.tp_price - tp_px) >= (buf_ticks * tick - tol)):
                                if self._cancel_oid(api, e.tp_order_id):
                                    e.tp_order_id = None
                                    e.tp_price = None
                                else:
                                    e.tp_cancelling = True
                        continue
                    if backoff_sec > 0 and now_sec - g.last_retry_ts < backoff_sec:
                        continue
                    if not self._within_limit_band(tp_px, q):
                        continue
                    close_off, avail = self._pick_close_offset(api, tq_sym, close_dir, e.volume)
                    if g.position_mode == "zero_ct" and tq_sym.startswith("CFFEX."):
                        bk = self._close_buckets(api, tq_sym, close_dir)
                        unlock_ct = False
                        if g.max_margin_cny > 0:
                            try:
                                p_m = api.get_position(tq_sym)
                                pos_margin = safe_float(getattr(p_m, "margin", 0.0)) or max(
                                    safe_float(getattr(p_m, "margin_long", 0.0)),
                                    safe_float(getattr(p_m, "margin_short", 0.0)),
                                )
                                if pos_margin >= g.max_margin_cny:
                                    unlock_ct = True
                            except Exception:
                                pass
                        if not unlock_ct:
                            avail = min(avail, bk["his"])
                    if avail < e.volume:
                        # 若可用平仓额度被更远端的止盈单占用，先撤掉最远端1笔，把额度让给当前近端止盈单
                        far_cands = [
                            fe for fe in reversed(entries_for_tp)
                            if fe.id != e.id and fe.tp_order_id and not fe.tp_cancelling
                            and (
                                fe.target_close_price > e.target_close_price + tick * 0.4
                                if is_long
                                else fe.target_close_price < e.target_close_price - tick * 0.4
                            )
                        ]
                        if far_cands:
                            far = far_cands[0]
                            if self._cancel_oid(api, far.tp_order_id):
                                far.tp_order_id = None
                                far.tp_price = None
                            else:
                                far.tp_cancelling = True
                            changed = True
                        continue
                    oid = self._insert_order(
                        api,
                        trade_sym,
                        close_dir,
                        close_off,
                        e.volume,
                        tp_px,
                        {"gid": g.id, "kind": "tp", "entry_id": e.id, "price": tp_px},
                    )
                    if oid:
                        e.tp_order_id = oid
                        e.tp_price = tp_px
                        changed = True

                # 4. 维护开仓挂单（流速/破位/跳空/均线/熔断/尾盘期间暂停新开 + 隐身盘口触价 + 跳3格 + 单价硬上限<=2笔）
                if pause_open or g.open_cancelling:
                    if pause_open and g.open_order_id and not g.open_cancelling:
                        if self._cancel_oid(api, g.open_order_id):
                            g.open_order_id = None
                            g.open_order_price = None
                        else:
                            g.open_cancelling = True
                        changed = True
                    continue
                if self.count_entries_at_price(g.entries, g.next_open_price, tick) >= 2:
                    g.next_open_price = self.next_empty_open_price(g.next_open_price, is_long, step_pts, tick, g.entries)
                    changed = True

                open_px = round_to_tick(g.next_open_price, tick)
                # 若待开仓位滞留在价格上限/下限之外，且当前现价已回到有效区间内，立即将其拉回区间内接链
                if is_long and g.px_ceil is not None and open_px > g.px_ceil + tick * 0.4 and last_p <= g.px_ceil:
                    anchor = round_to_tick(min(last_p, g.px_ceil), tick)
                    g.next_open_price = self.next_empty_open_price(anchor, True, step_pts, tick, g.entries)
                    open_px = round_to_tick(g.next_open_price, tick)
                    changed = True
                elif (not is_long) and g.px_floor is not None and open_px < g.px_floor - tick * 0.4 and last_p >= g.px_floor:
                    anchor = round_to_tick(max(last_p, g.px_floor), tick)
                    g.next_open_price = self.next_empty_open_price(anchor, False, step_pts, tick, g.entries)
                    open_px = round_to_tick(g.next_open_price, tick)
                    changed = True
                target_in_band = (g.px_ceil is None or open_px <= g.px_ceil) if is_long else (g.px_floor is None or open_px >= g.px_floor)
                can_open = (
                    held + g.lots_per_order <= g.plan_lots
                    and target_in_band
                    and self._within_limit_band(open_px, q)
                    and self.count_entries_at_price(g.entries, open_px, tick) < 2
                )

                if not can_open:
                    if g.open_order_id:
                        if self._cancel_oid(api, g.open_order_id):
                            g.open_order_id = None
                            g.open_order_price = None
                        else:
                            g.open_cancelling = True
                        changed = True
                    continue

                if g.open_order_id:
                    if g.open_order_price is not None and abs(g.open_order_price - open_px) >= tick * 0.4:
                        if self._cancel_oid(api, g.open_order_id):
                            g.open_order_id = None
                            g.open_order_price = None
                        else:
                            g.open_cancelling = True
                        changed = True
                    continue

                if backoff_sec > 0 and now_sec - g.last_retry_ts < backoff_sec:
                    continue
                if g.stealth_open:
                    book_hit = (ask1 <= open_px) if is_long else (bid1 >= open_px)
                    if not book_hit:
                        continue
                    send_px = min(open_px, math.ceil(ask1 / tick) * tick) if is_long else max(open_px, math.floor(bid1 / tick) * tick)
                    send_px = round_to_tick(send_px, tick)
                else:
                    send_px = open_px
                open_dir = "BUY" if is_long else "SELL"
                oid = self._insert_order(
                    api,
                    trade_sym,
                    open_dir,
                    "OPEN",
                    g.lots_per_order,
                    send_px,
                    {"gid": g.id, "kind": "open", "price": send_px},
                )
                if oid:
                    g.open_order_id = oid
                    g.open_order_price = send_px
                    g.last_event = f"{'隐身触发' if g.stealth_open else '挂'}{'买开' if is_long else '卖开'} {g.lots_per_order}手 @ {send_px:.1f} · 档位{sg}/{bg}"
                    changed = True

            if changed:
                self.save_state()
