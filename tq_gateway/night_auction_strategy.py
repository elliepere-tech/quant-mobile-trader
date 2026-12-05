"""夜盘集合竞价「开盘捡钱包」轻量策略 (Night Auction Picker)

核心规则（对齐 DeepSeek Harness 原版思路并简化重构）：
1. 20:55:01 在夜盘集合竞价期间，以昨收盘价(pre_close)为基准自动双向挂限价单：
   - 买开：从 pre_close + buy_offset (如 -40) 起，向下每隔 step 点挂 lots_per_level 手，共 levels 档
   - 卖开：从 pre_close + sell_offset (如 +20) 起，向上每隔 step 点挂 lots_per_level 手，共 levels 档
2. 21:00:00 开盘瞬间：
   - 第一时间撤掉所有未成交的开仓挂单；
   - 对集合竞价已成交持仓，立即按 tp_offsets (+7/+10/+13 点) 分三批挂限价止盈平仓。
3. 21:01:00（开盘满 60 秒）：
   - 若仍有未平持仓，第一时间撤掉剩余止盈挂单并以对手价全部市价清仓止损。
"""

from __future__ import annotations

import json
import os
from dataclasses import asdict, dataclass, field
from datetime import datetime
from typing import Any, Dict, List


@dataclass
class AuctionTargetConfig:
    symbol: str
    buy_offset: float = -40.0   # 相对昨收盘偏移（负值=低挂买开）
    sell_offset: float = 20.0   # 相对昨收盘偏移（正值=高挂卖开）
    step_points: float = 2.0    # 档位步长（点，需为品种 tick 整数倍）
    lots_per_level: int = 5     # 每档手数
    levels: int = 5             # 挂单档数（默认 5,5,5,5,5）
    tp_offsets: tuple[float, float, float] = (7.0, 10.0, 13.0)
    enabled: bool = True


@dataclass
class AuctionRuntimeState:
    symbol: str
    pre_close: float = 0.0
    buy_start_px: float = 0.0
    sell_start_px: float = 0.0
    placed_today: bool = False
    opened_handled: bool = False
    stopped_handled: bool = False
    open_order_ids: List[str] = field(default_factory=list)
    tp_order_ids: List[str] = field(default_factory=list)
    filled_buy_lots: int = 0
    filled_buy_amt: float = 0.0
    filled_sell_lots: int = 0
    filled_sell_amt: float = 0.0
    last_event: str = "等待 20:55:01 集合竞价挂单"

    def to_dashboard(self) -> Dict[str, Any]:
        avg_buy = round(self.filled_buy_amt / self.filled_buy_lots, 2) if self.filled_buy_lots else 0.0
        avg_sell = round(self.filled_sell_amt / self.filled_sell_lots, 2) if self.filled_sell_lots else 0.0
        return {
            "symbol": self.symbol,
            "pre_close": self.pre_close,
            "buy_start_px": self.buy_start_px,
            "sell_start_px": self.sell_start_px,
            "filled_buy_lots": self.filled_buy_lots,
            "avg_buy_px": avg_buy,
            "filled_sell_lots": self.filled_sell_lots,
            "avg_sell_px": avg_sell,
            "last_event": self.last_event,
        }


DEFAULT_AUCTION_TARGETS: List[AuctionTargetConfig] = [
    AuctionTargetConfig("DCE.y2701"),
    AuctionTargetConfig("DCE.y2705"),
    AuctionTargetConfig("DCE.y2709"),
    AuctionTargetConfig("DCE.p2701"),
    AuctionTargetConfig("DCE.p2705"),
    AuctionTargetConfig("DCE.p2709"),
]

AUCTION_CONFIG_PATH = os.path.join(os.path.dirname(__file__), "auction_config.json")


def load_auction_targets(path: str = AUCTION_CONFIG_PATH) -> List[AuctionTargetConfig]:
    if not os.path.exists(path):
        return list(DEFAULT_AUCTION_TARGETS)
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    out: List[AuctionTargetConfig] = []
    for item in data.get("targets", []):
        out.append(AuctionTargetConfig(
            symbol=item["symbol"],
            buy_offset=float(item.get("buy_offset", -40.0)),
            sell_offset=float(item.get("sell_offset", 20.0)),
            step_points=float(item.get("step_points", 2.0)),
            lots_per_level=int(item.get("lots_per_level", 5)),
            levels=int(item.get("levels", 5)),
            enabled=bool(item.get("enabled", True)),
        ))
    return out or list(DEFAULT_AUCTION_TARGETS)


def save_auction_targets(targets: List[AuctionTargetConfig], path: str = AUCTION_CONFIG_PATH) -> None:
    payload = {
        "note": "每日夜盘前(20:55前)可按品种修改 buy_offset 与 sell_offset",
        "targets": [
            {
                "symbol": t.symbol,
                "enabled": t.enabled,
                "buy_offset": t.buy_offset,
                "sell_offset": t.sell_offset,
                "step_points": t.step_points,
                "lots_per_level": t.lots_per_level,
                "levels": t.levels,
            }
            for t in targets
        ],
    }
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)


