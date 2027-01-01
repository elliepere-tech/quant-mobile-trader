"""
期权配套执行与自动上移模块（OptionExecutor）

遵循原则：
1. 避开开盘前 5 分钟宽点差不稳定期；
2. 每次仅挂 1~2 手，买单挂在 bid1 ~ mid，卖单挂在 mid ~ ask1（绝不一次甩大单或扫对手盘）；
3. 挂单超过 35s 未成交自动撤单并按最新盘口重挂；
4. 自动上移（Roll Up）：
   - Put：当标的现价 >= 当前 Put 行权价 * (1 + opt_roll_up_pct/100) 时（默认 4%），
     先 1~2 手被动卖平旧 Put，再 1~2 手被动买开约 98.5% 虚值新 Put；
   - Covered Call：当标的接近 Call 行权价（>= 98% 行权价）或期货多单低于备兑底仓时，
     1~2 手被动减仓或上移到更虚值 Call。
"""
from __future__ import annotations

import re
import time
from dataclasses import dataclass
from typing import Any, Dict, Optional, Tuple


_OPT_RE = re.compile(r"^([A-Z]+)\.([a-zA-Z]+\d+)(-?)([CP])(-?)(\d+(?:\.\d+)?)$")


def parse_option_symbol(sym: str) -> Optional[Tuple[str, str, str, str, str, float]]:
    """Return (exchange, underlying_code, sep1, cp, sep2, strike) or None."""
    m = _OPT_RE.match((sym or "").strip())
    if not m:
        return None
    exch, ucode, s1, cp, s2, k_str = m.groups()
    return exch, ucode, s1, cp, s2, float(k_str)


def build_option_symbol(
    exch: str, ucode: str, s1: str, cp: str, s2: str, strike: float
) -> str:
    k_txt = str(int(round(strike))) if abs(strike - round(strike)) < 1e-6 else f"{strike:g}"
    return f"{exch}.{ucode}{s1}{cp}{s2}{k_txt}"


def infer_strike_step(exch: str, ucode: str, strike: float) -> float:
    if exch == "CFFEX" and ucode.startswith("MO"):
        return 100.0
    if exch == "DCE":
        if ucode.startswith(("y", "p")):
            return 100.0
        if ucode.startswith("m"):
            return 50.0
        if ucode.startswith("c"):
            return 20.0
    if exch == "SHFE" and ucode.startswith("ag"):
        return 100.0 if strike < 10000 else 200.0
    return 100.0


def round_to_tick(px: float, tick: float) -> float:
    if tick <= 0:
        return px
    return round(round(px / tick) * tick, 6)


@dataclass
class _WorkingOptOrder:
    order_id: str
    symbol: str
    direction: str  # BUY / SELL
    offset: str     # OPEN / CLOSE
    volume: int
    price: float
    created_ts: float


