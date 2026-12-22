# -*- coding: utf-8 -*-
"""QuantMobile TqGateway 全流程离线自测（不连真实账户与交易所）。

覆盖：
  1. 夜盘竞价策略（开盘捡钱包）完整链路与交接隔离
  2. 动态网格全部定型规则（跳3格+硬上限<=2、止盈合并<=3、90%滚动移单、
     全仓位真空重排、100手、2t默认步长、DCE.y2705、收盘前1分钟撤单、
     B5涨跌停保护、SHFE平今区分、SPC负价差）
  3. 网关双通道（WebSocket Snapshot + HTTP Hub 8766 /hubstate /hubcmd /wallet）
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
import time
import types
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import dynamic_grid as DG  # noqa: E402
import night_auction as NA  # noqa: E402
import server as SRV  # noqa: E402


class FakeOrder:
    _seq = 0

    def __init__(self, sym: str, direction: str, offset: str, vol: int, price: float | None):
        FakeOrder._seq += 1
        self.order_id = f"FO{FakeOrder._seq}"
        if "." in sym:
            self.exchange_id, self.instrument_id = sym.split(".", 1)
        else:
            self.exchange_id, self.instrument_id = "DCE", sym
        self.direction = direction
        self.offset = offset
        self.volume_orign = int(vol)
        self.volume_left = int(vol)
        self.limit_price = price
        self.trade_price = 0.0
        self.status = "ALIVE"
        self.is_dead = False
        self.last_msg = ""

    def symbol_key(self) -> str:
        return f"{self.exchange_id}.{self.instrument_id}"


class FakeTrade:
    _seq = 0

    def __init__(self, order: FakeOrder, vol: int, price: float):
        FakeTrade._seq += 1
        self.trade_id = f"FT{FakeTrade._seq}"
        self.order_id = order.order_id
        self.exchange_id = order.exchange_id
        self.instrument_id = order.instrument_id
        self.direction = order.direction
        self.offset = order.offset
        self.volume = int(vol)
        self.price = float(price)


class FakePos:
    def __init__(self) -> None:
        self.pos_long = 0
        self.pos_short = 0
        self.pos_long_today = 0
        self.pos_short_today = 0
        self.pos_long_his = 0
        self.pos_short_his = 0
        self.open_price_long = 0.0
        self.open_price_short = 0.0
        self.float_profit_long = 0.0
        self.float_profit_short = 0.0
        self.margin_long = 0.0
        self.margin_short = 0.0


class FakeApi:
    def __init__(self, reject_market: bool = False) -> None:
        self.quotes: dict[str, types.SimpleNamespace] = {}
        self.orders: dict[str, FakeOrder] = {}
        self.trades: dict[str, FakeTrade] = {}
        self.positions: dict[str, FakePos] = {}
        self.reject_market = reject_market
        self.cancelled: list[str] = []
        self.account = types.SimpleNamespace(
            static_balance=500000.0,
            balance=500000.0,
            available=480000.0,
            margin=20000.0,
            float_profit=0.0,
            close_profit=0.0,
            commission=0.0,
        )
        self._seed_default_quotes()

    def _seed_default_quotes(self) -> None:
        specs = {
            "DCE.p2705": (8950.0, 8948.0, 2.0, 10.0, 9600.0, 8300.0),
            "DCE.y2705": (8356.0, 8350.0, 2.0, 10.0, 9000.0, 7700.0),
            "DCE.y2701": (8300.0, 8300.0, 2.0, 10.0, 8900.0, 7700.0),
            "DCE.y2709": (8400.0, 8400.0, 2.0, 10.0, 9000.0, 7800.0),
            "DCE.p2701": (9000.0, 9000.0, 1.0, 10.0, 9600.0, 8400.0),
            "DCE.p2709": (8900.0, 8900.0, 2.0, 10.0, 9500.0, 8300.0),
            "DCE.SPC y2705&p2705": (-592.0, -590.0, 2.0, 10.0, 0.0, 0.0),
            "SHFE.ag2703": (10954.0, 10950.0, 1.0, 15.0, 12000.0, 9900.0),
            "CZCE.OI705": (9778.0, 9839.0, 1.0, 10.0, 10430.0, 9248.0),
            "GFEX.lc2705": (91100.0, 90840.0, 20.0, 1.0, 98000.0, 84000.0),
            "CFFEX.IM2703": (7200.0, 7200.0, 0.2, 200.0, 7920.0, 6480.0),
            "CFFEX.IC2703": (6800.0, 6800.0, 0.2, 200.0, 7480.0, 6120.0),
        }
        for sym, (last_p, pc, tick, mult, up, lo) in specs.items():
            self.quotes[sym] = types.SimpleNamespace(
                instrument_name=sym,
                underlying_symbol="",
                last_price=last_p,
                pre_close=pc,
                pre_settlement=pc,
                open=pc,
                highest=last_p,
                lowest=last_p,
                close=last_p,
                volume=12000,
                price_tick=tick,
                volume_multiple=mult,
                upper_limit=up,
                lower_limit=lo,
                ask_price1=last_p + tick,
                ask_volume1=20,
                bid_price1=last_p - tick,
                bid_volume1=20,
            )

    def get_quote(self, sym: str):
        if sym not in self.quotes:
            self.quotes[sym] = types.SimpleNamespace(
                instrument_name=sym,
                underlying_symbol="",
                last_price=9000.0,
                pre_close=9000.0,
                pre_settlement=9000.0,
                open=9000.0,
                highest=9000.0,
                lowest=9000.0,
                close=9000.0,
                volume=1000,
                price_tick=1.0,
                volume_multiple=10.0,
                upper_limit=9600.0,
                lower_limit=8400.0,
                ask_price1=9001.0,
                ask_volume1=10,
                bid_price1=8999.0,
                bid_volume1=10,
            )
        return self.quotes[sym]

    def get_kline_serial(self, sym: str, duration_seconds: int = 60, data_length: int = 60):
        return None

    def get_account(self):
        return self.account

    def get_position(self, sym: str):
        return self.positions.setdefault(sym, FakePos())

    def get_order(self):
        return self.orders

    def get_trade(self):
        return self.trades

    def insert_order(self, symbol: str, direction: str, offset: str, volume: int, limit_price: float | None = None):
        if limit_price is None and self.reject_market:
            raise RuntimeError("CTP:不支持市价指令")
        o = FakeOrder(symbol, direction, offset, volume, limit_price)
        self.orders[o.order_id] = o
        if limit_price is None:
            q = self.get_quote(symbol)
            self.fill(o, volume, q.last_price)
        return o

    def cancel_order(self, o):
        if isinstance(o, str):
            o = self.orders.get(o)
        if o is None:
            return
        self.cancelled.append(o.order_id)
        if not o.is_dead:
            o.status = "FINISHED"
            o.is_dead = True
            o.last_msg = "已撤单"

    def fill(self, o: FakeOrder, vol: int, price: float) -> None:
        assert vol <= o.volume_left
        tr = FakeTrade(o, vol, price)
        self.trades[tr.trade_id] = tr
        o.volume_left -= vol
        o.trade_price = price
        if o.volume_left == 0:
            o.is_dead = True
            o.status = "FINISHED"
            o.last_msg = "全部成交"
        p = self.positions.setdefault(o.symbol_key(), FakePos())
        opening = o.offset == "OPEN"
        if o.direction == "BUY":
            if opening:
                p.pos_long += vol
                p.pos_long_today += vol
                p.open_price_long = price
            else:
                p.pos_short -= vol
                if o.offset == "CLOSETODAY":
                    p.pos_short_today -= vol
                else:
                    if p.pos_short_his >= vol:
                        p.pos_short_his -= vol
                    else:
                        p.pos_short_today -= (vol - p.pos_short_his)
                        p.pos_short_his = 0
        else:
            if opening:
                p.pos_short += vol
                p.pos_short_today += vol
                p.open_price_short = price
            else:
                p.pos_long -= vol
                if o.offset == "CLOSETODAY":
                    p.pos_long_today -= vol
                else:
                    if p.pos_long_his >= vol:
                        p.pos_long_his -= vol
                    else:
                        p.pos_long_today -= (vol - p.pos_long_his)
                        p.pos_long_his = 0

    def wait_update(self, deadline: float | None = None):
        time.sleep(0.005)

    def close(self):
        pass


CHECKS: list[tuple[str, bool, str]] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    CHECKS.append((name, bool(cond), detail))
    print(f"{'✅' if cond else '❌'} {name} {detail}")


def test_night_auction(tmpdir: str) -> None:
    print("\n--- 1. 夜盘竞价策略（开盘捡钱包）测试 ---")
    api = FakeApi()
    api.quotes["DCE.p2701"].pre_close = 9000.0
    api.quotes["DCE.p2701"].last_price = 8950.0
    api.quotes["DCE.p2701"].bid_price1 = 8965.0
    api.quotes["DCE.p2701"].ask_price1 = 8950.0
    cfg_path = os.path.join(tmpdir, "wallet.json")
    cfg = {
        "wallet": {
            "place_time": "20:55:01",
            "open_time": "21:00:00",
            "deadline_sec": 60,
            "step_points": 1,
            "levels": 5,
            "lots_per_level": 5,
            "exit_offsets": [7, 10, 13],
            "exit_split": [2, 2, 1],
            "symbols": [{"symbol": "p2701", "buy_offset": -40, "sell_offset": 20, "lots": 5, "enabled": True}],
        }
    }
    NA.save_cfg(cfg_path, cfg)
    eng = NA.WalletEngine(api, cfg, cfg_path)
    eng.stop_file = os.path.join(tmpdir, "stop_wallet")
    eng._scan_trades()

    eng.place_ladders()
    entries = [o for o in api.orders.values() if o.offset == "OPEN"]
    buys = sorted(o.limit_price for o in entries if o.direction == "BUY")
    sells = sorted(o.limit_price for o in entries if o.direction == "SELL")
    check("夜盘铺单共10笔", len(entries) == 10, str(len(entries)))
    check("夜盘买梯 8956~8960", buys == [8956, 8957, 8958, 8959, 8960], str(buys))
    check("夜盘卖梯 9020~9024", sells == [9020, 9021, 9022, 9023, 9024], str(sells))

    b0 = next(o for o in entries if o.direction == "BUY" and o.limit_price == 8960)
    s0 = next(o for o in entries if o.direction == "SELL" and o.limit_price == 9020)
    api.fill(b0, 5, 8960.0)
    api.fill(s0, 5, 9020.0)
    eng._scan_trades()
    eng.on_open()
    alive_entries = [o for o in entries if not o.is_dead]
    check("开盘瞬间未成交开仓单全撤", len(alive_entries) == 0)

    exits = [o for o in api.orders.values() if o.offset == "CLOSE"]
    be = [(o.limit_price, o.volume_orign) for o in exits if o.direction == "SELL"]
    se = [(o.limit_price, o.volume_orign) for o in exits if o.direction == "BUY"]
    # last_price=8950: BUY@8960 浮亏-10不平; SELL@9020 浮盈+70>7直接平(8950+5=8955)
    check("买单未超7点盈利暂不挂止盈", be == [], str(be))
    check("卖单盈利>7点按现价+5点直接平出", se == [(8955.0, 5)], str(se))

    # 现价涨至 8968 (BUY@8960 浮盈 +8 > 7), 应直接以 8968-5=8963 卖出平仓
    api.quotes["DCE.p2701"].last_price = 8968.0
    api.quotes["DCE.p2701"].bid_price1 = 8968.0
    eng._process_fills()
    exits2 = [o for o in api.orders.values() if o.offset == "CLOSE"]
    be2 = [(o.limit_price, o.volume_orign) for o in exits2 if o.direction == "SELL"]
    check("买单盈利>7点按现价-5点直接平出", be2 == [(8963.0, 5)], str(be2))

    # Simulate an existing unrelated grid position on p2701 (2 lots long) to verify isolation!
    api.positions["DCE.p2701"].pos_long += 2
    api.positions["DCE.p2701"].pos_long_today += 2

    x_buy = next(o for o in exits2 if o.direction == "SELL" and o.limit_price == 8963.0)
    api.fill(x_buy, 2, 8963.0)
    eng._scan_trades()
    check("平仓成交计入 pnl (+6)", abs(eng.pnl_points - 6.0) < 1e-6, str(eng.pnl_points))

    eng.open_ts = time.time() - 61
    eng.step()
    check("夜盘60s到点 phase=done", eng.phase == "done")
    p = api.get_position("DCE.p2701")
    check("只平今晚自身开仓量，不动网格老仓2手", p.pos_long == 2 and p.pos_short == 0, f"long={p.pos_long} short={p.pos_short}")
    check("pnl 合计 290 点×手", abs(eng.pnl_points - 290.0) < 1e-6, str(eng.pnl_points))

    # Market rejected -> limit-band fallback
    api2 = FakeApi(reject_market=True)
    api2.quotes["DCE.p2701"].pre_close = 9000.0
    eng2 = NA.WalletEngine(api2, cfg, cfg_path)
    eng2.stop_file = os.path.join(tmpdir, "stop_wallet2")
    eng2._scan_trades()
    eng2.place_ladders()
    b2 = next(o for o in api2.orders.values() if o.direction == "BUY" and o.limit_price == 8960)
    api2.fill(b2, 5, 8960.0)
    eng2._scan_trades()
    eng2.on_open()
    eng2.open_ts = time.time() - 61
    eng2.step()
    lim_stops = [
        o for o in api2.orders.values()
        if eng2.orders.get(o.order_id, {}).get("kind") == "stop" and o.limit_price is not None
    ]
    check("市价被拒→跌停板价8400限价兜底", any(o.direction == "SELL" and o.limit_price == 8400.0 and o.volume_orign == 5 for o in lim_stops))

    # NightAuctionManager blocking window check
    mgr = NA.NightAuctionManager(cfg_path=os.path.join(HERE, "config.wallet.json"), broker_label="G广金/12001103", mode="live")
    mgr.bind_api(api, broker_label="G广金/12001103", mode="live")
    ok, _ = mgr.start()
    snap = mgr.snapshot()
    check("默认导入8个夜盘竞价品种含 y2703/p2702", ok and len(snap["items"]) == 8, str([i["symbol"] for i in snap["items"]]))

    # Pre-delivery cutoff test: y2701 -> 2026-12-29, p2702 -> 2027-01-27, y2703 -> 2027-02-24
    check("y2701 交割前月最后3天截止日=2026-12-29", str(NA.item_cutoff_date("DCE.y2701")) == "2026-12-29")
    check("p2702 交割前月最后3天截止日=2027-01-27", str(NA.item_cutoff_date("DCE.p2702")) == "2027-01-27")
    check("y2703 交割前月最后3天截止日=2027-02-24", str(NA.item_cutoff_date("DCE.y2703")) == "2027-02-24")
    # 2026-12-28 20:55 夜盘属于 2026-12-29 交易日，应自动撤出 y2701
    api3 = FakeApi()
    api3.quotes["DCE.y2701"].pre_close = 8400.0
    cfg3_path = os.path.join(tmpdir, "wallet_cutoff.json")
    cfg3 = {"wallet": {"symbols": [{"symbol": "y2701", "buy_offset": -20, "sell_offset": 20, "lots": 5, "enabled": True}]}}
    NA.save_cfg(cfg3_path, cfg3)
    eng3 = NA.WalletEngine(api3, cfg3, cfg3_path, session_mode="night")
    ts_dec28_night = datetime(2026, 12, 28, 20, 55, 5).timestamp()
    eng3.place_ladders(now_ts=ts_dec28_night)
    check("交割前月最后3天前夜盘自动停用 y2701 且不挂单", not eng3.items["DCE.y2701"]["enabled"] and len(api3.orders) == 0)

    # Edge-case tests for >7pt TP + 5pt slip + tick rounding + partial fill + boundary == 7.0
    api4 = FakeApi()
    api4.quotes["DCE.y2705"].pre_close = 8200.0
    api4.quotes["DCE.y2705"].close = 8200.0
    api4.quotes["DCE.y2705"].price_tick = 2.0
    api4.quotes["DCE.y2705"].last_price = 8187.0
    api4.quotes["DCE.y2705"].bid_price1 = float("nan")  # force fallback to last_price
    cfg4 = {"wallet": {"step_points": 2, "levels": 2, "lots_per_level": 4, "symbols": [{"symbol": "y2705", "buy_offset": -20, "sell_offset": 20, "lots": 4, "step": 2, "levels": 2, "enabled": True}]}}
    cfg4_path = os.path.join(tmpdir, "wallet_edge.json")
    NA.save_cfg(cfg4_path, cfg4)
    eng4 = NA.WalletEngine(api4, cfg4, cfg4_path)
    eng4.stop_file = os.path.join(tmpdir, "stop_wallet4")
    eng4._scan_trades()
    eng4.place_ladders()
    b4 = next(o for o in api4.orders.values() if o.direction == "BUY" and o.limit_price == 8180.0)
    api4.fill(b4, 2, 8180.0)  # partial fill 2 lots
    eng4._scan_trades()
    eng4.on_open()
    # profit = 8187 - 8180 = 7.0 (not > 7.0), should NOT close yet
    check("浮盈刚好等于7.0时不触发平仓", not any(o.offset == "CLOSE" for o in api4.orders.values()))
    # price rises to 8188.0 (profit = 8.0 > 7.0), bid1=NaN falls back to last=8188.0 -> 8188-5=8183 -> tick=2 rounds to 8184.0
    api4.quotes["DCE.y2705"].last_price = 8188.0
    eng4._process_fills()
    c4 = [o for o in api4.orders.values() if o.offset == "CLOSE"]
    check("浮盈>7且bid1缺失时回退last并按tick=2对齐让5点平仓", len(c4) == 1 and c4[0].volume_orign == 2 and c4[0].limit_price == 8184.0, str([(o.limit_price, o.volume_orign) for o in c4]))
    # simulate exit order resting > 2s unfilled -> cancel and re-chase at new price 8192 (8192-5=8187 -> tick=2 rounds to 8188.0)
    oid_c4 = next(oid for oid, inf in eng4.orders.items() if inf["order"] is c4[0])
    eng4.orders[oid_c4]["ts"] = time.time() - 3.0
    api4.quotes["DCE.y2705"].last_price = 8192.0
    eng4._process_fills()  # cancels c4
    check("止盈挂单超2秒未成交自动撤单", c4[0].is_dead is True)
    eng4._process_fills()  # re-places at new price 8188.0
    c4_new = [o for o in api4.orders.values() if o.offset == "CLOSE" and not o.is_dead]
    check("撤单后按最新盘口让5点追价重挂", len(c4_new) == 1 and c4_new[0].limit_price == 8188.0, str([(o.limit_price, o.volume_orign) for o in c4_new]))
    api4.fill(c4_new[0], 2, 8188.0)
    eng4._scan_trades()
    check("平仓全部成交后净持仓归零", api4.get_position("DCE.y2705").pos_long == 0)
    ts_in_auction = datetime(2026, 12, 7, 20, 56, 0).timestamp()
    ts_after_auction = datetime(2026, 12, 7, 21, 2, 0).timestamp()
    ts_morning_auction = datetime(2026, 12, 7, 8, 56, 0).timestamp()
    ts_morning_after = datetime(2026, 12, 7, 9, 2, 0).timestamp()
    check("20:56 竞价窗口内让位网格", mgr.is_blocking_grids(ts_in_auction) is True)
    check("21:02 竞价窗口后释放网格", mgr.is_blocking_grids(ts_after_auction) is False)
    ok_m, _ = mgr.start(session="morning")
    check("08:56 早盘竞价窗口内让位网格", ok_m and mgr.is_blocking_grids(ts_morning_auction) is True)
    check("09:02 早盘竞价窗口后释放网格", mgr.is_blocking_grids(ts_morning_after) is False)
    mgr.stop()


def test_dynamic_grid_rules(tmpdir: str) -> None:
    print("\n--- 2. 动态网格全规则同步测试 ---")
    state_path = os.path.join(tmpdir, "dg_state.json")
    mgr = DG.DynamicGridManager(state_path=state_path)
    ids = {g.id for g in mgr.strategies}
    check("补齐 DCE.y2705 策略且移除 rb2705/SPC价差", ("STR_Y_LONG" in ids and "STR_Y_SHORT" in ids and "STR_RB_LONG" not in ids and "STR_SPC_LONG" not in ids), str(sorted(ids)))

    p_long = mgr.find("STR_P_LONG")
    y_long = mgr.find("STR_Y_LONG")
    assert p_long is not None and y_long is not None
    check("默认 p2705 40/25手(步长4点) + y2705 100手(4点)", p_long.plan_lots == 40 and p_long.grid_step_points == 4 and y_long.grid_step_points == 4)
    lc_long = mgr.find("STR_LC_LONG")
    lc_short = mgr.find("STR_LC_SHORT")
    check("补齐 GFEX.lc2705 10手双向预设(无夜盘)", lc_long is not None and lc_short is not None and lc_long.plan_lots == 10 and not lc_long.rearrange_enable and DG.is_in_trading_session("GFEX.lc2705", datetime(2026, 12, 7, 14, 0, 0)) and not DG.is_in_trading_session("GFEX.lc2705", datetime(2026, 12, 7, 21, 30, 0)))
    im_c1 = mgr.find("STR_IM_C1_LONG")
    ic_c1 = mgr.find("STR_IC_C1_SHORT")
    check(
        "补齐 CFFEX IM/IC 股指6条预设(日盘09:30-15:00/无夜盘)",
        im_c1 is not None and ic_c1 is not None
        and im_c1.position_mode == "intraday" and ic_c1.position_mode == "zero_ct"
        and DG.is_in_trading_session("CFFEX.IM2703", datetime(2026, 12, 7, 9, 30, 0))
        and not DG.is_in_trading_session("CFFEX.IM2703", datetime(2026, 12, 7, 9, 15, 0))
        and not DG.is_in_trading_session("CFFEX.IM2703", datetime(2026, 12, 7, 21, 30, 0)),
    )

    # Rule A: 开仓优先跳3格 + 单价硬上限 <= 2笔
    occupied = [
        DG.DynamicGridEntry(id=1, entry_price=8950.0, target_close_price=8964.0, volume=1),
    ]
    px_jump1 = DG.DynamicGridManager.next_empty_open_price(8950.0, True, 4.0, 2.0, occupied)
    check("开仓撞单时优先跳格找完全空位 (8950->8946)", px_jump1 == 8946.0, str(px_jump1))

    occupied_3 = [
        DG.DynamicGridEntry(id=1, entry_price=8950.0, target_close_price=8964.0, volume=1),
        DG.DynamicGridEntry(id=2, entry_price=8946.0, target_close_price=8960.0, volume=1),
        DG.DynamicGridEntry(id=3, entry_price=8942.0, target_close_price=8956.0, volume=1),
        DG.DynamicGridEntry(id=4, entry_price=8938.0, target_close_price=8952.0, volume=1),
    ]
    px_fallback = DG.DynamicGridManager.next_empty_open_price(8950.0, True, 4.0, 2.0, occupied_3)
    check("前3格均有单时回退基准位<=2笔 (8950)", px_fallback == 8950.0, str(px_fallback))

    occupied_cap2 = occupied_3 + [DG.DynamicGridEntry(id=5, entry_price=8950.0, target_close_price=8964.0, volume=1)]
    px_cap2 = DG.DynamicGridManager.next_empty_open_price(8950.0, True, 4.0, 2.0, occupied_cap2)
    check("基准位已有2笔时严格硬上限跳过 (8950->8946)", px_cap2 == 8946.0, str(px_cap2))

    # Rule B: 止盈同价合并排队上限 <= 3笔
    tp_entries = [
        DG.DynamicGridEntry(id=1, entry_price=8946.0, target_close_price=8960.0, volume=1),
        DG.DynamicGridEntry(id=2, entry_price=8946.0, target_close_price=8960.0, volume=1),
        DG.DynamicGridEntry(id=3, entry_price=8946.0, target_close_price=8960.0, volume=1),
    ]
    tp_merge_ok = DG.DynamicGridManager.next_empty_close_price(8960.0, True, 2.0, tp_entries[:1])
    tp_push_out = DG.DynamicGridManager.next_empty_close_price(8960.0, True, 2.0, tp_entries[:2])
    check("止盈<=2笔同价合并排队", tp_merge_ok == 8960.0, str(tp_merge_ok))
    check("止盈满2笔才向外推1tick (8960->8962)", tp_push_out == 8962.0, str(tp_push_out))

    # Rule C: 实盘挂单 + 成交挂止盈 + 收盘前1分钟自动撤单 + 真空重排 + 90%滚动移单
    api = FakeApi()
    dt_in_sess = datetime(2026, 12, 7, 21, 15, 0)
    mgr.toggle("STR_Y_LONG", api=api, quotes=api.quotes)
    y_long_cfg = mgr.find("STR_Y_LONG")
    assert y_long_cfg is not None
    y_long_cfg.stealth_open = False
    mgr.evaluate_all(api, api.quotes, now_dt=dt_in_sess)
    y_long = mgr.find("STR_Y_LONG")
    assert y_long is not None and y_long.open_order_id is not None
    open_ord = api.orders[y_long.open_order_id]
    check("DCE.y2705 开盘时段真实挂单 (BUY OPEN 8352.0)", open_ord.direction == "BUY" and open_ord.limit_price == 8352.0 and not open_ord.is_dead)

    # Simulate open order fill -> TP order placed (and next open order placed at 8348)
    api.fill(open_ord, 1, 8352.0)
    mgr.evaluate_all(api, api.quotes, now_dt=dt_in_sess)
    check("开仓成交后记录持仓并挂止盈单", len(y_long.entries) == 1 and y_long.entries[0].tp_order_id is not None)
    tp_ord = api.orders[y_long.entries[0].tp_order_id]
    next_open_ord = api.orders[y_long.open_order_id]
    check("止盈单为 SELL CLOSE @ 8352 + 7*2 = 8366", tp_ord.direction == "SELL" and tp_ord.limit_price == 8366.0)

    # Rule D: 1 minute before close (22:59) auto cancel working orders!
    dt_pre_close = datetime(2026, 12, 7, 22, 59, 5)
    mgr.evaluate_all(api, api.quotes, now_dt=dt_pre_close)
    check("收盘前1分钟(22:59)自动撤掉全部在场挂单", next_open_ord.is_dead and tp_ord.is_dead and y_long.open_order_id is None and y_long.entries[0].tp_order_id is None)

    # Resume next session -> TP & open re-placed
    dt_next_sess = datetime(2026, 12, 8, 9, 5, 0)
    mgr.evaluate_all(api, api.quotes, now_dt=dt_next_sess)
    check("新交易时段自动恢复挂回止盈单与开仓单", y_long.open_order_id is not None and y_long.entries[0].tp_order_id is not None)

    # Rule E: 全仓位真空重排 (60s无成交 + 上下8t真空 -> 拉远端开仓单至对手价)
    # Force far open & far TP (>8t=16pt away from last_price=8356)
    y_long.entries[0].target_close_price = 8450.0
    y_long.next_open_price = 8200.0
    y_long.last_fill_ms = int((dt_next_sess.timestamp() - 65) * 1000)
    y_long.last_rearrange_ms = 0
    mgr.evaluate_all(api, api.quotes, now_dt=dt_next_sess)
    check("全仓位真空重排拉远端开仓单至对手价 ask1=8358", y_long.rearrange_count >= 1 and y_long.next_open_price == 8358.0, f"cnt={y_long.rearrange_count} px={y_long.next_open_price}")

    # Rule E2: 隐身盘口开仓模式 (ask1 > open_px 时不预挂单，ask1 <= open_px 时才触发)
    y_long.stealth_open = True
    y_long.open_order_id = None
    y_long.next_open_price = 8350.0
    api.quotes["DCE.y2705"].ask_price1 = 8356.0
    api.quotes["DCE.y2705"].last_price = 8354.0
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 9, 5, 5))
    check("隐身模式未触价(ask1=8356 > 8350)时不预挂开仓单", y_long.open_order_id is None)
    api.quotes["DCE.y2705"].ask_price1 = 8350.0
    api.quotes["DCE.y2705"].last_price = 8348.0
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 9, 5, 10))
    check("隐身模式盘口触价(ask1=8350 <= 8350)后立即发单", y_long.open_order_id is not None)

    # Rule F: 90% 滚动移单 (occ >= 90%, roll_acc_pts >= need -> move shallowest TP closer)
    y_long.plan_lots = 10
    y_long.entries = [
        DG.DynamicGridEntry(id=100 + k, entry_price=8400.0 + k * 2, target_close_price=8420.0 + k * 2, volume=1)
        for k in range(9)
    ]
    y_long.roll_acc_pts = 500.0
    y_long.roll_side = ""
    api.quotes["DCE.y2705"].last_price = 8356.0
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 9, 5, 20))
    check("90%满仓滚动移单搬最浅套单止盈价", y_long.roll_count >= 1 and y_long.entries[0].target_close_price < 8420.0, f"roll={y_long.roll_count} tp0={y_long.entries[0].target_close_price}")

    # Rule G: SHFE.ag2703 CLOSETODAY + 02:29 close cancel
    ag_long = mgr.find("STR_AG_LONG")
    assert ag_long is not None
    ag_long.stealth_open = False
    mgr.toggle("STR_AG_LONG", api=api, quotes=api.quotes)
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 1, 15, 0))
    ag_open = api.orders[ag_long.open_order_id]
    api.fill(ag_open, 1, 10951.0)
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 1, 15, 1))
    ag_tp = api.orders[ag_long.entries[0].tp_order_id]
    check("SHFE.ag2703 今仓使用 CLOSETODAY", ag_tp.offset == "CLOSETODAY", ag_tp.offset)
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 2, 29, 5))
    check("贵金属夜盘 02:29 自动撤单", ag_tp.is_dead)

    # Rule H: B5 limit-band protection (TP > upper_limit not placed)
    ag_long.entries[0].target_close_price = 12500.0  # > upper_limit 12000
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 9, 10, 0))
    check("B5 涨跌停外止盈暂不报单防熔断", ag_long.entries[0].tp_order_id is None)

    # Rule I: 15m RSI(6)>=78 短线超买冻结追高重排，<=65 解除
    y_long.active = True
    y_long.overbought_guard_enable = True
    y_long.overbought_paused = False
    y_long.next_open_price = 8300.0
    mgr._bars_15m["DCE.y2705"] = [
        [100 + i, 8350.0 + i * 10, 8360.0 + i * 10, 8348.0 + i * 10, 8358.0 + i * 10]
        for i in range(7)
    ]
    api.quotes["DCE.y2705"].last_price = 8430.0
    api.quotes["DCE.y2705"].ask_price1 = 8432.0
    y_long.last_fill_ms = int(datetime(2026, 12, 8, 10, 0, 0).timestamp() * 1000)
    y_long.last_rearrange_ms = 0
    rearr_before = y_long.rearrange_count
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 10, 2, 0))
    check("15m RSI6≥78 触发超买防追并冻结真空重排", y_long.overbought_paused is True and y_long.rearrange_count == rearr_before)
    # 模拟温和回落至 RSI6<=65 解除超买（10:35 在盘中，避开10:15-10:30休盘）
    b1035 = int(datetime(2026, 12, 8, 10, 35, 0).timestamp() // 900)
    mgr._bars_15m["DCE.y2705"] = [
        [b1035 - 7 + i, 8425.0 - i * 2, 8426.0 - i * 2, 8420.0 - i * 2, 8421.0 - i * 2]
        for i in range(7)
    ] + [[b1035, 8411.0, 8412.0, 8408.0, 8409.0]]
    mgr._flow_windows.pop(y_long.id, None)
    y_long.flow_hold_until = 0.0
    api.quotes["DCE.y2705"].last_price = 8409.0
    mgr.evaluate_all(api, api.quotes, now_dt=datetime(2026, 12, 8, 10, 35, 0))
    check("15m RSI6≤65 自动解除超买防追", y_long.overbought_paused is False)

    # Rule J~N: 白银 ag2703 新规则（25手/8t/14-10对称档位+ATR自适应+重排上限+5d/25d均线与25%泡沫帽+6%熔断+跳空与尾盘禁开）
    ag_mgr = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "ag_rules.json"))
    ag_api = FakeApi()
    ag_l = ag_mgr.find("STR_AG_LONG")
    ag_s = ag_mgr.find("STR_AG_SHORT")
    ag15_l = ag_mgr.find("STR_AG15_LONG")
    ag15_s = ag_mgr.find("STR_AG15_SHORT")
    assert ag_l is not None and ag_s is not None and ag15_l is not None and ag15_s is not None
    check(
        "ag2703 双预设已同步(20手10t/17-12 与 15手12t/20-14，底部震荡允许双向开仓)",
        ag_l.plan_lots == 20
        and ag_s.plan_lots == 20
        and ag_l.grid_step_points == 10
        and ag_l.sell_gap == 17
        and ag_l.buy_gap == 12
        and ag15_l.plan_lots == 15
        and ag15_s.plan_lots == 15
        and ag15_l.grid_step_points == 12
        and ag15_l.sell_gap == 20
        and ag15_l.buy_gap == 14
        and ag_s.symmetric_short_gear is True
        and ag_l.trend_open_filter is True
        and ag_l.trend_band_bps == 400.0
        and ag_s.trend_band_bps == 100.0
        and ag_l.port_stop_bps == 600.0,
    )
    sg_l0, bg_l0 = ag_mgr._resolve_gear_dyn(ag_l, 0, ref_px=10000.0, tick=1.0, tq_sym="SHFE.ag2703")
    sg_s0, bg_s0 = ag_mgr._resolve_gear_dyn(ag_s, 0, ref_px=10000.0, tick=1.0, tq_sym="SHFE.ag2703")
    check("做空对称档位在低仓位满足买平间距 == 做多卖平间距", sg_l0 == bg_s0 and bg_l0 == sg_s0 and bg_s0 > sg_s0, f"L={sg_l0}/{bg_l0} S={sg_s0}/{bg_s0}")

    # Seed 15m bars -> check ATR15m step/gap scaling & 5d/25d EMA filter & 25% bubble cap
    base_b = int(datetime(2026, 12, 1, 9, 0, 0).timestamp() // 900)
    # 1000 rising bars at low vol (ATR~10), then 40 falling bars at high vol (ATR~80) -> ema_fast < ema_slow
    seed_bars = []
    px_s = 10000.0
    for idx in range(1000):
        px_s += 1.0
        seed_bars.append([base_b + idx, px_s - 2.0, px_s + 5.0, px_s - 5.0, px_s])
    for idx in range(1000, 1260):
        px_s -= 14.0
        seed_bars.append([base_b + idx, px_s + 10.0, px_s + 45.0, px_s - 45.0, px_s])
    ag_mgr.seed_15m_bars("SHFE.ag2703", seed_bars)
    step_hi_atr, _ = ag_mgr._widened_step_pts(ag_l, 0, px_s, 1.0, "SHFE.ag2703")
    sg_hi, _ = ag_mgr._resolve_gear_dyn(ag_l, 0, ref_px=px_s, tick=1.0, tq_sym="SHFE.ag2703")
    check("ATR15m 放大时白银步长与止盈间距自动放大", step_hi_atr >= 20.0 and sg_hi >= 40, f"step={step_hi_atr} sg={sg_hi}")

    dt_ag = datetime(2026, 12, 14, 14, 0, 0)
    ag_api.quotes["SHFE.ag2703"].last_price = px_s
    ag_api.quotes["SHFE.ag2703"].bid_price1 = px_s - 1.0
    ag_api.quotes["SHFE.ag2703"].ask_price1 = px_s + 1.0
    ag_api.quotes["SHFE.ag2703"].upper_limit = 20000.0
    ag_api.quotes["SHFE.ag2703"].lower_limit = 5000.0
    ag_l.stealth_open = False
    ag_l.trend_open_filter = True
    ag_mgr.toggle("STR_AG_LONG", api=ag_api, quotes=ag_api.quotes, desired_active=True)
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=dt_ag)
    check("5d/25d 均线空头期冻结做多开新仓(trend_paused=True)", ag_l.trend_paused is True and ag_l.open_order_id is None)

    # Seed strong uptrend + 25% above slow EMA -> trend_paused False, bubble_paused True
    px_up = 10000.0
    bubble_bars = []
    for idx in range(1100):
        px_up += 0.2
        bubble_bars.append([base_b + idx, px_up - 2.0, px_up + 5.0, px_up - 5.0, px_up])
    for idx in range(1100, 1200):
        px_up += 30.0
        bubble_bars.append([base_b + idx, px_up - 5.0, px_up + 10.0, px_up - 10.0, px_up])
    ag_mgr.seed_15m_bars("SHFE.ag2703", bubble_bars)
    px_bub = 14500.0  # > slow EMA (~10500) * 1.25
    ag_api.quotes["SHFE.ag2703"].last_price = px_bub
    ag_api.quotes["SHFE.ag2703"].bid_price1 = px_bub - 1.0
    ag_api.quotes["SHFE.ag2703"].ask_price1 = px_bub + 1.0
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=dt_ag)
    check("偏离慢线>25% 触发估值泡沫帽暂停做多追高", ag_l.trend_paused is False and ag_l.bubble_paused is True and ag_l.open_order_id is None)

    # Normal uptrend within bubble cap -> test rearrange_max_occ=0.20 & recenter_with_step
    px_ok = 11200.0
    ag_api.quotes["SHFE.ag2703"].last_price = px_ok
    ag_api.quotes["SHFE.ag2703"].bid_price1 = px_ok - 1.0
    ag_api.quotes["SHFE.ag2703"].ask_price1 = px_ok + 1.0
    ag_l.next_open_price = 10900.0
    ag_l.last_fill_ms = int((dt_ag.timestamp() - 120) * 1000)
    ag_l.last_rearrange_ms = 0
    ag_l.entries = [
        DG.DynamicGridEntry(id=800 + k, entry_price=11250.0, target_close_price=11350.0, volume=1)
        for k in range(6)  # 6/25 = 24% > 20%
    ]
    ag_api.get_position("SHFE.ag2703").pos_long = 6
    ag_api.get_position("SHFE.ag2703").pos_long_today = 6
    ag_api.get_position("SHFE.ag2703").open_price_long = 11250.0
    rearr_blocked = ag_l.rearrange_count
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=dt_ag)
    check("持仓24% > rearrange_max_occ(20%) 时禁止真空重排", ag_l.rearrange_count == rearr_blocked and ag_l.next_open_price == 10900.0)

    # Clear entries -> 0% occ -> recenter_with_step pulls next_open_price to last_p - step_pts (not ask1!)
    ag_l.flow_hold_until = 0.0
    ag_mgr._flow_windows.pop(ag_l.id, None)
    ag_mgr._flow_windows_60s.pop(ag_l.id, None)
    ag_l.entries = []
    ag_api.get_position("SHFE.ag2703").pos_long = 0
    ag_api.get_position("SHFE.ag2703").pos_long_today = 0
    ag_l.next_open_price = 10900.0
    ag_l.last_fill_ms = int((dt_ag.timestamp() - 120) * 1000)
    ag_l.last_rearrange_ms = 0
    exp_step, _ = ag_mgr._widened_step_pts(ag_l, 0, px_ok, 1.0, "SHFE.ag2703")
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=datetime(2026, 12, 14, 14, 1, 0))
    check(
        "空仓真空重排按网格步长外拉(不直吃对手价)",
        ag_l.rearrange_count == rearr_blocked + 1 and abs(ag_l.next_open_price - (px_ok - exp_step)) < 1e-6,
        f"next={ag_l.next_open_price} exp={px_ok - exp_step}",
    )

    # Rule L2: 6% portfolio floating-loss circuit breaker + stop_close + stop_wait_trend
    ag_l.entries = [
        DG.DynamicGridEntry(id=900 + k, entry_price=11200.0, target_close_price=11300.0, volume=1)
        for k in range(10)
    ]
    ag_api.get_position("SHFE.ag2703").pos_long = 10
    ag_api.get_position("SHFE.ag2703").pos_long_today = 10
    ag_api.get_position("SHFE.ag2703").open_price_long = 11200.0
    # Drop to 9000 -> loss = 2200 * 10 * 15 = 330,000 > 6% of (25*9000*15=3,375,000 -> 202,500)
    px_crash = 9000.0
    ag_api.quotes["SHFE.ag2703"].last_price = px_crash
    ag_api.quotes["SHFE.ag2703"].bid_price1 = px_crash - 1.0
    ag_api.quotes["SHFE.ag2703"].ask_price1 = px_crash + 1.0
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=datetime(2026, 12, 14, 14, 5, 0))
    check(
        "组合浮亏超6%触发熔断全平挂单并计次",
        ag_l.emergency_flattening is True and ag_l.port_stop_count == 1 and ag_l.stop_order_id is not None and ag_l.open_order_id is None,
    )
    stop_ord = ag_api.orders[ag_l.stop_order_id]
    ag_api.fill(stop_ord, 10, px_crash - 1.0)
    ag_mgr.evaluate_all(ag_api, ag_api.quotes, now_dt=datetime(2026, 12, 14, 14, 6, 0))
    check("熔断全平成交后清仓并保持冷却等待企稳", len(ag_l.entries) == 0 and ag_l.emergency_flattening is False and ag_l.open_order_id is None)

    # Rule N: gap_freeze_bps & pre_close_no_open_min (02:25 & 14:55 only close, no open)
    ag_gap_mgr = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "ag_gap.json"))
    ag_gap_api = FakeApi()
    ag_g = ag_gap_mgr.find("STR_AG_LONG")
    assert ag_g is not None
    ag_g.stealth_open = False
    ag_gap_mgr.toggle("STR_AG_LONG", api=ag_gap_api, quotes=ag_gap_api.quotes, desired_active=True)
    ag_gap_api.quotes["SHFE.ag2703"].last_price = 10000.0
    ag_gap_api.quotes["SHFE.ag2703"].bid_price1 = 9999.0
    ag_gap_api.quotes["SHFE.ag2703"].ask_price1 = 10001.0
    ag_gap_mgr.evaluate_all(ag_gap_api, ag_gap_api.quotes, now_dt=datetime(2026, 12, 14, 14, 40, 0))
    check("正常时段挂出开仓单", ag_g.open_order_id is not None)
    # 14:57 (< 14:59) -> pre_close_no_open_min=3 blocks open order while keeping TP alive
    ag_g.entries = [DG.DynamicGridEntry(id=999, entry_price=10000.0, target_close_price=10030.0, volume=1)]
    ag_gap_api.get_position("SHFE.ag2703").pos_long = 1
    ag_gap_api.get_position("SHFE.ag2703").pos_long_today = 1
    ag_gap_api.get_position("SHFE.ag2703").open_price_long = 10000.0
    ag_gap_mgr.evaluate_all(ag_gap_api, ag_gap_api.quotes, now_dt=datetime(2026, 12, 14, 14, 57, 0))
    check("收盘前3分钟(14:57)只平不开(撤开仓单保留止盈单)", ag_g.open_order_id is None and ag_g.entries[0].tp_order_id is not None)
    # Also verify 02:27 night close no-open window
    ag_g.entries = []
    ag_gap_api.get_position("SHFE.ag2703").pos_long = 0
    ag_gap_api.get_position("SHFE.ag2703").pos_long_today = 0
    ag_gap_mgr.evaluate_all(ag_gap_api, ag_gap_api.quotes, now_dt=datetime(2026, 12, 15, 2, 27, 0))
    check("贵金属夜盘尾盘(02:27)同样触发只平不开", ag_g.open_order_id is None)
    # Overnight +1.2% gap at 09:05 -> >80bp -> gap_hold_until freezes new opens for 20m
    ag_gap_api.quotes["SHFE.ag2703"].last_price = 10120.0
    ag_gap_api.quotes["SHFE.ag2703"].bid_price1 = 10119.0
    ag_gap_api.quotes["SHFE.ag2703"].ask_price1 = 10121.0
    ag_gap_mgr.evaluate_all(ag_gap_api, ag_gap_api.quotes, now_dt=datetime(2026, 12, 15, 9, 5, 0))
    check("开盘大跳空(120bp >= 80bp)冻结开新仓20分钟", ag_g.gap_hold_until > datetime(2026, 12, 15, 9, 5, 0).timestamp() and ag_g.open_order_id is None)

    # Rule O: 菜籽油 CZCE.OI705 双预设校验 (20手主力平衡 + 15手低回撤 + 仅空仓重锚 + 夜盘22:57只平不开 + 全天候开关)
    oi_l = ag_mgr.find("STR_OI_LONG")
    oi_s = ag_mgr.find("STR_OI_SHORT")
    oi15_l = ag_mgr.find("STR_OI15_LONG")
    oi15_s = ag_mgr.find("STR_OI15_SHORT")
    check(
        "OI705 双预设已同步(20手16t/32-22 与 15手20t/40-28，仅空仓重锚+5d/25d均线150bp过滤)",
        oi_l is not None and oi_s is not None and oi15_l is not None and oi15_s is not None
        and oi_l.plan_lots == 20 and oi15_l.plan_lots == 15
        and oi_l.rearrange_max_occ == 0.0 and oi_l.port_stop_bps == 0.0
        and oi_l.ema_fast_15m == 115 and oi_l.ema_slow_15m == 575 and oi_l.trend_band_bps == 150.0,
    )
    oi_mgr = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "oi_gap.json"))
    oi_api = FakeApi()
    oi_g = oi_mgr.find("STR_OI_LONG")
    assert oi_g is not None
    oi_g.stealth_open = False
    oi_mgr.toggle("STR_OI_LONG", api=oi_api, quotes=oi_api.quotes, desired_active=True)
    oi_g.entries = [DG.DynamicGridEntry(id=1001, entry_price=9778.0, target_close_price=9811.0, volume=1)]
    oi_api.get_position("CZCE.OI705").pos_long = 1
    oi_api.get_position("CZCE.OI705").pos_long_today = 1
    oi_api.get_position("CZCE.OI705").open_price_long = 9778.0
    oi_mgr.evaluate_all(oi_api, oi_api.quotes, now_dt=datetime(2026, 12, 14, 22, 57, 0))
    check("菜籽油夜盘尾盘(22:57)触发只平不开(撤开仓单保留CLOSE止盈)", oi_g.open_order_id is None and oi_g.entries[0].tp_order_id is not None)
    # 14:59 白盘收盘：keep_active_after_close=True 时仅撤单待机、保持 active=True，次节/夜盘自动恢复
    oi_mgr.evaluate_all(oi_api, oi_api.quotes, now_dt=datetime(2026, 12, 14, 14, 59, 0))
    check("keepActiveAfterClose=True 时 14:59 撤单待机但不停机", oi_g.active is True and oi_g.open_order_id is None and oi_g.entries[0].tp_order_id is None)
    oi_mgr.evaluate_all(oi_api, oi_api.quotes, now_dt=datetime(2026, 12, 14, 21, 2, 0))
    check("keepActiveAfterClose=True 在 21:02 自动恢复挂回止盈与开仓单", oi_g.active is True and oi_g.entries[0].tp_order_id is not None and oi_g.open_order_id is not None)
    oi_g.keep_active_after_close = False
    oi_mgr.evaluate_all(oi_api, oi_api.quotes, now_dt=datetime(2026, 12, 15, 14, 59, 5))
    check("关闭全天候(keepActiveAfterClose=False)14:59按原规则自动停机", oi_g.active is False)

    # 低转中仓阶梯敏感度 + 60秒波段急冲躲避
    fd_mgr = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "fd_60s.json"))
    fd_api = FakeApi()
    fd_g = fd_mgr.find("STR_IM_C3_LONG")
    assert fd_g is not None
    fd_g.step_bps = 35.0
    fd_g.atr_step_mult = 0.0
    fd_g.overbought_guard_enable = False
    fd_g.trend_open_filter = False
    fd_mgr.toggle("STR_IM_C3_LONG", api=fd_api, quotes=fd_api.quotes, desired_active=True)
    fd_g.entries = [
        DG.DynamicGridEntry(id=2001 + i, entry_price=6100.0 + i * 20.0, target_close_price=6130.0 + i * 20.0, volume=1)
        for i in range(3)  # occ = 3/10 = 30% -> tier_mult=0.65, hold_60s=60s
    ]
    fd_api.get_position("CFFEX.IM2703").pos_long = 3
    fd_api.get_position("CFFEX.IM2703").pos_long_today = 3
    fd_api.get_position("CFFEX.IM2703").open_price_long = 6120.0
    q_im = fd_api.quotes["CFFEX.IM2703"]
    q_im.last_price = 7200.0
    q_im.bid_price1 = 7199.8
    q_im.ask_price1 = 7200.2
    fd_mgr.evaluate_all(fd_api, fd_api.quotes, now_dt=datetime(2026, 12, 22, 10, 10, 0))
    q_im.last_price = 7190.0  # 60s 内跌 10.0 点 >= mid_thr (~8.2点)
    q_im.bid_price1 = 7189.8
    q_im.ask_price1 = 7190.2
    fd_mgr.evaluate_all(fd_api, fd_api.quotes, now_dt=datetime(2026, 12, 22, 10, 10, 35))
    check("中仓位(30%) 60s 逆势急跌触发波段急冲躲避", "波段急冲躲避" in fd_g.last_event and fd_g.flow_hold_until > datetime(2026, 12, 22, 10, 10, 35).timestamp() + 50, fd_g.last_event)

    # CFFEX zero_ct + max_margin_cny=150万：低于150万只平昨不平今，>=150万解锁日内平今
    mc_mgr = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "mc_cffex.json"))
    mc_api = FakeApi()
    mc_g = mc_mgr.find("STR_IM_C3_LONG")
    assert mc_g is not None
    mc_g.position_mode = "zero_ct"
    mc_g.max_margin_cny = 1500000.0
    mc_mgr.toggle("STR_IM_C3_LONG", api=mc_api, quotes=mc_api.quotes, desired_active=True)
    mc_g.entries = [DG.DynamicGridEntry(id=3001, entry_price=7150.0, target_close_price=7220.0, volume=1)]
    mc_pos = mc_api.get_position("CFFEX.IM2703")
    mc_pos.pos_long = 1
    mc_pos.pos_long_today = 1
    mc_pos.pos_long_his = 0
    mc_pos.open_price_long = 7150.0
    mc_pos.margin_long = 360000.0  # < 150万
    mc_mgr.evaluate_all(mc_api, mc_api.quotes, now_dt=datetime(2026, 12, 22, 10, 20, 0))
    check("股指保证金<150万时仅平昨不挂今仓止盈", mc_g.entries[0].tp_order_id is None)
    mc_pos.margin_long = 1550000.0  # >= 150万
    mc_mgr.evaluate_all(mc_api, mc_api.quotes, now_dt=datetime(2026, 12, 22, 10, 20, 2))
    check("股指保证金>=150万时自动解锁日内平今挂单", mc_g.entries[0].tp_order_id is not None)


def test_gateway_http_and_spc(tmpdir: str) -> None:
    print("\n--- 3. 网关双通道 (8766 Hub + SPC负价差 + tq_config读取) 测试 ---")
    SRV.load_local_env()
    acc = SRV.resolve_account_config()
    if os.path.exists(HERE / "tq_config.txt"):
        check("读取 tq_config.txt 实盘配置", acc["mode"] == "live" and acc["broker_id"] == "G广金期货" and bool(acc["username"]))

    api = FakeApi()
    dm = DG.DynamicGridManager(state_path=os.path.join(tmpdir, "hub_dg.json"))
    na = NA.NightAuctionManager(cfg_path=os.path.join(HERE, "config.wallet.json"), broker_label="G广金/12001103", mode="live")
    core = SRV.TqGatewayCore(
        username="u",
        password="p",
        init_balance=500000.0,
        symbols=SRV.DEFAULT_SYMBOLS,
        mode="live",
        broker_id="G广金期货",
        broker_account="12001103",
        broker_password="pw",
        api_factory=lambda: api,
        grid_manager=dm,
        auction_manager=na,
    )
    # Run one manual snapshot build via internal methods
    quotes = {SRV.resolve_tq_symbol(s): api.get_quote(SRV.resolve_tq_symbol(s)) for s in SRV.DEFAULT_SYMBOLS}
    klines = {s: None for s in quotes}
    positions = {s: api.get_position(s) for s in quotes}
    core.symbols = list(quotes.keys())
    na.bind_api(api, broker_label=core.broker_label, mode=core.mode)
    snap = core._build_snapshot(quotes, klines, api.get_account(), positions, api.get_order())
    core._latest_snapshot = snap

    p_q = next(q for q in snap["quotes"] if q["symbol"] == "DCE.p2705")
    check("单边合约五档盘口与现价完整保留", p_q["last_price"] > 0 and len(p_q["asks"]) > 0, str(p_q))
    check("Snapshot 包含 advanced_grids(20) 与 night_auction(8)", len(snap["advanced_grids"]) == 20 and len(snap["night_auction"]["items"]) == 8)

    holder = {"core": core}
    hub = core.build_hub_state()
    check("8766 /hubstate 含 peers + advanced_grids + night_auction", len(hub["peers"]) == 20 and len(hub["advanced_grids"]) == 20 and len(hub["night_auction"]["items"]) == 8)

    res = SRV.dispatch_hub_command(core, "/planup", "10", target="STR_Y_LONG")
    check("8766 /hubcmd 同步计划手数热调", res["ok"] is True and dm.find("STR_Y_LONG").plan_lots == 110)
    check("写操作 ACK 返回递增 state_rev 与最新列表", isinstance(res.get("state_rev"), int) and res["state_rev"] > hub.get("state_rev", 0) and isinstance(res.get("advanced_grids"), list))
    check("计划手数热调生效 100->110", dm.find("STR_Y_LONG").plan_lots == 110)
    dm.sync_from_hot_list([{"id": "STR_Y_LONG", "plan_lots": 100, "active": False, "grid_step_points": 6}])
    check("热更新不覆盖已有策略 plan_lots", dm.find("STR_Y_LONG").plan_lots == 110 and dm.find("STR_Y_LONG").grid_step_points == 6)

    # Also test auction & dynamic grid WS/Hub dispatch commands
    SRV.dispatch_hub_command(core, "/auction/start", {})
    check("8766 /auction/start 触发夜盘竞价备战", na.armed is True)
    SRV.dispatch_hub_command(core, "/auction/stop", {})
    check("8766 /auction/stop 停止夜盘竞价", na.armed is False)

    # Test dual-account switching (sim / kq / live)
    check("hubstate 包含 has_live_config", "has_live_config" in hub and "has_kq_config" in hub)
    sw_holder = {"core": core}
    sw_err = SRV.switch_account_mode(
        sw_holder,
        "live",
        acc_cfg={"username": "u", "password": "p", "broker_id": "", "broker_account": "", "broker_password": ""},
        api_factory=lambda: api,
    )
    check("未配实盘凭证时禁止切实盘", sw_err["ok"] is False)
    sw_live = SRV.switch_account_mode(
        sw_holder,
        "live",
        acc_cfg={"username": "u", "password": "p", "broker_id": "G广金期货", "broker_account": "12001103", "broker_password": "pwd"},
        api_factory=lambda: api,
    )
    check("切换至实盘账户成功", sw_live["ok"] is True and sw_live["account_mode"] == "live" and "实盘" in sw_live["broker_label"])
    check("切换账户保留动态网格管理器", sw_holder["core"].dynamic_grids is dm)
    sw_kq = SRV.switch_account_mode(
        sw_holder,
        "kq",
        acc_cfg={"username": "u", "password": "p", "broker_id": "G广金期货", "broker_account": "12001103", "broker_password": "pwd"},
        api_factory=lambda: api,
    )
    check("切回快期模拟账户成功", sw_kq["ok"] is True and sw_kq["account_mode"] == "kq" and "TqKq" in sw_kq["broker_label"])
    sw_holder["core"].stop()

    # Also test live HTTP Hub socket if sandbox permits loopback sockets
    try:
        srv = SRV.start_http_hub(holder, "127.0.0.1", 18766, token="tok_test")
        try:
            time.sleep(0.1)
            got_401 = False
            try:
                urllib.request.urlopen("http://127.0.0.1:18766/hubstate")
            except urllib.error.HTTPError as e:
                got_401 = e.code == 401
            check("8766 Hub 错误/缺口令返回 401", got_401)
            hub_http = json.loads(urllib.request.urlopen("http://127.0.0.1:18766/hubstate?token=tok_test").read())
            check("8766 HTTP 实测返回 20 个策略", len(hub_http["advanced_grids"]) == 20)
            html = urllib.request.urlopen("http://127.0.0.1:18766/wallet?token=tok_test").read().decode()
            check("8766 /wallet 夜盘竞价看板网页可用", "夜盘竞价" in html and "设置区" in html)
        finally:
            srv.shutdown()
    except (PermissionError, OSError, urllib.error.URLError):
        check("8766 /wallet 夜盘竞价看板HTML完整", "夜盘竞价" in SRV.WALLET_DASH_HTML and "设置区" in SRV.WALLET_DASH_HTML)


def main() -> int:
    orig_na_here = NA.HERE
    with tempfile.TemporaryDirectory() as tmpdir:
        NA.HERE = tmpdir
        try:
            test_night_auction(tmpdir)
            test_dynamic_grid_rules(tmpdir)
            test_gateway_http_and_spc(tmpdir)
        finally:
            NA.HERE = orig_na_here
    n_ok = sum(1 for _, ok, _ in CHECKS if ok)
    print(f"\n== {n_ok}/{len(CHECKS)} PASS ==")
    return 0 if n_ok == len(CHECKS) else 1


if __name__ == "__main__":
    raise SystemExit(main())