class NightAuctionPicker:
    """可直接接入 TqApi 的夜盘竞价轻量控制器"""

    def __init__(self, targets: List[AuctionTargetConfig] | None = None) -> None:
        loaded = targets if targets is not None else load_auction_targets()
        self.targets: Dict[str, AuctionTargetConfig] = {t.symbol: t for t in loaded}
        self.states: Dict[str, AuctionRuntimeState] = {
            sym: AuctionRuntimeState(symbol=sym) for sym in self.targets
        }

    def update_target(self, symbol: str, **kwargs: Any) -> AuctionTargetConfig:
        cfg = self.targets.get(symbol) or AuctionTargetConfig(symbol=symbol)
        for k in ("buy_offset", "sell_offset", "step_points", "lots_per_level", "levels", "enabled"):
            if k in kwargs:
                setattr(cfg, k, kwargs[k])
        self.targets[symbol] = cfg
        self.states.setdefault(symbol, AuctionRuntimeState(symbol=symbol))
        save_auction_targets(list(self.targets.values()))
        return cfg

    @staticmethod
    def _round_tick(px: float, tick: float) -> float:
        return round(round(px / tick) * tick, 4)

    @staticmethod
    def _split_three(total: int) -> List[int]:
        if total <= 0:
            return []
        base, rem = divmod(total, 3)
        parts = [base + (1 if i < rem else 0) for i in range(3)]
        return [p for p in parts if p > 0]

    def reset_daily(self) -> None:
        for sym in self.states:
            self.states[sym] = AuctionRuntimeState(symbol=sym)

    def on_tick(self, api: Any, now: datetime | None = None) -> None:
        dt = now or datetime.now()
        hms = dt.hour * 10000 + dt.minute * 100 + dt.second

        for sym, cfg in self.targets.items():
            if not cfg.enabled:
                continue
            st = self.states[sym]
            q = api.get_quote(sym)
            tick = float(getattr(q, "price_tick", 2.0) or 2.0)
            pre_close = float(getattr(q, "pre_close", 0.0) or getattr(q, "pre_settlement", 0.0) or 0.0)
            if pre_close > 0:
                st.pre_close = pre_close
                st.buy_start_px = self._round_tick(pre_close + cfg.buy_offset, tick)
                st.sell_start_px = self._round_tick(pre_close + cfg.sell_offset, tick)

            # 1) 20:55:01 ~ 20:58:59 竞价挂双向网格单
            if not st.placed_today and 205501 <= hms < 205900 and st.pre_close > 0:
                step = max(tick, self._round_tick(cfg.step_points, tick))
                for lv in range(cfg.levels):
                    b_px = self._round_tick(st.buy_start_px - lv * step, tick)
                    s_px = self._round_tick(st.sell_start_px + lv * step, tick)
                    bo = api.insert_order(sym, direction="BUY", offset="OPEN", volume=cfg.lots_per_level, limit_price=b_px)
                    so = api.insert_order(sym, direction="SELL", offset="OPEN", volume=cfg.lots_per_level, limit_price=s_px)
                    st.open_order_ids.extend([bo.order_id, so.order_id])
                st.placed_today = True
                st.last_event = f"20:55 挂单 {cfg.levels}档×{cfg.lots_per_level}手 (买起{st.buy_start_px} / 卖起{st.sell_start_px})"

            # 2) 21:00:00 开盘：撤未成交单 + 统计成交 + 分三批挂 7/10/13 止盈
            if st.placed_today and not st.opened_handled and 210000 <= hms < 210100:
                for oid in st.open_order_ids:
                    o = api.get_order(oid)
                    filled = int(o.volume_orign - o.volume_left)
                    if filled > 0:
                        px = float(o.trade_price or o.limit_price or st.pre_close)
                        if o.direction == "BUY":
                            st.filled_buy_lots += filled
                            st.filled_buy_amt += filled * px
                        else:
                            st.filled_sell_lots += filled
                            st.filled_sell_amt += filled * px
                    if o.status == "ALIVE":
                        api.cancel_order(oid)

                if st.filled_buy_lots > 0:
                    avg_b = st.filled_buy_amt / st.filled_buy_lots
                    for qty, tp in zip(self._split_three(st.filled_buy_lots), cfg.tp_offsets):
                        tp_px = self._round_tick(avg_b + tp, tick)
                        to = api.insert_order(sym, direction="SELL", offset="CLOSE", volume=qty, limit_price=tp_px)
                        st.tp_order_ids.append(to.order_id)

                if st.filled_sell_lots > 0:
                    avg_s = st.filled_sell_amt / st.filled_sell_lots
                    for qty, tp in zip(self._split_three(st.filled_sell_lots), cfg.tp_offsets):
                        tp_px = self._round_tick(avg_s - tp, tick)
                        to = api.insert_order(sym, direction="BUY", offset="CLOSE", volume=qty, limit_price=tp_px)
                        st.tp_order_ids.append(to.order_id)

                st.opened_handled = True
                st.last_event = f"21:00 撤未成并挂三批止盈 (买成{st.filled_buy_lots}手 / 卖成{st.filled_sell_lots}手)"

            # 3) 21:01:00 满1分钟未全部平仓 -> 撤止盈挂单并以对手价全部强平止损
            if st.opened_handled and not st.stopped_handled and hms >= 210100:
                rem_long = 0
                rem_short = 0
                for oid in st.tp_order_ids:
                    o = api.get_order(oid)
                    if o.status == "ALIVE":
                        left = int(o.volume_left)
                        api.cancel_order(oid)
                        if o.direction == "SELL":
                            rem_long += left
                        else:
                            rem_short += left
                bid1 = float(getattr(q, "bid_price1", 0.0) or getattr(q, "last_price", 0.0))
                ask1 = float(getattr(q, "ask_price1", 0.0) or getattr(q, "last_price", 0.0))
                if rem_long > 0 and bid1 > 0:
                    api.insert_order(sym, direction="SELL", offset="CLOSE", volume=rem_long, limit_price=bid1)
                if rem_short > 0 and ask1 > 0:
                    api.insert_order(sym, direction="BUY", offset="CLOSE", volume=rem_short, limit_price=ask1)
                st.stopped_handled = True
                st.last_event = f"21:01 超时强平完毕 (平多{rem_long}手 / 平空{rem_short}手)"