class OptionExecutor:
    """Lightweight passive 1-2 lot option builder & roll-up manager."""

    def __init__(self, slice_lots: int = 2, requote_sec: float = 35.0, max_spread_ticks: int = 12) -> None:
        self.slice_lots = max(1, slice_lots)
        self.requote_sec = max(10.0, requote_sec)
        self.max_spread_ticks = max(2, max_spread_ticks)
        self._working: Dict[str, _WorkingOptOrder] = {}
        self._last_eval_ts: float = 0.0

    @staticmethod
    def _in_stable_session() -> bool:
        lt = time.localtime()
        hhmm = lt.tm_hour * 100 + lt.tm_min
        # Avoid opening 10 minutes & pre-close tail: 09:10-11:25, 13:35-14:55, 21:10-22:55
        if (910 <= hhmm <= 1125) or (1335 <= hhmm <= 1455) or (2110 <= hhmm <= 2255):
            return True
        return False

    @staticmethod
    def _passive_price(q: Any, is_buy: bool) -> Optional[Tuple[float, int]]:
        bid1 = float(getattr(q, "bid_price1", 0.0) or 0.0)
        ask1 = float(getattr(q, "ask_price1", 0.0) or 0.0)
        bv1 = int(getattr(q, "bid_volume1", 0) or 0)
        av1 = int(getattr(q, "ask_volume1", 0) or 0)
        vol = int(getattr(q, "volume", 0) or 0)
        tick = float(getattr(q, "price_tick", 0.5) or 0.5)
        if bid1 <= 0 or ask1 <= 0 or ask1 < bid1 or bv1 <= 0 or av1 <= 0 or vol < 50:
            return None
        spread_ticks = int(round((ask1 - bid1) / tick)) if tick > 0 else 0
        mid = (bid1 + ask1) / 2.0
        px = round_to_tick(mid, tick)
        if is_buy:
            px = min(px, round_to_tick(ask1 - tick, tick)) if spread_ticks >= 2 else bid1
            px = max(px, bid1)
        else:
            px = max(px, round_to_tick(bid1 + tick, tick)) if spread_ticks >= 2 else ask1
            px = min(px, ask1)
        return px, spread_ticks

    def _reconcile_working(self, key: str, orders_map: Dict[str, Any], api: Any, now_ts: float) -> bool:
        """Return True if an active working order is still alive."""
        wo = self._working.get(key)
        if wo is None:
            return False
        o = orders_map.get(wo.order_id)
        if o is None:
            self._working.pop(key, None)
            return False
        status = str(getattr(o, "status", "") or "").upper()
        if status != "ALIVE":
            self._working.pop(key, None)
            return False
        if now_ts - wo.created_ts >= self.requote_sec:
            try:
                api.cancel_order(o)
            except Exception:
                pass
            self._working.pop(key, None)
            return False
        return True

    def step(
        self,
        api: Any,
        strategies: list,
        quotes: Dict[str, Any],
        positions: Dict[str, Any],
        orders_map: Dict[str, Any],
    ) -> None:
        now_ts = time.time()
        if now_ts - self._last_eval_ts < 5.0:
            return
        self._last_eval_ts = now_ts
        if not self._in_stable_session():
            return

        for g in strategies:
            if not getattr(g, "active", False) or not getattr(g, "opt_auto_enable", False):
                continue
            opt_sym = str(getattr(g, "opt_symbol", "") or "").strip()
            opt_lots = int(getattr(g, "opt_lots", 0) or 0)
            if not opt_sym or opt_lots <= 0:
                continue

            uq = quotes.get(g.symbol)
            u_px = float(getattr(uq, "last_price", 0.0) or 0.0) if uq is not None else 0.0
            parsed = parse_option_symbol(opt_sym)
            if parsed is None or u_px <= 0:
                continue

            exch, ucode, s1, cp, s2, strike = parsed
            roll_pct = max(1.0, float(getattr(g, "opt_roll_up_pct", 4.0) or 4.0))

            # 0) Partial Call-only trim when underlying rallies past opt_trim_price (keep Put residual value!)
            trim_px = float(getattr(g, "opt_trim_price", 0.0) or 0.0)
            trim_pct = max(0, min(100, int(getattr(g, "opt_trim_pct", 50) or 50)))
            call_lots_cur = int(getattr(g, "opt_call_lots", 0) or 0)
            if trim_px > 0 and not getattr(g, "opt_trimmed", False) and u_px >= trim_px and trim_pct > 0:
                keep_ratio = (100 - trim_pct) / 100.0
                if call_lots_cur > 0:
                    g.opt_call_lots = max(0, int(round(call_lots_cur * keep_ratio)))
                else:
                    # Pure LG (Put-only): only trim Put if no Call leg exists
                    g.opt_lots = max(0, int(round(g.opt_lots * keep_ratio)))
                g.opt_trimmed = True

            key_put = f"{g.id}:put"
            if not self._reconcile_working(key_put, orders_map, api, now_ts):
                pos = positions.get(opt_sym)
                cur_put = int(getattr(pos, "pos_long", 0) or 0) if pos is not None else 0

                # 0b) Close excess Put lots passively 1-2 at a time (e.g. after opt_trim_price triggers)
                if cur_put > g.opt_lots:
                    oq = quotes.get(opt_sym)
                    if oq is None:
                        try:
                            quotes[opt_sym] = api.get_quote(opt_sym)
                            positions[opt_sym] = api.get_position(opt_sym)
                        except Exception:
                            pass
                    else:
                        px_info = self._passive_price(oq, is_buy=False)
                        if px_info and px_info[1] <= self.max_spread_ticks:
                            vol = min(self.slice_lots, cur_put - g.opt_lots)
                            o = api.insert_order(
                                symbol=opt_sym, direction="SELL", offset="CLOSE",
                                volume=vol, limit_price=px_info[0],
                            )
                            oid = str(getattr(o, "order_id", "") or "")
                            if oid:
                                self._working[key_put] = _WorkingOptOrder(oid, opt_sym, "SELL", "CLOSE", vol, px_info[0], now_ts)
                # 1) Put Roll-Up when underlying rallies >= roll_pct above strike
                elif cp == "P" and cur_put > 0 and u_px >= strike * (1.0 + roll_pct / 100.0):
                    step_k = infer_strike_step(exch, ucode, strike)
                    new_k = round((u_px * 0.985) / step_k) * step_k
                    if new_k > strike + step_k * 0.5:
                        new_sym = build_option_symbol(exch, ucode, s1, "P", s2, new_k)
                        oq = quotes.get(opt_sym)
                        nq = quotes.get(new_sym)
                        if nq is None:
                            try:
                                quotes[new_sym] = api.get_quote(new_sym)
                                positions[new_sym] = api.get_position(new_sym)
                            except Exception:
                                pass
                        else:
                            px_info = self._passive_price(oq, is_buy=False)
                            if px_info and px_info[1] <= self.max_spread_ticks:
                                vol = min(self.slice_lots, cur_put)
                                o = api.insert_order(
                                    symbol=opt_sym, direction="SELL", offset="CLOSE",
                                    volume=vol, limit_price=px_info[0],
                                )
                                oid = str(getattr(o, "order_id", "") or "")
                                if oid:
                                    self._working[key_put] = _WorkingOptOrder(oid, opt_sym, "SELL", "CLOSE", vol, px_info[0], now_ts)
                                    g.opt_symbol = new_sym
                # 2) Passive 1-2 lot accumulation up to opt_lots
                elif cur_put < g.opt_lots:
                    oq = quotes.get(opt_sym)
                    if oq is None:
                        try:
                            quotes[opt_sym] = api.get_quote(opt_sym)
                            positions[opt_sym] = api.get_position(opt_sym)
                        except Exception:
                            pass
                    else:
                        px_info = self._passive_price(oq, is_buy=True)
                        if px_info and px_info[1] <= self.max_spread_ticks:
                            vol = min(self.slice_lots, g.opt_lots - cur_put)
                            o = api.insert_order(
                                symbol=opt_sym, direction="BUY", offset="OPEN",
                                volume=vol, limit_price=px_info[0],
                            )
                            oid = str(getattr(o, "order_id", "") or "")
                            if oid:
                                self._working[key_put] = _WorkingOptOrder(oid, opt_sym, "BUY", "OPEN", vol, px_info[0], now_ts)

            # 3) Symmetric trim for paired short Call (opt_call_symbol) if held > opt_call_lots
            call_sym = str(getattr(g, "opt_call_symbol", "") or "").strip()
            call_target = int(getattr(g, "opt_call_lots", 0) or 0)
            if call_sym:
                key_call = f"{g.id}:call"
                if not self._reconcile_working(key_call, orders_map, api, now_ts):
                    cpos = positions.get(call_sym)
                    cur_call = int(getattr(cpos, "pos_short", 0) or 0) if cpos is not None else 0
                    if cur_call > call_target:
                        cq = quotes.get(call_sym)
                        if cq is None:
                            try:
                                quotes[call_sym] = api.get_quote(call_sym)
                                positions[call_sym] = api.get_position(call_sym)
                            except Exception:
                                pass
                        else:
                            px_info = self._passive_price(cq, is_buy=True)
                            if px_info and px_info[1] <= self.max_spread_ticks:
                                vol = min(self.slice_lots, cur_call - call_target)
                                o = api.insert_order(
                                    symbol=call_sym, direction="BUY", offset="CLOSE",
                                    volume=vol, limit_price=px_info[0],
                                )
                                oid = str(getattr(o, "order_id", "") or "")
                                if oid:
                                    self._working[key_call] = _WorkingOptOrder(oid, call_sym, "BUY", "CLOSE", vol, px_info[0], now_ts)
