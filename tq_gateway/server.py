"""
Official TqSdk (天勤量化) real-time quote, paper-trading (TqSim), and
grid-strategy WebSocket gateway for QuantMobile (Flutter & Local Preview).

Supports both:
  1. Local `.env` credentials (`TQ_USERNAME` / `TQ_PASSWORD`), or
  2. Runtime local login via WebSocket `{"action": "login", "username": ..., "password": ...}`
     so credentials stay strictly on the user's machine.
"""

from __future__ import annotations

import asyncio
import json
import math
import os
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Dict, List, Optional, Set

import websockets

try:
    from tqsdk import TqApi, TqAuth, TqSim
except ImportError as exc:
    raise SystemExit(
        "未检测到 tqsdk，请先安装：pip install tqsdk websockets"
    ) from exc


DEFAULT_SYMBOLS = [
    "DCE.p2705",
    "SHFE.rb2705",
    "DCE.SPC y2705&p2705",
    "SHFE.ag2703",
]


def load_local_env() -> None:
    env_path = Path(__file__).parent / ".env"
    if not env_path.exists():
        return
    for raw in env_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


def safe_float(val: Any, default: float = 0.0) -> float:
    try:
        f = float(val)
        return default if (math.isnan(f) or math.isinf(f)) else f
    except (TypeError, ValueError):
        return default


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


@dataclass
class GridLevel:
    index: int
    price: float
    direction: str
    has_position: bool = False
    entry_price: float = 0.0

    def to_dict(self) -> Dict[str, Any]:
        return {
            "index": self.index,
            "price": self.price,
            "has_position": self.has_position,
            "direction": self.direction,
            "entry_price": self.entry_price,
        }


@dataclass
class GridStrategyState:
    id: str
    symbol: str
    name: str
    lower_price: float
    upper_price: float
    base_price: float
    grid_count: int
    lot_per_grid: int
    mode: str
    spacing: str
    active: bool = True
    stop_loss_price: Optional[float] = None
    take_profit_price: Optional[float] = None
    levels: List[GridLevel] = field(default_factory=list)
    completed_trades: int = 0
    realized_profit: float = 0.0
    last_trigger_note: str = ""

    def to_dict(self) -> Dict[str, Any]:
        return {
            "id": self.id,
            "symbol": self.symbol,
            "name": self.name,
            "lower_price": self.lower_price,
            "upper_price": self.upper_price,
            "base_price": self.base_price,
            "grid_count": self.grid_count,
            "lot_per_grid": self.lot_per_grid,
            "mode": self.mode,
            "spacing": self.spacing,
            "active": self.active,
            "stop_loss_price": self.stop_loss_price,
            "take_profit_price": self.take_profit_price,
            "levels": [lv.to_dict() for lv in self.levels],
            "completed_trades": self.completed_trades,
            "realized_profit": self.realized_profit,
            "last_trigger_note": self.last_trigger_note,
        }


