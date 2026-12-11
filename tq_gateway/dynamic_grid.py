# -*- coding: utf-8 -*-
"""实盘/模拟盘通用动态链式网格引擎（与 QuantMobile App 规则完全同步）。

已定型规则：
  1. 开仓优先跳 3 格找空位 + 单价硬上限 <= 2 笔
  2. 止盈同价合并排队上限 <= 3 笔（超出才外推 1 tick）
  3. 随持仓自动调档（做多 7/6→7/7→6/7→5/7→5/8，做空镜像 6/7→8/5）
  4. 被套步长放大（50/60/70/80/90% 开仓步长 +1~+5 tick，止盈间距不变）
  5. 90% 滚动移单（低仓 <10%/≥15%，满仓 ≥90%/≤85%，盈利池达标搬最浅套单）
  6. 全仓位真空重排（未满仓且 60s 无成交 + 上下 8tick 真空，拉远端开仓单至对手价接链，不动套单）
  7. 默认计划持仓 100 手、p2705/y2705/SPC 默认 2t 步长(4点)、ag2703 默认 3 点
  8. 收盘前 1 分钟自动撤单待机并重置真空计时（10:14 / 11:29 / 14:59 / 22:59 / 贵金属 02:29）
  9. 补齐 DCE.y2705 做多/做空策略，移除 rb2705
 10. 实盘安全栓：涨跌停板校验（B5防连拒熔断）、SHFE/INE 平今平昨区分、可平量校验、异步撤单互斥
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
    is_day = (900 <= hm < 1014) or (1030 <= hm < 1129) or (1330 <= hm < 1459)
    if is_day:
        return True

    # Night session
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
    last_event: str = ""

    # Gateway order tracking
    open_order_id: Optional[str] = None
    open_order_price: Optional[float] = None
    open_cancelling: bool = False
    reject_streak: int = 0
    last_retry_ts: float = 0.0
    flow_hold_until: float = 0.0
    reconciled_on_start: bool = False
    breakdown_paused: bool = False
    overbought_paused: bool = False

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
            "last_event": self.last_event,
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
        "lastEvent": "p2705 专属 · 2t默认步长 · 100手",
    },
    {
        "id": "STR_P_SHORT",
        "symbol": "DCE.p2705",
        "name": "ShortP2705 做空动态网格",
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
        "lastEvent": "p2705 专属 · 2t默认步长 · 100手",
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
        "name": "ag2703 白银做多动态网格",
        "direction": "Long",
        "planLots": 100,
        "lotsPerOrder": 1,
        "gridStepPoints": 3,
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
        "lastEvent": "ag2703 专属 · 100手 · 单击改参",
    },
    {
        "id": "STR_AG_SHORT",
        "symbol": "SHFE.ag2703",
        "name": "ag2703 白银做空动态网格",
        "direction": "Short",
        "planLots": 100,
        "lotsPerOrder": 1,
        "gridStepPoints": 3,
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
        "lastEvent": "ag2703 专属 · 100手 · 单击改参",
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
            extra = 5
        elif ratio >= 0.80:
            extra = 4
        elif ratio >= 0.70:
            extra = 3
        elif ratio >= 0.60:
            extra = 2
        elif ratio >= 0.50:
            extra = 1
        return g.grid_step_points + extra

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
        """止盈同价合并排队上限 <= 3 笔，满 3 笔才向外推 1 tick。"""
        px = round_to_tick(candidate, tick)
        for _ in range(20):
            if cls.count_tp_at_price(occupied, px, tick) < 3:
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
                        step_pts = max(tick, round_to_tick(float(self.resolve_step_ticks(g, g.held_lots)), tick))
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
            if "symbol" in payload and payload["symbol"]:
                g.symbol = normalize_ui_symbol(str(payload["symbol"]))
            if "name" in payload and payload["name"]:
                g.name = str(payload["name"])
            if "direction" in payload and str(payload["direction"]) in ("Long", "Short"):
                g.direction = str(payload["direction"])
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
            ):
                if py_k in payload or js_k in payload:
                    setattr(g, py_k, bool(payload.get(py_k, payload.get(js_k))))
            if "roll_pool_pct" in payload or "rollPoolPct" in payload:
                g.roll_pool_pct = max(0, min(100, safe_int(payload.get("roll_pool_pct", payload.get("rollPoolPct")), g.roll_pool_pct)))
            if "no_fill_rearrange_sec" in payload or "noFillRearrangeSec" in payload:
                g.no_fill_rearrange_sec = max(5, safe_int(payload.get("no_fill_rearrange_sec", payload.get("noFillRearrangeSec")), g.no_fill_rearrange_sec))
            if "px_floor" in payload or "pxFloor" in payload:
                g.px_floor = opt_float(payload.get("px_floor", payload.get("pxFloor")))
            if "px_ceil" in payload or "pxCeil" in payload:
                g.px_ceil = opt_float(payload.get("px_ceil", payload.get("pxCeil")))

            sg, bg = self.resolve_gear(g, g.held_lots)
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            g.effective_step_ticks = self.resolve_step_ticks(g, g.held_lots)
            g.last_event = f"参数已同步 · 计划{g.plan_lots}手 · 步长{g.effective_step_ticks}点"
            self.save_state()
            return g

    def adjust_plan(self, gid: str, delta: int) -> Optional[DynamicGridStrategy]:
        with self.lock:
            g = self.find(gid)
            if g is None:
                return None
            g.plan_lots = max(0, g.plan_lots + int(delta))
            sg, bg = self.resolve_gear(g, g.held_lots)
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            g.effective_step_ticks = self.resolve_step_ticks(g, g.held_lots)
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
                    g.next_open_price = round_to_tick(
                        last_p - max(tick, g.grid_step_points) if g.direction == "Long" else last_p + max(tick, g.grid_step_points),
                        tick,
                    )
            sg, bg = self.resolve_gear(g, 0)
            g.active_sell_gap = sg
            g.active_buy_gap = bg
            g.effective_step_ticks = self.resolve_step_ticks(g, 0)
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
            self._order_meta[oid] = meta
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
                sg, bg = self.resolve_gear(g, g.held_lots)
                close_gap = sg if is_long else bg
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
                    step_ticks = self.resolve_step_ticks(g, g.held_lots)
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    extra = step_ticks - g.grid_step_points
                    after_step = round_to_tick(base_pts + extra * tick, tick)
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
                        g.roll_acc_pts += pts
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
                    sg_rem, bg_rem = self.resolve_gear(g, g.held_lots)
                    refill_gap = bg_rem if is_long else sg_rem
                    raw_refill = round_to_tick(px - refill_gap * tick if is_long else px + refill_gap * tick, tick)
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    g.next_open_price = self.next_empty_open_price(raw_refill, is_long, base_pts, tick, g.entries)
                    g.last_event = f"平仓套利 @ {px:.1f} ({pts:+.1f}点) · 回补 {g.next_open_price:.1f}"
        return changed

    def _reconcile_dead_orders(self, api: Any, g: DynamicGridStrategy, now_sec: Optional[float] = None) -> bool:
        changed = False
        orders_map = api.get_order() or {}
        ts_sec = now_sec if now_sec is not None else time.time()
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
                    changed = True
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

        with self.lock:
            changed = self._scan_trades(api, quotes, now_ms)
            if not hasattr(self, "_flow_windows"):
                self._flow_windows: Dict[str, List[tuple[float, float]]] = {}
            if not hasattr(self, "_bars_15m"):
                self._bars_15m: Dict[str, List[List[float]]] = {}  # [bucket_id, o, h, l, c]

            for g in self.strategies:
                if self._reconcile_dead_orders(api, g, now_sec):
                    changed = True

                held = g.held_lots
                sg, bg = self.resolve_gear(g, held)
                g.active_sell_gap = sg
                g.active_buy_gap = bg
                g.effective_step_ticks = self.resolve_step_ticks(g, held)

                if not g.active:
                    g.reconciled_on_start = False
                    continue

                tq_sym = resolve_tq_symbol(g.symbol)
                q = quotes.get(tq_sym) or quotes.get(g.symbol)
                if q is None:
                    continue

                # 收盘前 1 分钟自动撤单待机并重置真空计时 / 竞价窗口让位
                if auction_blocking or (g.auto_session_enable and not is_in_trading_session(g.symbol, dt)):
                    c = self._cancel_strategy_orders(api, g)
                    g.last_fill_ms = now_ms  # 重置真空计时
                    if not auction_blocking and dt.hour == 14 and dt.minute >= 59:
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

                trade_sym = self._resolve_trade_symbol(q, tq_sym)
                is_long = g.direction == "Long"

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
                        sg, bg = self.resolve_gear(g, held)
                        g.active_sell_gap, g.active_buy_gap = sg, bg
                        g.effective_step_ticks = self.resolve_step_ticks(g, held)
                        g.reconciled_on_start = True
                        self._last_ledger_check_ts[g.id] = now_sec
                elif now_sec - self._last_ledger_check_ts.get(g.id, 0.0) >= 30.0:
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
                            sg, bg = self.resolve_gear(g, held)
                            g.active_sell_gap, g.active_buy_gap = sg, bg
                            g.effective_step_ticks = self.resolve_step_ticks(g, held)
                            changed = True
                            g.last_event = f"[账本校验] 实盘{acct_lots}手<账本，已核销多余条目对齐至{held}手"

                # 15分钟 K 线实时聚合与破位停开检测（仅用已收盘 K 线，零未来函数）
                bucket_15m = int(dt.timestamp() // 900)
                sym_bars = self._bars_15m.setdefault(tq_sym, [])
                if not sym_bars or sym_bars[-1][0] != bucket_15m:
                    if sym_bars and g.breakdown_pause_enable and len(sym_bars) >= 9:
                        closed = sym_bars[-1]
                        prev8 = sym_bars[-9:-1]
                        prev4 = sym_bars[-4:]
                        _, bo, _, _, bc = closed
                        if is_long:
                            min8 = min(x[3] for x in prev8)
                            mid4 = (max(x[2] for x in prev4) + min(x[3] for x in prev4)) * 0.5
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
                            mid4 = (max(x[2] for x in prev4) + min(x[3] for x in prev4)) * 0.5
                            if not g.breakdown_paused and bc > max8:
                                g.breakdown_paused = True
                                g.last_event = f"[15m突破停开] 收{bc:.1f}>前8高{max8:.1f}，暂停开新空(止盈照常)"
                                changed = True
                            elif g.breakdown_paused and bc < bo and bc < mid4:
                                g.breakdown_paused = False
                                g.last_event = f"[15m企稳恢复] 阴线跌破中轨{mid4:.1f}，恢复开仓"
                                changed = True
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

                # 流速躲避（2秒内单向移动 >= flow_dodge_ticks -> 撤开仓挂单并静默20秒，隐身等着不买）
                fw = self._flow_windows.setdefault(g.id, [])
                fw.append((now_sec, last_p))
                while fw and now_sec - fw[0][0] > 2.0:
                    fw.pop(0)
                if len(fw) >= 2:
                    span = max(x[1] for x in fw) - min(x[1] for x in fw)
                    if span >= float(max(1, g.flow_dodge_ticks)) * tick and now_sec >= g.flow_hold_until:
                        g.flow_hold_until = now_sec + 20.0
                        if g.open_order_id and not g.open_cancelling:
                            if self._cancel_oid(api, g.open_order_id):
                                g.open_order_id = None
                                g.open_order_price = None
                            else:
                                g.open_cancelling = True
                        g.last_event = f"[流速躲避] 2秒急变{span:.1f}点，静默20s等着不开仓"
                        changed = True
                flow_busy = now_sec < g.flow_hold_until
                pause_open = flow_busy or (g.breakdown_pause_enable and g.breakdown_paused)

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
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    extra = g.effective_step_ticks - g.grid_step_points
                    step_pts = round_to_tick(base_pts + extra * tick, tick)
                    cand = last_p - step_pts if is_long else last_p + step_pts
                    g.next_open_price = self.next_empty_open_price(cand, is_long, step_pts, tick, g.entries)
                    changed = True

                # 1. 90% 滚动移单（流速躲避期间冻结）
                occ = (held / g.plan_lots) if g.plan_lots > 0 else 0.0
                if not flow_busy and g.roll_enable and g.plan_lots > 0:
                    if g.roll_side == "low" and (held <= 0 or occ >= 0.15):
                        g.roll_side = ""
                        if g.roll_acc_pts > 0:
                            g.roll_acc_pts = 0.0
                    elif g.roll_side == "high" and occ <= 0.85:
                        g.roll_side = ""
                        if g.roll_acc_pts > 0:
                            g.roll_acc_pts = 0.0

                    if not g.roll_side:
                        if held > 0 and occ < 0.10:
                            g.roll_side = "low"
                        elif occ >= 0.90:
                            g.roll_side = "high"

                    if not g.roll_side:
                        g.roll_need_pts = 0.0
                    elif g.roll_side == "high":
                        cand_ent: Optional[DynamicGridEntry] = None
                        shallow_dist = float("inf")
                        for e in g.entries:
                            dist = (e.entry_price - last_p) if is_long else (last_p - e.entry_price)
                            if dist > 0 and dist < shallow_dist:
                                shallow_dist = dist
                                cand_ent = e
                        if cand_ent is not None:
                            pct_factor = max(0, min(100, g.roll_pool_pct)) / 100.0
                            g.roll_need_pts = shallow_dist * cand_ent.volume * pct_factor
                            if g.roll_acc_pts >= g.roll_need_pts:
                                close_gap = sg if is_long else bg
                                raw_nt = round_to_tick(last_p + close_gap * tick if is_long else last_p - close_gap * tick, tick)
                                others = [x for x in g.entries if x.id != cand_ent.id]
                                new_target = self.next_empty_close_price(raw_nt, is_long, tick, others)
                                improves = (new_target < cand_ent.target_close_price) if is_long else (new_target > cand_ent.target_close_price)
                                if improves:
                                    old_tp = cand_ent.target_close_price
                                    cand_ent.target_close_price = new_target
                                    if cand_ent.tp_order_id and not cand_ent.tp_cancelling:
                                        if self._cancel_oid(api, cand_ent.tp_order_id):
                                            cand_ent.tp_order_id = None
                                            cand_ent.tp_price = None
                                        else:
                                            cand_ent.tp_cancelling = True
                                    if g.roll_need_pts > 0:
                                        g.roll_acc_pts = 0.0
                                    g.roll_count += 1
                                    g.last_event = f"[滚动移单] 满仓搬最浅套单 {old_tp:.1f}→{new_target:.1f} (门槛{g.roll_pool_pct}%)"
                                    changed = True
                        else:
                            g.roll_need_pts = 0.0
                    elif g.roll_side == "low" and not chase_frozen:
                        give_up = abs(last_p - g.next_open_price)
                        pct_factor = max(0, min(100, g.roll_pool_pct)) / 100.0
                        g.roll_need_pts = give_up * g.lots_per_order * pct_factor
                        if g.roll_acc_pts >= g.roll_need_pts and give_up >= tick:
                            cand_px = round_to_tick(last_p, tick)
                            if self.count_entries_at_price(g.entries, cand_px, tick) >= 2:
                                base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                                cand_px = self.next_empty_open_price(cand_px, is_long, base_pts, tick, g.entries)
                            g.next_open_price = cand_px
                            if g.open_order_id and not g.open_cancelling:
                                if self._cancel_oid(api, g.open_order_id):
                                    g.open_order_id = None
                                    g.open_order_price = None
                                else:
                                    g.open_cancelling = True
                            if g.roll_need_pts > 0:
                                g.roll_acc_pts = 0.0
                            g.roll_count += 1
                            g.last_event = f"[滚动移单] 低仓拉远单至盘口 {g.next_open_price:.1f} (门槛{g.roll_pool_pct}%)"
                            changed = True
                else:
                    g.roll_side = ""
                    g.roll_need_pts = 0.0

                # 2. 全仓位真空重排（流速/15m破位/15m超买防追期间冻结；单边区间：做多只拦ceil，做空只拦floor）
                in_band_now = (g.px_ceil is None or last_p <= g.px_ceil) if is_long else (g.px_floor is None or last_p >= g.px_floor)
                if not chase_frozen and g.rearrange_enable and g.plan_lots > 0 and in_band_now and held + g.lots_per_order <= g.plan_lots:
                    no_fill_sec = (now_ms - g.last_fill_ms) / 1000.0
                    cool_sec = (now_ms - g.last_rearrange_ms) / 1000.0
                    vac = 8.0 * tick
                    has_near_close = any(abs(e.target_close_price - last_p) <= vac for e in g.entries)
                    if (
                        not has_near_close
                        and abs(g.next_open_price - last_p) > vac
                        and no_fill_sec >= g.no_fill_rearrange_sec
                        and cool_sec >= 60.0
                    ):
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
                            g.last_event = f"[真空重排] 持仓{round(occ * 100)}%且{g.no_fill_rearrange_sec}s真空，拉远单至对手价 {target_open:.1f} 接链"
                            changed = True

                # 3. 维护每笔持仓的止盈排队挂单（近端止盈优先 + close_px防瞬时吃单 + 指数退避）
                backoff_sec = min(30.0, float(2 ** min(5, g.reject_streak))) if g.reject_streak > 0 else 0.0
                close_dir = "SELL" if is_long else "BUY"
                entries_for_tp = sorted(
                    g.entries,
                    key=lambda ent: ent.target_close_price if is_long else -ent.target_close_price,
                )
                for e in entries_for_tp:
                    if e.tp_cancelling:
                        continue
                    raw_tp = round_to_tick(e.target_close_price, tick)
                    tp_px = max(raw_tp, round_to_tick(ask1 + tick, tick)) if is_long else min(raw_tp, round_to_tick(bid1 - tick, tick))
                    if e.tp_order_id:
                        if e.tp_price is not None:
                            # 仅在目标止盈位变化，或此前因防吃单被外推且现可向目标位回拉时撤单重挂；
                            # 已在目标位排队的止盈挂单不因盘口逼近而推飞。
                            tol = tick * 0.4
                            need_reprice = (
                                (e.tp_price < raw_tp - tol or tp_px < e.tp_price - tol)
                                if is_long
                                else (e.tp_price > raw_tp + tol or tp_px > e.tp_price + tol)
                            )
                            if need_reprice:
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

                # 4. 维护开仓挂单（流速/15m破位期间暂停新开 + 隐身盘口触价 + 跳3格 + 单价硬上限<=2笔）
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
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    extra = g.effective_step_ticks - g.grid_step_points
                    step_pts = round_to_tick(base_pts + extra * tick, tick)
                    g.next_open_price = self.next_empty_open_price(g.next_open_price, is_long, step_pts, tick, g.entries)
                    changed = True

                open_px = round_to_tick(g.next_open_price, tick)
                # 若待开仓位滞留在价格上限/下限之外，且当前现价已回到有效区间内，立即将其拉回区间内接链
                if is_long and g.px_ceil is not None and open_px > g.px_ceil + tick * 0.4 and last_p <= g.px_ceil:
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    extra = g.effective_step_ticks - g.grid_step_points
                    step_pts = round_to_tick(base_pts + extra * tick, tick)
                    anchor = round_to_tick(min(last_p, g.px_ceil), tick)
                    g.next_open_price = self.next_empty_open_price(anchor, True, step_pts, tick, g.entries)
                    open_px = round_to_tick(g.next_open_price, tick)
                    changed = True
                elif (not is_long) and g.px_floor is not None and open_px < g.px_floor - tick * 0.4 and last_p >= g.px_floor:
                    base_pts = max(tick, round_to_tick(float(g.grid_step_points), tick))
                    extra = g.effective_step_ticks - g.grid_step_points
                    step_pts = round_to_tick(base_pts + extra * tick, tick)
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