class TqGatewayCore:
    """Runs TqApi in a dedicated worker thread and serves snapshots + commands."""

    def __init__(
        self,
        username: str,
        password: str,
        init_balance: float,
        symbols: List[str],
    ) -> None:
        self.username = username
        self.password = password
        self.init_balance = init_balance
        self.symbols = symbols

        self._lock = threading.Lock()
        self._cmd_queue: List[Dict[str, Any]] = []
        self._latest_snapshot: Optional[Dict[str, Any]] = None
        self._grids: List[GridStrategyState] = []
        self._grid_seq = 1
        self._running = True
        self._error: Optional[str] = None
        self._status: str = "正在连接天勤服务器..."
        self._thread = threading.Thread(target=self._run_tq_loop, daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._running = False

    def enqueue_command(self, cmd: Dict[str, Any]) -> None:
        with self._lock:
            self._cmd_queue.append(cmd)

    def get_snapshot(self) -> Optional[Dict[str, Any]]:
        with self._lock:
            return self._latest_snapshot

    def get_error(self) -> Optional[str]:
        with self._lock:
            return self._error

    def get_status(self) -> str:
        with self._lock:
            return self._status

    def _run_tq_loop(self) -> None:
        api: Optional[TqApi] = None
        try:
            sim = TqSim(init_balance=self.init_balance)
            api = TqApi(sim, auth=TqAuth(self.username, self.password))

            valid_symbols: List[str] = []
            quotes: Dict[str, Any] = {}
            klines: Dict[str, Any] = {}
            positions: Dict[str, Any] = {}

            for raw_sym in self.symbols:
                sym = "DCE.SPC y2705&p2705" if raw_sym == "SPC y2705&p2705" else raw_sym
                try:
                    quotes[sym] = api.get_quote(sym)
                    klines[sym] = api.get_kline_serial(sym, duration_seconds=60, data_length=60)
                    positions[sym] = api.get_position(sym)
                    valid_symbols.append(sym)
                except Exception:
                    continue

            if not valid_symbols:
                raise RuntimeError("未能订阅到任何有效合约，请检查合约代码")

            self.symbols = valid_symbols
            account = api.get_account()
            orders_map = api.get_order()

            with self._lock:
                self._status = "已连接天勤实时行情"

            while self._running:
                api.wait_update(deadline=time.time() + 0.5)

                with self._lock:
                    pending = list(self._cmd_queue)
                    self._cmd_queue.clear()

                for cmd in pending:
                    self._handle_command(api, quotes, positions, cmd)

                for sym, q in quotes.items():
                    last_p = safe_float(q.last_price)
                    if last_p > 0:
                        self._evaluate_grids(api, sym, q, last_p)

                snap = self._build_snapshot(quotes, klines, account, positions, orders_map)
                with self._lock:
                    self._latest_snapshot = snap
                    self._error = None
        except Exception as exc:
            with self._lock:
                self._error = f"天勤连接失败: {exc}"
                self._status = "连接失败"
        finally:
            if api is not None:
                try:
                    api.close()
                except Exception:
                    pass

    def _resolve_trade_symbol(self, quote: Any, fallback_sym: str) -> str:
        underlying = getattr(quote, "underlying_symbol", "")
        return underlying if underlying else fallback_sym

    def _handle_command(
        self,
        api: TqApi,
        quotes: Dict[str, Any],
        positions: Dict[str, Any],
        cmd: Dict[str, Any],
    ) -> None:
        action = cmd.get("action")
        if action == "place_order":
            sym = cmd["symbol"]
            q = quotes.get(sym)
            if not q:
                return
            trade_sym = self._resolve_trade_symbol(q, sym)
            side = "BUY" if cmd["side"] == "Buy" else "SELL"
            offset = "OPEN" if cmd["offset"] == "Open" else "CLOSE"
            volume = max(1, int(cmd.get("volume", 1)))
            price_mode = cmd.get("price_mode", "Counterparty")

            ask1 = safe_float(q.ask_price1, safe_float(q.last_price))
            bid1 = safe_float(q.bid_price1, safe_float(q.last_price))

            if price_mode == "Limit" and cmd.get("limit_price") is not None:
                limit_price = float(cmd["limit_price"])
            elif price_mode == "Queue":
                limit_price = bid1 if side == "BUY" else ask1
            else:
                limit_price = ask1 if side == "BUY" else bid1

            if limit_price > 0:
                api.insert_order(
                    symbol=trade_sym,
                    direction=side,
                    offset=offset,
                    volume=volume,
                    limit_price=limit_price,
                )

        elif action == "cancel_order":
            order_id = cmd.get("order_id")
            if order_id:
                api.cancel_order(order_id)

        elif action == "close_all":
            target_sym = cmd.get("symbol") or None
            for sym, pos in positions.items():
                if target_sym and sym != target_sym:
                    continue
                q = quotes.get(sym)
                if not q:
                    continue
                trade_sym = self._resolve_trade_symbol(q, sym)
                if safe_int(pos.pos_long) > 0:
                    bid1 = safe_float(q.bid_price1, safe_float(q.last_price))
                    api.insert_order(
                        symbol=trade_sym,
                        direction="SELL",
                        offset="CLOSE",
                        volume=safe_int(pos.pos_long),
                        limit_price=bid1,
                    )
                if safe_int(pos.pos_short) > 0:
                    ask1 = safe_float(q.ask_price1, safe_float(q.last_price))
                    api.insert_order(
                        symbol=trade_sym,
                        direction="BUY",
                        offset="CLOSE",
                        volume=safe_int(pos.pos_short),
                        limit_price=ask1,
                    )

        elif action == "reverse_position":
            sym = cmd["symbol"]
            is_long = bool(cmd["is_long"])
            pos = positions.get(sym)
            q = quotes.get(sym)
            if not pos or not q:
                return
            trade_sym = self._resolve_trade_symbol(q, sym)
            vol = safe_int(pos.pos_long) if is_long else safe_int(pos.pos_short)
            if vol <= 0:
                return
            if is_long:
                bid1 = safe_float(q.bid_price1, safe_float(q.last_price))
                api.insert_order(symbol=trade_sym, direction="SELL", offset="CLOSE", volume=vol, limit_price=bid1)
                api.insert_order(symbol=trade_sym, direction="SELL", offset="OPEN", volume=vol, limit_price=bid1)
            else:
                ask1 = safe_float(q.ask_price1, safe_float(q.last_price))
                api.insert_order(symbol=trade_sym, direction="BUY", offset="CLOSE", volume=vol, limit_price=ask1)
                api.insert_order(symbol=trade_sym, direction="BUY", offset="OPEN", volume=vol, limit_price=ask1)

        elif action == "create_grid":
            sym = cmd["symbol"]
            q = quotes.get(sym)
            if not q:
                return
            lower = float(cmd["lower_price"])
            upper = float(cmd["upper_price"])
            count = int(cmd["grid_count"])
            lot = int(cmd["lot_per_grid"])
            if upper <= lower or count < 2 or lot <= 0:
                return
            tick = safe_float(q.price_tick, 1.0)
            base = safe_float(q.last_price, (lower + upper) / 2.0)
            mode = cmd.get("mode", "Neutral")
            spacing = cmd.get("spacing", "Arithmetic")

            levels: List[GridLevel] = []
            for i in range(count + 1):
                ratio = i / count
                raw = (
                    lower + (upper - lower) * ratio
                    if spacing == "Arithmetic"
                    else lower * ((upper / lower) ** ratio)
                )
                p = round_to_tick(raw, tick)
                if mode == "LongOnly":
                    direction = "Long"
                elif mode == "ShortOnly":
                    direction = "Short"
                else:
                    direction = "Long" if p <= base else "Short"
                levels.append(GridLevel(index=i, price=p, direction=direction))

            gid = f"GRID{self._grid_seq:03d}"
            self._grid_seq += 1
            self._grids.append(
                GridStrategyState(
                    id=gid,
                    symbol=sym,
                    name=cmd.get("name") or f"{sym} 网格",
                    lower_price=round_to_tick(lower, tick),
                    upper_price=round_to_tick(upper, tick),
                    base_price=base,
                    grid_count=count,
                    lot_per_grid=lot,
                    mode=mode,
                    spacing=spacing,
                    stop_loss_price=cmd.get("stop_loss_price"),
                    take_profit_price=cmd.get("take_profit_price"),
                    levels=levels,
                    last_trigger_note=f"天勤网关已启动，基准价 {base:.2f}",
                )
            )

        elif action == "toggle_grid":
            gid = cmd.get("grid_id")
            for g in self._grids:
                if g.id == gid:
                    g.active = not g.active
                    g.last_trigger_note = "已恢复运行" if g.active else "已暂停"

        elif action == "delete_grid":
            gid = cmd.get("grid_id")
            self._grids = [g for g in self._grids if g.id != gid]

    def _evaluate_grids(self, api: TqApi, sym: str, q: Any, last_p: float) -> None:
        trade_sym = self._resolve_trade_symbol(q, sym)
        mult = safe_float(q.volume_multiple, 10.0)
        ask1 = safe_float(q.ask_price1, last_p)
        bid1 = safe_float(q.bid_price1, last_p)

        for g in self._grids:
            if not g.active or g.symbol != sym or len(g.levels) < 2:
                continue
            n = len(g.levels)
            for i, lv in enumerate(g.levels):
                if lv.direction == "Long":
                    if not lv.has_position and i + 1 < n and last_p <= lv.price:
                        lv.has_position = True
                        lv.entry_price = ask1
                        g.last_trigger_note = f"格#{i + 1} 触发买开 @ {ask1:.2f}"
                        api.insert_order(
                            symbol=trade_sym, direction="BUY", offset="OPEN",
                            volume=g.lot_per_grid, limit_price=ask1,
                        )
                    elif lv.has_position and i + 1 < n and last_p >= g.levels[i + 1].price:
                        pnl = (bid1 - lv.entry_price) * mult * g.lot_per_grid
                        lv.has_position = False
                        lv.entry_price = 0.0
                        g.completed_trades += 1
                        g.realized_profit += pnl
                        g.last_trigger_note = f"格#{i + 1} 触发卖平 @ {bid1:.2f} ({pnl:+.1f})"
                        api.insert_order(
                            symbol=trade_sym, direction="SELL", offset="CLOSE",
                            volume=g.lot_per_grid, limit_price=bid1,
                        )
                else:
                    if not lv.has_position and i > 0 and last_p >= lv.price:
                        lv.has_position = True
                        lv.entry_price = bid1
                        g.last_trigger_note = f"格#{i + 1} 触发卖开 @ {bid1:.2f}"
                        api.insert_order(
                            symbol=trade_sym, direction="SELL", offset="OPEN",
                            volume=g.lot_per_grid, limit_price=bid1,
                        )
                    elif lv.has_position and i > 0 and last_p <= g.levels[i - 1].price:
                        pnl = (lv.entry_price - ask1) * mult * g.lot_per_grid
                        lv.has_position = False
                        lv.entry_price = 0.0
                        g.completed_trades += 1
                        g.realized_profit += pnl
                        g.last_trigger_note = f"格#{i + 1} 触发买平 @ {ask1:.2f} ({pnl:+.1f})"
                        api.insert_order(
                            symbol=trade_sym, direction="BUY", offset="CLOSE",
                            volume=g.lot_per_grid, limit_price=ask1,
                        )

    def _build_snapshot(
        self,
        quotes: Dict[str, Any],
        klines: Dict[str, Any],
        account: Any,
        positions: Dict[str, Any],
        orders_map: Dict[str, Any],
    ) -> Dict[str, Any]:
        instruments_out = []
        quotes_out = []
        klines_out: Dict[str, List[Dict[str, Any]]] = {}

        for sym in self.symbols:
            q = quotes[sym]
            pre_close = safe_float(q.pre_settlement, safe_float(q.pre_close, 0.0))
            raw_last = safe_float(q.last_price, float("nan"))
            # 休市/未成交合约回退到昨收/昨结，避免显示 0.0（注意 SPC 价差允许负数！）
            if math.isnan(raw_last) or (not sym.startswith("DCE.SPC") and "SPC" not in sym and raw_last <= 0):
                last_p = safe_float(q.close, pre_close)
            else:
                last_p = raw_last
            tick = safe_float(q.price_tick, 1.0)
            mult = safe_float(q.volume_multiple, 10.0)
            chg = (last_p - pre_close) if pre_close != 0 else 0.0
            chg_pct = (chg / abs(pre_close) * 100.0) if pre_close != 0 else 0.0
            # 对前端统一合约名（把 DCE.SPC y2705&p2705 兼容显示为 SPC y2705&p2705）
            ui_sym = "SPC y2705&p2705" if sym == "DCE.SPC y2705&p2705" else sym

            instruments_out.append(
                {
                    "symbol": ui_sym,
                    "name": getattr(q, "instrument_name", "") or ui_sym,
                    "exchange": sym.split(".")[0] if "." in sym else "TQ",
                    "tick_size": tick,
                    "multiplier": mult,
                    "margin_rate": 0.12,
                    "commission_per_lot": 5.0,
                }
            )

            asks = []
            bids = []
            for lv in range(1, 6):
                ap = safe_float(getattr(q, f"ask_price{lv}", 0.0))
                av = safe_int(getattr(q, f"ask_volume{lv}", 0))
                bp = safe_float(getattr(q, f"bid_price{lv}", 0.0))
                bv = safe_int(getattr(q, f"bid_volume{lv}", 0))
                if ap > 0:
                    asks.append({"price": ap, "volume": av})
                if bp > 0:
                    bids.append({"price": bp, "volume": bv})
            if not asks and last_p > 0:
                asks.append({"price": last_p, "volume": 1})
            if not bids and last_p > 0:
                bids.append({"price": last_p, "volume": 1})

            quotes_out.append(
                {
                    "symbol": ui_sym,
                    "last_price": last_p,
                    "pre_close": pre_close,
                    "open": safe_float(q.open, last_p),
                    "high": safe_float(q.highest, last_p),
                    "low": safe_float(q.lowest, last_p),
                    "volume": safe_int(q.volume),
                    "change": chg,
                    "change_pct": chg_pct,
                    "asks": asks,
                    "bids": bids,
                    "timestamp_ms": int(time.time() * 1000),
                }
            )

            df = klines[sym]
            bars = []
            for _, row in df.tail(60).iterrows():
                c = safe_float(row.get("close"), float("nan"))
                if math.isnan(c) or ("SPC" not in sym and c <= 0):
                    continue
                bars.append(
                    {
                        "timestamp_ms": safe_int(row.get("datetime")) // 1_000_000,
                        "open": safe_float(row.get("open"), c),
                        "high": safe_float(row.get("high"), c),
                        "low": safe_float(row.get("low"), c),
                        "close": c,
                        "volume": safe_int(row.get("volume")),
                    }
                )
            klines_out[ui_sym] = bars

        positions_out = []
        for sym, pos in positions.items():
            q = quotes[sym]
            last_p = safe_float(q.last_price)
            if safe_int(pos.pos_long) > 0:
                positions_out.append(
                    {
                        "symbol": sym,
                        "direction": "Long",
                        "volume": safe_int(pos.pos_long),
                        "avg_price": safe_float(pos.open_price_long),
                        "last_price": last_p,
                        "unrealized_pnl": safe_float(pos.float_profit_long),
                        "margin_used": safe_float(pos.margin_long),
                    }
                )
            if safe_int(pos.pos_short) > 0:
                positions_out.append(
                    {
                        "symbol": sym,
                        "direction": "Short",
                        "volume": safe_int(pos.pos_short),
                        "avg_price": safe_float(pos.open_price_short),
                        "last_price": last_p,
                        "unrealized_pnl": safe_float(pos.float_profit_short),
                        "margin_used": safe_float(pos.margin_short),
                    }
                )

        orders_out = []
        for oid, ord_obj in list(orders_map.items())[-50:][::-1]:
            status_raw = getattr(ord_obj, "status", "FINISHED")
            vol_orig = safe_int(getattr(ord_obj, "volume_orign", 0))
            vol_left = safe_int(getattr(ord_obj, "volume_left", 0))
            filled = max(0, vol_orig - vol_left)
            if status_raw == "ALIVE":
                status = "Working"
            elif filled > 0:
                status = "Filled"
            else:
                status = "Cancelled"
            orders_out.append(
                {
                    "id": str(oid),
                    "symbol": f"{getattr(ord_obj, 'exchange_id', '')}.{getattr(ord_obj, 'instrument_id', '')}",
                    "side": "Buy" if getattr(ord_obj, "direction", "BUY") == "BUY" else "Sell",
                    "offset": "Open" if getattr(ord_obj, "offset", "OPEN") == "OPEN" else "Close",
                    "price_mode": "Limit",
                    "price": safe_float(getattr(ord_obj, "limit_price", 0.0)),
                    "volume": vol_orig,
                    "filled_volume": filled,
                    "filled_price": safe_float(getattr(ord_obj, "trade_price", 0.0)),
                    "status": status,
                    "source": "tqsim",
                    "message": getattr(ord_obj, "last_msg", "") or status,
                }
            )

        return {
            "instruments": instruments_out,
            "quotes": quotes_out,
            "klines": klines_out,
            "account": {
                "initial_balance": self.init_balance,
                "balance": safe_float(account.static_balance, self.init_balance),
                "equity": safe_float(account.balance, self.init_balance),
                "available": safe_float(account.available, self.init_balance),
                "margin_used": safe_float(account.margin),
                "unrealized_pnl": safe_float(account.float_profit),
                "realized_pnl": safe_float(account.close_profit),
                "commission": safe_float(account.commission),
            },
            "positions": positions_out,
            "orders": orders_out,
            "grids": [g.to_dict() for g in self._grids],
        }


async def run_server() -> None:
    load_local_env()
    init_balance = float(os.getenv("TQ_INIT_BALANCE", "500000"))
    raw_symbols = os.getenv("TQ_SYMBOLS", ",".join(DEFAULT_SYMBOLS))
    default_symbols = [s.strip() for s in raw_symbols.split(",") if s.strip()]
    host = os.getenv("GATEWAY_HOST", "0.0.0.0")
    port = int(os.getenv("GATEWAY_PORT", "8765"))

    core_holder: Dict[str, Optional[TqGatewayCore]] = {"core": None}
    username = os.getenv("TQ_USERNAME", "").strip()
    password = os.getenv("TQ_PASSWORD", "").strip()
    if username and password:
        c = TqGatewayCore(username, password, init_balance, default_symbols)
        c.start()
        core_holder["core"] = c

    clients: Set[Any] = set()

    async def handler(ws: Any) -> None:
        clients.add(ws)
        try:
            if core_holder["core"] is None:
                await ws.send(json.dumps({"type": "need_login", "message": "请在页面输入天勤账号密码登录"}, ensure_ascii=False))
            async for raw in ws:
                try:
                    msg = json.loads(raw)
                except json.JSONDecodeError:
                    await ws.send(json.dumps({"type": "error", "error": "invalid json"}))
                    continue

                if msg.get("action") == "login":
                    u = str(msg.get("username") or "").strip()
                    p = str(msg.get("password") or "").strip()
                    syms = msg.get("symbols") or default_symbols
                    if not u or not p:
                        await ws.send(json.dumps({"type": "error", "error": "天勤账号和密码不能为空"}, ensure_ascii=False))
                        continue
                    if core_holder["core"] is not None:
                        core_holder["core"].stop()
                    new_core = TqGatewayCore(u, p, init_balance, list(syms))
                    new_core.start()
                    core_holder["core"] = new_core
                    await ws.send(json.dumps({"type": "status", "message": "正在连接天勤实时行情..."}, ensure_ascii=False))
                elif core_holder["core"] is not None:
                    core_holder["core"].enqueue_command(msg)
        finally:
            clients.discard(ws)

    async def broadcaster() -> None:
        while True:
            core = core_holder["core"]
            if core is not None and clients:
                err = core.get_error()
                snap = core.get_snapshot()
                payload: Optional[str] = None
                if err:
                    payload = json.dumps({"type": "error", "error": err}, ensure_ascii=False)
                elif snap:
                    payload = json.dumps({"type": "snapshot", "data": snap}, ensure_ascii=False)
                if payload:
                    await asyncio.gather(
                        *(c.send(payload) for c in list(clients)),
                        return_exceptions=True,
                    )
            await asyncio.sleep(0.5)

    print(f"[TqGateway] 天勤模拟盘 WebSocket 网关启动: ws://{host}:{port}", flush=True)
    async with websockets.serve(handler, host, port):
        await broadcaster()


if __name__ == "__main__":
    asyncio.run(run_server())
