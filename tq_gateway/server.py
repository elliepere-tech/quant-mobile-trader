"""
Official TqSdk (天勤量化) real-time quote, live/paper-trading (TqAccount / TqKq / TqSim),
Dynamic Grid Engine, and Night Auction ("开盘捡钱包") gateway for QuantMobile.

Supports dual transport simultaneously:
  1. WebSocket gateway (`ws://0.0.0.0:8765`, configurable via `GATEWAY_PORT`)
  2. HTTP Hub API (`http://0.0.0.0:8766`, configurable via `GATEWAY_HTTP_PORT`)
     including `/hubstate`, `/hubcmd`, `/wallet`, `/api/auction/*`, compatible with
     QuantMobile App's Cloud Trading channel ("交易上云").

Credentials loading priority:
  1. Process environment variables
  2. Local `.env` and `tq_config.txt` (both gitignored)
  3. Runtime WebSocket `{"action": "login", ...}`
"""

from __future__ import annotations

import argparse
import asyncio
from datetime import datetime, timedelta
import json
import math
import os
import sys
import threading
import time
from dataclasses import dataclass, field
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Dict, List, Optional, Set
from urllib.parse import parse_qs, urlparse

import websockets

from option_executor import OptionExecutor

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

from dynamic_grid import (  # noqa: E402
    DynamicGridManager,
    normalize_ui_symbol,
    opt_float,
    resolve_tq_symbol,
    round_to_tick,
    safe_float,
    safe_int,
)
from night_auction import NightAuctionManager, WALLET_DASH_HTML  # noqa: E402

try:
    from tqsdk import TqAccount, TqApi, TqAuth, TqKq, TqSim
except ImportError as exc:
    raise SystemExit("未检测到 tqsdk，请先安装：pip install tqsdk websockets") from exc


DEFAULT_SYMBOLS = [
    "DCE.p2705",
    "DCE.y2705",
    "SHFE.ag2703",
    "GFEX.lc2705",
    "CFFEX.IM2703",
    "CFFEX.IC2703",
]


def load_local_env() -> None:
    """Loads `.env` and `tq_config.txt` without clobbering explicit env vars."""
    for fname in (".env", "tq_config.txt"):
        env_path = HERE / fname
        if not env_path.exists():
            continue
        for raw in env_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k = k.strip()
            v = v.strip().strip('"').strip("'")
            if k:
                os.environ.setdefault(k, v)
    if not os.environ.get("TQ_USERNAME") and os.environ.get("TQ_USER"):
        os.environ["TQ_USERNAME"] = os.environ["TQ_USER"]


def resolve_account_config(
    mode_override: Optional[str] = None,
) -> Dict[str, Any]:
    username = (os.getenv("TQ_USERNAME") or os.getenv("TQ_USER") or "").strip()
    password = os.getenv("TQ_PASSWORD", "").strip()
    broker_id = os.getenv("TQ_BROKER_ID", "").strip()
    broker_account = os.getenv("TQ_BROKER_ACCOUNT", "").strip()
    broker_password = os.getenv("TQ_BROKER_PASSWORD", "").strip()
    init_balance = safe_float(os.getenv("TQ_INIT_BALANCE", "500000"), 500000.0)
    raw_mode = (mode_override or os.getenv("TQ_MODE", "")).strip().lower()
    if not raw_mode:
        raw_mode = "live" if (broker_id and broker_account and broker_password) else "sim"
    if raw_mode == "live" and not (broker_id and broker_account and broker_password):
        raw_mode = "sim"
    return {
        "username": username,
        "password": password,
        "mode": raw_mode,
        "broker_id": broker_id,
        "broker_account": broker_account,
        "broker_password": broker_password,
        "init_balance": init_balance,
    }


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
        mode: str = "sim",
        broker_id: str = "",
        broker_account: str = "",
        broker_password: str = "",
        api_factory: Optional[Any] = None,
        grid_manager: Optional[DynamicGridManager] = None,
        auction_manager: Optional[NightAuctionManager] = None,
    ) -> None:
        self.username = username
        self.password = password
        self.init_balance = init_balance
        self.symbols = list(symbols)
        self.mode = mode
        self.broker_id = broker_id
        self.broker_account = broker_account
        self.broker_password = broker_password
        self._api_factory = api_factory

        if self.mode == "live" and self.broker_id and self.broker_account:
            self.broker_label = f"{self.broker_id} / {self.broker_account} (实盘)"
        elif self.mode == "kq":
            self.broker_label = "快期模拟 (TqKq)"
        else:
            self.broker_label = "本地模拟 (TqSim)"

        self.dynamic_grids = grid_manager or DynamicGridManager()
        self.option_executor = OptionExecutor()
        self.night_auction = auction_manager or NightAuctionManager(
            broker_label=self.broker_label,
            mode=self.mode,
        )

        self._lock = threading.Lock()
        self._cmd_queue: List[Dict[str, Any]] = []
        self._latest_snapshot: Optional[Dict[str, Any]] = None
        self._grids: List[GridStrategyState] = []
        self._grid_seq = 1
        self._running = True
        self._error: Optional[str] = None
        self._status: str = f"正在连接天勤 ({self.broker_label})..."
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

    def _create_api(self) -> Any:
        if self._api_factory is not None:
            return self._api_factory()
        auth = TqAuth(self.username, self.password)
        if self.mode == "live":
            if not (self.broker_id and self.broker_account and self.broker_password):
                raise RuntimeError("实盘模式需要完整配置 TQ_BROKER_ID / TQ_BROKER_ACCOUNT / TQ_BROKER_PASSWORD")
            account = TqAccount(self.broker_id, self.broker_account, self.broker_password)
        elif self.mode == "kq":
            account = TqKq()
        else:
            account = TqSim(init_balance=self.init_balance)
        return TqApi(account, auth=auth)

    def _subscribe_symbol(
        self,
        api: Any,
        raw_sym: str,
        quotes: Dict[str, Any],
        klines: Dict[str, Any],
        positions: Dict[str, Any],
        valid_symbols: List[str],
    ) -> Optional[str]:
        sym = resolve_tq_symbol(raw_sym)
        if sym in quotes:
            return sym
        try:
            quotes[sym] = api.get_quote(sym)
            klines[sym] = api.get_kline_serial(sym, duration_seconds=60, data_length=60)
            positions[sym] = api.get_position(sym)
            if sym not in valid_symbols:
                valid_symbols.append(sym)
            return sym
        except Exception:
            return None

    def _warmup_15m_klines(self, api: Any) -> None:
        """启动预热：对启用 15m ATR 或双均线过滤的合约拉取历史已收盘 15 分钟 K 线。"""
        need_syms: List[str] = []
        for g in self.dynamic_grids.strategies:
            if g.ema_slow_15m > 0 or g.ema_fast_15m > 0 or g.atr_step_mult > 0 or g.atr_tp_mult > 0 or g.atr_rf_mult > 0:
                tq_sym = resolve_tq_symbol(g.symbol)
                if tq_sym not in need_syms:
                    need_syms.append(tq_sym)
        for sym in need_syms:
            try:
                df = api.get_kline_serial(sym, duration_seconds=900, data_length=1200)
                if df is None or not hasattr(df, "iloc") or len(df) < 2:
                    continue
                bars: List[List[float]] = []
                closed_df = df.iloc[:-1]
                for i in range(len(closed_df)):
                    row = closed_df.iloc[i]
                    c_val = float(row["close"])
                    if math.isnan(c_val) or c_val <= 0:
                        continue
                    dt_ns = int(row["datetime"])
                    b_id = dt_ns // 1_000_000_000 // 900
                    o_val = float(row["open"])
                    h_val = float(row["high"])
                    l_val = float(row["low"])
                    if math.isnan(o_val) or math.isnan(h_val) or math.isnan(l_val):
                        continue
                    bars.append([b_id, o_val, h_val, l_val, c_val])
                if bars:
                    self.dynamic_grids.seed_15m_bars(sym, bars)
            except Exception:
                pass

    def _run_tq_loop(self) -> None:
        while self._running:
            api: Any = None
            try:
                api = self._create_api()

                valid_symbols: List[str] = []
                quotes: Dict[str, Any] = {}
                klines: Dict[str, Any] = {}
                positions: Dict[str, Any] = {}

                all_initial = list(self.symbols)
                for g in self.dynamic_grids.strategies:
                    if resolve_tq_symbol(g.symbol) not in [resolve_tq_symbol(x) for x in all_initial]:
                        all_initial.append(g.symbol)

                for raw_sym in all_initial:
                    self._subscribe_symbol(api, raw_sym, quotes, klines, positions, valid_symbols)

                if not valid_symbols:
                    raise RuntimeError("未能订阅到任何有效合约，请检查合约代码")

                self.symbols = valid_symbols
                self._warmup_15m_klines(api)
                account = api.get_account()
                orders_map = api.get_order()
                trades_map = api.get_trade() if hasattr(api, "get_trade") else {}

                self.night_auction.bind_api(api, broker_label=self.broker_label, mode=self.mode)

                with self._lock:
                    self._status = f"已连接天勤 ({self.broker_label})"
                    self._error = None

                while self._running:
                    api.wait_update(deadline=time.time() + 0.25)

                    with self._lock:
                        pending = list(self._cmd_queue)
                        self._cmd_queue.clear()

                    for cmd in pending:
                        self._handle_command(api, quotes, klines, positions, valid_symbols, orders_map, cmd)

                    self.night_auction.step()
                    auction_blocking = self.night_auction.is_blocking_grids()

                    self.dynamic_grids.evaluate_all(
                        api,
                        quotes,
                        auction_blocking=auction_blocking,
                    )

                    for sym, q in quotes.items():
                        last_p = safe_float(getattr(q, "last_price", 0.0))
                        if last_p != 0 or "SPC" in sym:
                            self._evaluate_grids(api, sym, q, last_p)

                    all_pos = api.get_position() if hasattr(api, "get_position") else {}
                    merged_positions = dict(positions)
                    if all_pos is not None and hasattr(all_pos, "items"):
                        for psym, pobj in all_pos.items():
                            if psym not in merged_positions:
                                merged_positions[psym] = pobj
                    self.option_executor.step(
                        api,
                        self.dynamic_grids.strategies,
                        quotes,
                        merged_positions,
                        orders_map,
                    )
                    snap = self._build_snapshot(quotes, klines, account, merged_positions, orders_map, trades_map)
                    with self._lock:
                        self._latest_snapshot = snap
                        self._error = None
            except Exception as exc:
                with self._lock:
                    self._error = f"天勤连接失败: {exc}"
                    self._status = "连接失败，15秒后重连..."
            finally:
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
            if self._running:
                for _ in range(30):
                    if not self._running:
                        break
                    time.sleep(0.5)

    def _resolve_trade_symbol(self, quote: Any, fallback_sym: str) -> str:
        # 仅主连/指数虚拟合约(KQ.*)需要映射到 underlying_symbol；期权合约本身就是可交易合约，不能映射成标的商品期货
        if fallback_sym.startswith("KQ."):
            underlying = getattr(quote, "underlying_symbol", "")
            return underlying if underlying else fallback_sym
        return fallback_sym

    @staticmethod
    def _clamp_price(price: float, quote: Any) -> float:
        tick = safe_float(getattr(quote, "price_tick", 1.0), 1.0)
        up = opt_float(getattr(quote, "upper_limit", None))
        lo = opt_float(getattr(quote, "lower_limit", None))
        px = price
        if up is not None and lo is not None and up > lo and not (up == 0 and lo == 0):
            if px > up:
                px = up
            if px < lo:
                px = lo
        return round_to_tick(px, tick)

    @staticmethod
    def _resolve_manual_close_offset(sym: str, pos: Any, side: str, vol: int) -> str:
        if not sym.startswith(("SHFE.", "INE.")):
            return "CLOSE"
        is_sell = side == "SELL"
        today = safe_int(getattr(pos, "pos_long_today" if is_sell else "pos_short_today", 0))
        his = safe_int(getattr(pos, "pos_long_his" if is_sell else "pos_short_his", 0))
        if today >= vol:
            return "CLOSETODAY"
        if his >= vol:
            return "CLOSE"
        return "CLOSETODAY" if today > 0 else "CLOSE"

    def _handle_command(
        self,
        api: Any,
        quotes: Dict[str, Any],
        klines: Dict[str, Any],
        positions: Dict[str, Any],
        valid_symbols: List[str],
        orders_map: Dict[str, Any],
        cmd: Dict[str, Any],
    ) -> None:
        action = cmd.get("action")
        if action == "place_order":
            sym = resolve_tq_symbol(str(cmd.get("symbol") or ""))
            q = quotes.get(sym)
            if not q:
                return
            trade_sym = self._resolve_trade_symbol(q, sym)
            side = "BUY" if str(cmd.get("side", "Buy")).lower() == "buy" else "SELL"
            offset_raw = "OPEN" if str(cmd.get("offset", "Open")).lower() == "open" else "CLOSE"
            volume = max(1, safe_int(cmd.get("volume", 1), 1))
            price_mode = cmd.get("price_mode", "Counterparty")

            last_p = safe_float(getattr(q, "last_price", 0.0))
            ask1 = safe_float(getattr(q, "ask_price1", last_p), last_p)
            bid1 = safe_float(getattr(q, "bid_price1", last_p), last_p)

            if price_mode == "Limit" and cmd.get("limit_price") is not None:
                limit_price = safe_float(cmd["limit_price"], last_p)
            elif price_mode == "Queue":
                limit_price = bid1 if side == "BUY" else ask1
            else:
                limit_price = ask1 if side == "BUY" else bid1

            limit_price = self._clamp_price(limit_price, q)
            offset = offset_raw
            if offset == "CLOSE":
                pos = positions.get(sym)
                if pos is not None:
                    offset = self._resolve_manual_close_offset(sym, pos, side, volume)

            if ("SPC" in sym) or limit_price > 0:
                api.insert_order(
                    symbol=trade_sym,
                    direction=side,
                    offset=offset,
                    volume=volume,
                    limit_price=limit_price,
                )

        elif action == "cancel_order":
            order_id = str(cmd.get("order_id") or "")
            if order_id:
                ord_obj = orders_map.get(order_id) or order_id
                try:
                    api.cancel_order(ord_obj)
                except Exception:
                    pass

        elif action == "close_all":
            raw_target = str(cmd.get("symbol") or "").strip()
            target_sym = resolve_tq_symbol(raw_target) if raw_target else None
            for sym, pos in positions.items():
                if target_sym and sym != target_sym:
                    continue
                q = quotes.get(sym)
                if not q:
                    continue
                trade_sym = self._resolve_trade_symbol(q, sym)
                long_v = safe_int(getattr(pos, "pos_long", 0))
                short_v = safe_int(getattr(pos, "pos_short", 0))
                if long_v > 0:
                    bid1 = self._clamp_price(safe_float(getattr(q, "bid_price1", 0.0), safe_float(q.last_price)), q)
                    off = self._resolve_manual_close_offset(sym, pos, "SELL", long_v)
                    api.insert_order(symbol=trade_sym, direction="SELL", offset=off, volume=long_v, limit_price=bid1)
                if short_v > 0:
                    ask1 = self._clamp_price(safe_float(getattr(q, "ask_price1", 0.0), safe_float(q.last_price)), q)
                    off = self._resolve_manual_close_offset(sym, pos, "BUY", short_v)
                    api.insert_order(symbol=trade_sym, direction="BUY", offset=off, volume=short_v, limit_price=ask1)

        elif action == "reverse_position":
            sym = resolve_tq_symbol(str(cmd.get("symbol") or ""))
            is_long = bool(cmd.get("is_long"))
            pos = positions.get(sym)
            q = quotes.get(sym)
            if not pos or not q:
                return
            trade_sym = self._resolve_trade_symbol(q, sym)
            vol = safe_int(pos.pos_long) if is_long else safe_int(pos.pos_short)
            if vol <= 0:
                return
            if is_long:
                bid1 = self._clamp_price(safe_float(getattr(q, "bid_price1", 0.0), safe_float(q.last_price)), q)
                off = self._resolve_manual_close_offset(sym, pos, "SELL", vol)
                api.insert_order(symbol=trade_sym, direction="SELL", offset=off, volume=vol, limit_price=bid1)
                api.insert_order(symbol=trade_sym, direction="SELL", offset="OPEN", volume=vol, limit_price=bid1)
            else:
                ask1 = self._clamp_price(safe_float(getattr(q, "ask_price1", 0.0), safe_float(q.last_price)), q)
                off = self._resolve_manual_close_offset(sym, pos, "BUY", vol)
                api.insert_order(symbol=trade_sym, direction="BUY", offset=off, volume=vol, limit_price=ask1)
                api.insert_order(symbol=trade_sym, direction="BUY", offset="OPEN", volume=vol, limit_price=ask1)

        elif action == "add_symbol":
            raw_sym = str(cmd.get("symbol") or "").strip()
            if raw_sym:
                self._subscribe_symbol(api, raw_sym, quotes, klines, positions, valid_symbols)

        # ---- 动态网格策略控制（App 云端通道完整同步） ----
        elif action == "toggle_adv_grid":
            gid = str(cmd.get("id") or cmd.get("grid_id") or "")
            desired = cmd["active"] if "active" in cmd and cmd["active"] is not None else None
            self.dynamic_grids.toggle(gid, api=api, quotes=quotes, desired_active=desired)

        elif action == "update_adv_grid":
            strat = cmd.get("strategy") if isinstance(cmd.get("strategy"), dict) else cmd
            if isinstance(strat, dict):
                if strat.get("symbol"):
                    self._subscribe_symbol(api, str(strat["symbol"]), quotes, klines, positions, valid_symbols)
                self.dynamic_grids.update_params(strat, api=api)

        elif action == "adjust_adv_grid_plan":
            gid = str(cmd.get("id") or cmd.get("grid_id") or "")
            delta = safe_int(cmd.get("delta"), 0)
            self.dynamic_grids.adjust_plan(gid, delta)

        elif action == "create_adv_grid":
            strat = cmd.get("strategy") if isinstance(cmd.get("strategy"), dict) else cmd
            if isinstance(strat, dict):
                if strat.get("symbol"):
                    self._subscribe_symbol(api, str(strat["symbol"]), quotes, klines, positions, valid_symbols)
                self.dynamic_grids.create(strat, quotes=quotes)

        elif action == "delete_adv_grid":
            gid = str(cmd.get("id") or cmd.get("grid_id") or "")
            self.dynamic_grids.delete(gid, api=api)

        elif action == "sync_adv_strategies":
            items = cmd.get("strategies") or []
            if isinstance(items, list):
                for m in items:
                    if isinstance(m, dict) and m.get("symbol"):
                        self._subscribe_symbol(api, str(m["symbol"]), quotes, klines, positions, valid_symbols)
                self.dynamic_grids.sync_from_hot_list(items)

        # ---- 夜盘竞价策略控制（开盘捡钱包） ----
        elif action == "auction_start":
            self.night_auction.start(session=cmd.get("session"))

        elif action == "auction_stop":
            self.night_auction.stop(session=cmd.get("session"))

        elif action == "auction_save_config":
            cfg_payload = cmd.get("config") if isinstance(cmd.get("config"), dict) else cmd
            if isinstance(cfg_payload, dict):
                self.night_auction.save_config(cfg_payload)

        # ---- 传统区间网格兼容 ----
        elif action == "create_grid":
            sym = resolve_tq_symbol(str(cmd["symbol"]))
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
                    symbol=normalize_ui_symbol(sym),
                    name=cmd.get("name") or f"{normalize_ui_symbol(sym)} 网格",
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

    def _evaluate_grids(self, api: Any, sym: str, q: Any, last_p: float) -> None:
        trade_sym = self._resolve_trade_symbol(q, sym)
        mult = safe_float(getattr(q, "volume_multiple", 10.0), 10.0)
        ask1 = self._clamp_price(safe_float(getattr(q, "ask_price1", last_p), last_p), q)
        bid1 = self._clamp_price(safe_float(getattr(q, "bid_price1", last_p), last_p), q)
        ui_sym = normalize_ui_symbol(sym)

        for g in self._grids:
            if not g.active or normalize_ui_symbol(g.symbol) != ui_sym or len(g.levels) < 2:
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
        trades_map: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        instruments_out = []
        quotes_out = []
        klines_out: Dict[str, List[Dict[str, Any]]] = {}

        for sym in self.symbols:
            q = quotes[sym]
            kline_close = float("nan")
            kdf = klines.get(sym)
            if kdf is not None:
                try:
                    if hasattr(kdf, "iloc") and len(kdf) > 0:
                        kline_close = safe_float(kdf.iloc[-1]["close"], float("nan"))
                except Exception:
                    kline_close = float("nan")
            pre_close = safe_float(getattr(q, "pre_settlement", 0.0), safe_float(getattr(q, "pre_close", 0.0), 0.0))
            raw_last = safe_float(getattr(q, "last_price", float("nan")), float("nan"))
            if math.isnan(raw_last) or ("SPC" not in sym and raw_last <= 0):
                last_p = safe_float(getattr(q, "close", float("nan")), float("nan"))
                if math.isnan(last_p) or ("SPC" not in sym and last_p <= 0):
                    last_p = kline_close if (not math.isnan(kline_close) and (kline_close > 0 or "SPC" in sym)) else pre_close
            else:
                last_p = raw_last
            tick = safe_float(getattr(q, "price_tick", 1.0), 1.0)
            mult = safe_float(getattr(q, "volume_multiple", 10.0), 10.0)
            chg = (last_p - pre_close) if pre_close != 0 else 0.0
            chg_pct = (chg / abs(pre_close) * 100.0) if pre_close != 0 else 0.0
            ui_sym = normalize_ui_symbol(sym)

            instruments_out.append(
                {
                    "symbol": ui_sym,
                    "name": getattr(q, "instrument_name", "") or ui_sym,
                    "exchange": sym.split(".")[0] if "." in sym else "TQ",
                    "tick_size": tick,
                    "multiplier": mult,
                    "margin_rate": 0.10,
                    "commission_per_lot": 2.5 if sym.startswith("DCE.") else 5.0,
                }
            )

            asks = []
            bids = []
            is_spc = "SPC" in sym
            for lv in range(1, 6):
                ap = opt_float(getattr(q, f"ask_price{lv}", None))
                av = safe_int(getattr(q, f"ask_volume{lv}", 0))
                bp = opt_float(getattr(q, f"bid_price{lv}", None))
                bv = safe_int(getattr(q, f"bid_volume{lv}", 0))
                if ap is not None and (is_spc or ap > 0):
                    asks.append({"price": ap, "volume": av})
                if bp is not None and (is_spc or bp > 0):
                    bids.append({"price": bp, "volume": bv})
            if not asks and (is_spc or last_p > 0):
                asks.append({"price": last_p, "volume": 1})
            if not bids and (is_spc or last_p > 0):
                bids.append({"price": last_p, "volume": 1})

            quotes_out.append(
                {
                    "symbol": ui_sym,
                    "last_price": last_p,
                    "pre_close": pre_close,
                    "open": safe_float(getattr(q, "open", last_p), last_p),
                    "high": safe_float(getattr(q, "highest", last_p), last_p),
                    "low": safe_float(getattr(q, "lowest", last_p), last_p),
                    "volume": safe_int(getattr(q, "volume", 0)),
                    "change": chg,
                    "change_pct": chg_pct,
                    "asks": asks,
                    "bids": bids,
                    "timestamp_ms": int(time.time() * 1000),
                }
            )

            df = klines[sym]
            bars = []
            if df is not None:
                for _, row in df.tail(60).iterrows():
                    c = safe_float(row.get("close"), float("nan"))
                    if math.isnan(c) or (not is_spc and c <= 0):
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
            if ".SP " in sym or sym.startswith("SP "):
                continue
            q = quotes.get(sym)
            ui_sym = normalize_ui_symbol(sym)
            last_p = safe_float(getattr(q, "last_price", 0.0)) if q is not None else safe_float(getattr(pos, "last_price", 0.0))
            long_v = safe_int(getattr(pos, "pos_long", 0)) or (
                safe_int(getattr(pos, "pos_long_today", 0)) + safe_int(getattr(pos, "pos_long_his", 0))
            )
            short_v = safe_int(getattr(pos, "pos_short", 0)) or (
                safe_int(getattr(pos, "pos_short_today", 0)) + safe_int(getattr(pos, "pos_short_his", 0))
            )
            if long_v > 0:
                positions_out.append(
                    {
                        "symbol": ui_sym,
                        "direction": "Long",
                        "volume": long_v,
                        "avg_price": safe_float(getattr(pos, "open_price_long", last_p)),
                        "last_price": last_p,
                        "unrealized_pnl": safe_float(getattr(pos, "float_profit_long", 0.0)),
                        "margin_used": safe_float(getattr(pos, "margin_long", 0.0)),
                    }
                )
            if short_v > 0:
                positions_out.append(
                    {
                        "symbol": ui_sym,
                        "direction": "Short",
                        "volume": short_v,
                        "avg_price": safe_float(getattr(pos, "open_price_short", last_p)),
                        "last_price": last_p,
                        "unrealized_pnl": safe_float(getattr(pos, "float_profit_short", 0.0)),
                        "margin_used": safe_float(getattr(pos, "margin_short", 0.0)),
                    }
                )

        now_dt = datetime.now()
        if now_dt.hour >= 18:
            session_start_dt = now_dt.replace(hour=18, minute=0, second=0, microsecond=0)
        else:
            back_days = 3 if now_dt.weekday() == 0 else 1
            session_start_dt = (now_dt - timedelta(days=back_days)).replace(hour=18, minute=0, second=0, microsecond=0)
        session_start_ns = int(session_start_dt.timestamp() * 1_000_000_000)

        orders_out = []
        working_items = []
        other_items = []
        daily_order_stats: Dict[str, Dict[str, int]] = {}
        for oid, ord_obj in list(orders_map.items())[::-1]:
            ins_ns = safe_int(getattr(ord_obj, "insert_date_time", 0))
            if ins_ns > 0 and ins_ns < session_start_ns:
                continue
            raw_sym_stat = normalize_ui_symbol(
                f"{getattr(ord_obj, 'exchange_id', '')}.{getattr(ord_obj, 'instrument_id', '')}"
            )
            st_stat = daily_order_stats.setdefault(
                raw_sym_stat, {"orders": 0, "cancels": 0, "filled": 0, "info_vol": 0}
            )
            st_stat["orders"] += 1
            st_stat["info_vol"] += 1
            status_raw = str(getattr(ord_obj, "status", "FINISHED"))
            vol_orig_s = safe_int(getattr(ord_obj, "volume_orign", 0))
            vol_left_s = safe_int(getattr(ord_obj, "volume_left", 0))
            filled_s = max(0, vol_orig_s - vol_left_s)
            if status_raw == "ALIVE" and not getattr(ord_obj, "is_dead", False):
                working_items.append((oid, ord_obj))
            else:
                other_items.append((oid, ord_obj))
                if filled_s > 0:
                    st_stat["filled"] += 1
                else:
                    st_stat["cancels"] += 1
                    st_stat["info_vol"] += 1
        other_items.sort(key=lambda kv: safe_int(getattr(kv[1], "insert_date_time", 0)), reverse=True)
        other_items = other_items[:50]
        for oid, ord_obj in working_items + other_items:
            status_raw = str(getattr(ord_obj, "status", "FINISHED"))
            vol_orig = safe_int(getattr(ord_obj, "volume_orign", 0))
            vol_left = safe_int(getattr(ord_obj, "volume_left", 0))
            filled = max(0, vol_orig - vol_left)
            if status_raw == "ALIVE" and not getattr(ord_obj, "is_dead", False):
                status = "Working"
            elif filled > 0:
                status = "Filled"
            else:
                status = "Cancelled"
            raw_ord_sym = f"{getattr(ord_obj, 'exchange_id', '')}.{getattr(ord_obj, 'instrument_id', '')}"
            orders_out.append(
                {
                    "id": str(oid),
                    "symbol": normalize_ui_symbol(raw_ord_sym),
                    "side": "Buy" if getattr(ord_obj, "direction", "BUY") == "BUY" else "Sell",
                    "offset": "Open" if str(getattr(ord_obj, "offset", "OPEN")).upper() == "OPEN" else "Close",
                    "price_mode": "Limit",
                    "price": safe_float(getattr(ord_obj, "limit_price", 0.0)),
                    "volume": vol_orig,
                    "filled_volume": filled,
                    "filled_price": safe_float(getattr(ord_obj, "trade_price", 0.0)),
                    "status": status,
                    "source": self.mode,
                    "message": getattr(ord_obj, "last_msg", "") or status,
                }
            )

        trades_out = []
        trade_agg: Dict[Tuple[str, str, str], Dict[str, Any]] = {}
        if trades_map:
            t_items = sorted(
                trades_map.items(),
                key=lambda kv: safe_int(getattr(kv[1], "trade_date_time", 0)),
                reverse=True,
            )
            for tid, tr_obj in t_items:
                raw_tr_sym = f"{getattr(tr_obj, 'exchange_id', '')}.{getattr(tr_obj, 'instrument_id', '')}"
                t_ns = safe_int(getattr(tr_obj, "trade_date_time", 0))
                # 官方交易日定义：自前一交易日夜盘(18:00后)起至次日15:00收盘
                if t_ns > 0 and t_ns < session_start_ns:
                    continue
                ui_tr_sym = normalize_ui_symbol(raw_tr_sym)
                side_tr = "Buy" if getattr(tr_obj, "direction", "BUY") == "BUY" else "Sell"
                off_tr = "Open" if str(getattr(tr_obj, "offset", "OPEN")).upper() == "OPEN" else "Close"
                vol_tr = safe_int(getattr(tr_obj, "volume", 0))
                px_tr = safe_float(getattr(tr_obj, "price", 0.0))
                agg = trade_agg.setdefault(
                    (ui_tr_sym, side_tr, off_tr),
                    {"symbol": ui_tr_sym, "side": side_tr, "offset": off_tr, "count": 0, "volume": 0, "amount": 0.0},
                )
                agg["count"] += 1
                agg["volume"] += vol_tr
                agg["amount"] += vol_tr * px_tr
                if len(trades_out) < 60:
                    t_str = ""
                    if t_ns > 0:
                        try:
                            t_str = datetime.fromtimestamp(t_ns / 1_000_000_000).strftime("%H:%M:%S")
                        except Exception:
                            t_str = ""
                    trades_out.append(
                        {
                            "id": str(tid),
                            "order_id": str(getattr(tr_obj, "order_id", "")),
                            "symbol": ui_tr_sym,
                            "side": side_tr,
                            "offset": off_tr,
                            "volume": vol_tr,
                            "price": px_tr,
                            "time": t_str,
                            "source": self.mode,
                        }
                    )
        trade_summary_out = [
            {
                "symbol": v["symbol"],
                "side": v["side"],
                "offset": v["offset"],
                "count": v["count"],
                "volume": v["volume"],
                "avg_price": round(v["amount"] / max(1, v["volume"]), 2),
            }
            for v in trade_agg.values()
        ]

        static_bal = safe_float(getattr(account, "static_balance", self.init_balance), self.init_balance)
        equity = safe_float(getattr(account, "balance", static_bal), static_bal)
        state_rev, adv_list = self.dynamic_grids.snapshot_with_rev()
        return {
            "state_rev": state_rev,
            "account_mode": self.mode,
            "broker_label": self.broker_label,
            "has_live_config": bool(self.broker_id and self.broker_account and self.broker_password),
            "has_kq_config": bool(self.username and self.password),
            "instruments": instruments_out,
            "quotes": quotes_out,
            "klines": klines_out,
            "account": {
                "initial_balance": self.init_balance if self.mode == "sim" else static_bal,
                "balance": static_bal,
                "equity": equity,
                "available": safe_float(getattr(account, "available", equity), equity),
                "margin_used": safe_float(getattr(account, "margin", 0.0)),
                "unrealized_pnl": safe_float(getattr(account, "float_profit", 0.0)),
                "realized_pnl": safe_float(getattr(account, "close_profit", 0.0)),
                "commission": safe_float(getattr(account, "commission", 0.0)),
            },
            "positions": positions_out,
            "orders": orders_out,
            "daily_order_stats": daily_order_stats,
            "trades": trades_out,
            "trade_summary": trade_summary_out,
            "grids": [g.to_dict() for g in self._grids],
            "advanced_grids": adv_list,
            "night_auction": self.night_auction.snapshot(),
        }

    def build_hub_state(self) -> Dict[str, Any]:
        """构造 8766 云端 Hub 状态（兼容旧版 peers 结构 + 完整同步 advanced_grids / night_auction）。"""
        snap = self.get_snapshot()
        if snap is None:
            state_rev, adv_list = self.dynamic_grids.snapshot_with_rev()
            return {
                "ok": True,
                "connected": False,
                "state_rev": state_rev,
                "status": self.get_status(),
                "error": self.get_error(),
                "account_mode": self.mode,
                "broker_label": self.broker_label,
                "has_live_config": bool(self.broker_id and self.broker_account and self.broker_password),
                "has_kq_config": bool(self.username and self.password),
                "advanced_grids": adv_list,
                "night_auction": self.night_auction.snapshot(),
                "peers": [],
            }

        quotes_by_sym = {q["symbol"]: q for q in snap.get("quotes") or []}
        pos_by_sym: Dict[str, Dict[str, Any]] = {}
        for p in snap.get("positions") or []:
            d = pos_by_sym.setdefault(p["symbol"], {"long": 0, "short": 0, "long_avg": 0.0, "short_avg": 0.0})
            if p["direction"] == "Long":
                d["long"] = p["volume"]
                d["long_avg"] = p["avg_price"]
            else:
                d["short"] = p["volume"]
                d["short_avg"] = p["avg_price"]

        working_by_sym: Dict[str, List[Dict[str, Any]]] = {}
        for o in snap.get("orders") or []:
            if o.get("status") != "Working":
                continue
            working_by_sym.setdefault(o["symbol"], []).append({
                "id": o["id"],
                "direction": "BUY" if o["side"] == "Buy" else "SELL",
                "offset": "OPEN" if o["offset"] == "Open" else "CLOSE",
                "price": o["price"],
                "volume": o["volume"],
                "vol_left": max(0, o["volume"] - o["filled_volume"]),
                "tag": o.get("source", "gateway"),
            })

        acct = snap.get("account") or {}
        peers = []
        for idx, g in enumerate(snap.get("advanced_grids") or []):
            sym = g["symbol"]
            q = quotes_by_sym.get(sym, {})
            ap = pos_by_sym.get(sym, {"long": 0, "short": 0, "long_avg": 0.0, "short_avg": 0.0})
            held = sum(e.get("volume", 1) for e in (g.get("entries") or []))
            peers.append({
                "port": 8800 + idx,
                "id": g["id"],
                "name": g["name"],
                "state": {
                    "id": g["id"],
                    "name": g["name"],
                    "symbol": sym,
                    "direction": g["direction"].lower(),
                    "spread": q.get("last_price", 0.0),
                    "tick": 2.0 if ("p27" in sym or "y27" in sym) else 1.0,
                    "plan": g["plan_lots"],
                    "open_pairs": held,
                    "net": held if g["direction"] == "Long" else -held,
                    "gear": [g["active_sell_gap"], g["active_buy_gap"]],
                    "pair_count": g["pair_count"],
                    "realized_points": g["realized_points"],
                    "roll_pool": g["roll_acc_pts"],
                    "roll_need": g["roll_need_pts"],
                    "px_floor": g.get("px_floor") or 0.0,
                    "px_ceil": g.get("px_ceil") or 0.0,
                    "active": g["active"],
                    "qts": time.strftime("%H:%M:%S"),
                    "account": {
                        "equity": acct.get("equity", 0.0),
                        "available": acct.get("available", 0.0),
                        "today_pnl": acct.get("realized_pnl", 0.0) + acct.get("unrealized_pnl", 0.0),
                    },
                    "acc": ap,
                    "orders": working_by_sym.get(sym, []),
                },
            })

        return {
            "ok": True,
            "connected": True,
            "state_rev": snap.get("state_rev", self.dynamic_grids.state_rev),
            "status": self.get_status(),
            "error": self.get_error(),
            "account_mode": snap["account_mode"],
            "broker_label": snap["broker_label"],
            "has_live_config": snap.get("has_live_config", False),
            "has_kq_config": snap.get("has_kq_config", False),
            "instruments": snap["instruments"],
            "quotes": snap["quotes"],
            "klines": snap["klines"],
            "account": snap["account"],
            "positions": snap["positions"],
            "orders": snap["orders"],
            "daily_order_stats": snap.get("daily_order_stats", {}),
            "trades": snap.get("trades", []),
            "trade_summary": snap.get("trade_summary", []),
            "grids": snap["grids"],
            "advanced_grids": snap["advanced_grids"],
            "night_auction": snap["night_auction"],
            "peers": peers,
        }


def dispatch_hub_command(core: Optional[TqGatewayCore], path: str, body: Any, target: Any = None) -> Dict[str, Any]:
    """Translates HTTP Hub `/hubcmd` or direct REST calls into `TqGatewayCore` commands."""
    if core is None:
        return {"ok": False, "error": "天勤核心未登录"}

    data: Dict[str, Any] = {}
    if isinstance(body, dict):
        data = dict(body)
    elif isinstance(body, str) and body.strip():
        s = body.strip()
        if s.startswith("{"):
            try:
                parsed = json.loads(s)
                if isinstance(parsed, dict):
                    data = parsed
            except json.JSONDecodeError:
                data = {"raw": s}
        else:
            data = {"raw": s}

    target_id = str(data.get("id") or data.get("grid_id") or data.get("strategy_id") or "")
    if not target_id and target is not None:
        t_str = str(target)
        if t_str.startswith("STR_") or t_str.startswith("ADV"):
            target_id = t_str
        else:
            try:
                t_num = int(target)
                if t_num >= 8800:
                    idx = t_num - 8800
                    if 0 <= idx < len(core.dynamic_grids.strategies):
                        target_id = core.dynamic_grids.strategies[idx].id
            except (TypeError, ValueError):
                pass

    p = path.strip()
    if p == "/planup" or p == "/plandown":
        val = safe_int(data.get("delta", data.get("value", data.get("raw", 1))), 1)
        delta = abs(val) if p == "/planup" else -abs(val)
        g = core.dynamic_grids.adjust_plan(target_id, delta)
        if g is None:
            return {"ok": False, "error": f"未找到策略 {target_id}"}
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "state_rev": rev, "advanced_grids": adv}
    if p == "/toggle":
        desired = bool(data["active"]) if ("active" in data and data["active"] is not None) else None
        g = core.dynamic_grids.toggle(target_id, desired_active=desired)
        if g is None:
            return {"ok": False, "error": f"未找到策略 {target_id}"}
        if not g.active:
            # 交易主线程负责用 api 撤销该策略的在途挂单
            core.enqueue_command({"action": "toggle_adv_grid", "id": target_id, "active": False})
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "active": g.active, "state_rev": rev, "advanced_grids": adv}
    if p == "/params":
        if target_id and "id" not in data:
            data["id"] = target_id
        g = core.dynamic_grids.update_params(data)
        if g is None:
            return {"ok": False, "error": f"未找到策略 {target_id}"}
        if data.get("symbol"):
            core.enqueue_command({"action": "subscribe_symbol", "symbol": str(data["symbol"])})
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "state_rev": rev, "advanced_grids": adv}
    if p == "/adv_create":
        g = core.dynamic_grids.create(data)
        if g.symbol:
            core.enqueue_command({"action": "subscribe_symbol", "symbol": g.symbol})
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "id": g.id, "state_rev": rev, "advanced_grids": adv}
    if p == "/adv_delete":
        if core.dynamic_grids.find(target_id) is not None:
            core.enqueue_command({"action": "delete_adv_grid", "id": target_id})
            core.dynamic_grids.delete(target_id)
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "state_rev": rev, "advanced_grids": adv}
    if p == "/sync_adv_strategies":
        items = data.get("strategies") or []
        if isinstance(items, list):
            for m in items:
                if isinstance(m, dict) and m.get("symbol"):
                    core.enqueue_command({"action": "subscribe_symbol", "symbol": str(m["symbol"])})
            core.dynamic_grids.sync_from_hot_list(items)
        rev, adv = core.dynamic_grids.snapshot_with_rev()
        return {"ok": True, "state_rev": rev, "advanced_grids": adv}
    if p == "/trade":
        core.enqueue_command({
            "action": "place_order",
            "symbol": data.get("symbol") or "DCE.p2705",
            "side": "Buy" if str(data.get("side", "buy")).lower() == "buy" else "Sell",
            "offset": "Close" if str(data.get("offset", "open")).lower() == "close" else "Open",
            "price_mode": data.get("price_mode") or ("Limit" if data.get("price") is not None else "Counterparty"),
            "limit_price": data.get("price") if data.get("price") is not None else data.get("limit_price"),
            "volume": safe_int(data.get("vol", data.get("volume", 1)), 1),
        })
        return {"ok": True}
    if p == "/cancel_order":
        core.enqueue_command({"action": "cancel_order", "order_id": data.get("order_id") or data.get("raw")})
        return {"ok": True}
    if p == "/close_all":
        core.enqueue_command({"action": "close_all", "symbol": data.get("symbol", "")})
        return {"ok": True}
    if p == "/reverse":
        core.enqueue_command({
            "action": "reverse_position",
            "symbol": data.get("symbol", ""),
            "is_long": bool(data.get("is_long", True)),
        })
        return {"ok": True}
    if p in ("/auction/start", "/api/auction/start"):
        ok, msg = core.night_auction.start(session=data.get("session"))
        return {"ok": ok, "message": msg, "night_auction": core.night_auction.snapshot()}
    if p in ("/auction/stop", "/api/auction/stop"):
        ok, msg = core.night_auction.stop(session=data.get("session"))
        return {"ok": ok, "message": msg, "night_auction": core.night_auction.snapshot()}
    if p in ("/auction/config", "/api/auction/config"):
        ok, msg = core.night_auction.save_config(data)
        return {"ok": ok, "message": msg, "night_auction": core.night_auction.snapshot()}
    return {"ok": False, "error": f"未知指令路径: {p}"}


def switch_account_mode(
    core_holder: Dict[str, Optional[TqGatewayCore]],
    target_mode: str,
    acc_cfg: Optional[Dict[str, Any]] = None,
    default_symbols: Optional[List[str]] = None,
    api_factory: Optional[Any] = None,
) -> Dict[str, Any]:
    """Safely switch the active TqGatewayCore between sim/kq and live accounts."""
    mode = (target_mode or "").strip().lower()
    if mode not in ("live", "sim", "kq"):
        return {"ok": False, "error": f"不支持的账户模式: {target_mode}"}

    if acc_cfg is not None:
        cfg = dict(acc_cfg)
        username = (cfg.get("username") or "").strip()
        password = (cfg.get("password") or "").strip()
        broker_id = (cfg.get("broker_id") or "").strip()
        broker_account = (cfg.get("broker_account") or "").strip()
        broker_password = (cfg.get("broker_password") or "").strip()
        init_balance = safe_float(cfg.get("init_balance", 500000.0), 500000.0)
    else:
        load_local_env()
        cfg = resolve_account_config(mode)
        username = cfg["username"]
        password = cfg["password"]
        broker_id = cfg["broker_id"]
        broker_account = cfg["broker_account"]
        broker_password = cfg["broker_password"]
        init_balance = cfg["init_balance"]

    if mode == "live" and not (broker_id and broker_account and broker_password):
        return {"ok": False, "error": "未配置实盘期货公司/资金账号/密码"}

    old_core = core_holder.get("core")
    if old_core is not None and old_core.mode == mode:
        return {
            "ok": True,
            "account_mode": old_core.mode,
            "broker_label": old_core.broker_label,
            "unchanged": True,
        }

    eff_factory = api_factory if api_factory is not None else (old_core._api_factory if old_core is not None else None)
    if eff_factory is None and (not username or not password):
        return {"ok": False, "error": "未配置天勤账号/密码"}

    grid_mgr = old_core.dynamic_grids if old_core is not None else None
    auction_mgr = old_core.night_auction if old_core is not None else None
    syms = list(old_core.symbols) if old_core is not None else list(default_symbols or DEFAULT_SYMBOLS)

    if old_core is not None:
        old_core.stop()

    new_core = TqGatewayCore(
        username=username,
        password=password,
        init_balance=init_balance,
        symbols=syms,
        mode=mode,
        broker_id=broker_id,
        broker_account=broker_account,
        broker_password=broker_password,
        api_factory=eff_factory,
        grid_manager=grid_mgr,
        auction_manager=auction_mgr,
    )
    new_core.night_auction.broker_label = new_core.broker_label
    new_core.night_auction.mode = new_core.mode
    new_core.start()
    core_holder["core"] = new_core
    return {
        "ok": True,
        "account_mode": new_core.mode,
        "broker_label": new_core.broker_label,
    }


def start_http_hub(
    core_holder: Dict[str, Optional[TqGatewayCore]],
    host: str,
    http_port: int,
    token: str = "",
    acc_cfg: Optional[Dict[str, Any]] = None,
    default_symbols: Optional[List[str]] = None,
) -> ThreadingHTTPServer:
    """Starts the compatible 8766 HTTP Hub + Night Auction dashboard server."""

    class HubHandler(BaseHTTPRequestHandler):
        def log_message(self, *args: Any) -> None:
            pass

        def _send_json(self, code: int, obj: Any) -> None:
            import gzip as _gzip
            raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
            ae = (self.headers.get("Accept-Encoding") or "").lower()
            use_gzip = ("gzip" in ae) and len(raw) > 1024
            if use_gzip:
                raw = _gzip.compress(raw, compresslevel=5)
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")
            if use_gzip:
                self.send_header("Content-Encoding", "gzip")
                self.send_header("Vary", "Accept-Encoding")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _send_html(self, code: int, html: str) -> None:
            raw = html.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _auth_ok(self) -> bool:
            if not token:
                return True
            q = parse_qs(urlparse(self.path).query)
            qtok = (q.get("token") or [""])[0]
            auth_hdr = self.headers.get("Authorization", "")
            btok = auth_hdr[7:].strip() if auth_hdr.startswith("Bearer ") else ""
            return qtok == token or btok == token

        def do_OPTIONS(self) -> None:
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization")
            self.end_headers()

        def do_GET(self) -> None:
            if not self._auth_ok():
                self._send_json(401, {"ok": False, "error": "unauthorized"})
                return
            path = urlparse(self.path).path
            core = core_holder.get("core")
            if path == "/health":
                self._send_json(200, {"ok": True, "connected": core is not None})
                return
            if path in ("/", "/index.html", "/app"):
                base_dir = os.path.dirname(os.path.abspath(__file__))
                candidates = [
                    os.path.join(base_dir, "preview_web", "index.html"),
                    os.path.join(os.path.dirname(base_dir), "preview_web", "index.html"),
                ]
                for p in candidates:
                    if os.path.isfile(p):
                        with open(p, "r", encoding="utf-8") as fh:
                            self._send_html(200, fh.read())
                        return
                self._send_json(404, {"ok": False, "error": "preview_web/index.html not found"})
                return
            if path in ("/wallet", "/wallet/"):
                self._send_html(200, WALLET_DASH_HTML)
                return
            if path in ("/api/auction/status", "/api/status"):
                if core is None:
                    self._send_json(200, NightAuctionManager().snapshot())
                else:
                    self._send_json(200, core.night_auction.snapshot())
                return
            if path == "/hubstate":
                if core is None:
                    self._send_json(200, {"ok": True, "connected": False, "peers": [], "advanced_grids": [], "night_auction": NightAuctionManager().snapshot()})
                else:
                    self._send_json(200, core.build_hub_state())
                return
            if path == "/state":
                if core is None:
                    self._send_json(200, {"ok": False, "error": "not connected"})
                else:
                    self._send_json(200, core.get_snapshot() or {"ok": True, "status": core.get_status()})
                return
            self._send_json(404, {"ok": False, "error": "not found"})

        def do_POST(self) -> None:
            if not self._auth_ok():
                self._send_json(401, {"ok": False, "error": "unauthorized"})
                return
            path = urlparse(self.path).path
            core = core_holder.get("core")
            te = str(self.headers.get("Transfer-Encoding", "")).lower()
            if "chunked" in te:
                chunks: List[bytes] = []
                while True:
                    line = self.rfile.readline()
                    if not line:
                        break
                    size_str = line.split(b";", 1)[0].strip()
                    try:
                        chunk_len = int(size_str, 16)
                    except ValueError:
                        break
                    if chunk_len <= 0:
                        self.rfile.readline()
                        break
                    chunks.append(self.rfile.read(chunk_len))
                    self.rfile.readline()
                raw_body = b"".join(chunks).decode("utf-8", errors="ignore")
            else:
                length = safe_int(self.headers.get("Content-Length", 0), 0)
                raw_body = self.rfile.read(length).decode("utf-8", errors="ignore") if length > 0 else ""
            try:
                parsed_body: Any = json.loads(raw_body) if raw_body.strip().startswith("{") else raw_body
            except json.JSONDecodeError:
                parsed_body = raw_body

            if path == "/hubcmd":
                if not isinstance(parsed_body, dict):
                    self._send_json(400, {"ok": False, "error": "invalid hubcmd json"})
                    return
                cmd_path = str(parsed_body.get("path") or "").strip()
                cmd_body = parsed_body.get("body")
                if cmd_path == "/switch_account":
                    target_mode = ""
                    if isinstance(cmd_body, dict):
                        target_mode = str(cmd_body.get("mode") or "")
                    elif isinstance(cmd_body, str):
                        s = cmd_body.strip()
                        if s.startswith("{"):
                            try:
                                target_mode = str(json.loads(s).get("mode") or "")
                            except json.JSONDecodeError:
                                target_mode = s
                        else:
                            target_mode = s
                    res = switch_account_mode(
                        core_holder,
                        target_mode,
                        acc_cfg=acc_cfg,
                        default_symbols=default_symbols,
                    )
                    self._send_json(200, res)
                    return
                res = dispatch_hub_command(
                    core,
                    cmd_path,
                    cmd_body,
                    target=parsed_body.get("target"),
                )
                self._send_json(200, res)
                return

            if path == "/switch_account":
                target_mode = ""
                if isinstance(parsed_body, dict):
                    target_mode = str(parsed_body.get("mode") or "")
                elif isinstance(parsed_body, str):
                    target_mode = parsed_body.strip()
                res = switch_account_mode(
                    core_holder,
                    target_mode,
                    acc_cfg=acc_cfg,
                    default_symbols=default_symbols,
                )
                self._send_json(200, res)
                return

            if path in (
                "/auction/start", "/auction/stop", "/auction/config",
                "/api/auction/start", "/api/auction/stop", "/api/auction/config",
                "/planup", "/plandown", "/toggle", "/params", "/trade",
                "/cancel_order", "/close_all", "/reverse", "/adv_create", "/adv_delete",
                "/sync_adv_strategies",
            ):
                res = dispatch_hub_command(core, path, parsed_body)
                self._send_json(200, res)
                return

            self._send_json(404, {"ok": False, "error": "not found"})

    srv = ThreadingHTTPServer((host, int(http_port)), HubHandler)
    t = threading.Thread(target=srv.serve_forever, daemon=True)
    t.start()
    return srv


async def run_server(
    mode_override: Optional[str] = None,
    ws_port_override: Optional[int] = None,
    http_port_override: Optional[int] = None,
) -> None:
    load_local_env()
    acc_cfg = resolve_account_config(mode_override)
    raw_symbols = os.getenv("TQ_SYMBOLS", ",".join(DEFAULT_SYMBOLS))
    default_symbols = [s.strip() for s in raw_symbols.split(",") if s.strip()]
    host = os.getenv("GATEWAY_HOST", "0.0.0.0")
    ws_port = ws_port_override or int(os.getenv("GATEWAY_PORT", "8765"))
    http_port = http_port_override or int(os.getenv("GATEWAY_HTTP_PORT", "8766"))
    gateway_token = os.getenv("GATEWAY_TOKEN", "").strip()

    core_holder: Dict[str, Optional[TqGatewayCore]] = {"core": None}
    if acc_cfg["username"] and acc_cfg["password"]:
        c = TqGatewayCore(
            username=acc_cfg["username"],
            password=acc_cfg["password"],
            init_balance=acc_cfg["init_balance"],
            symbols=default_symbols,
            mode=acc_cfg["mode"],
            broker_id=acc_cfg["broker_id"],
            broker_account=acc_cfg["broker_account"],
            broker_password=acc_cfg["broker_password"],
        )
        c.start()
        core_holder["core"] = c

    start_http_hub(
        core_holder,
        host,
        http_port,
        token=gateway_token,
        acc_cfg=acc_cfg,
        default_symbols=default_symbols,
    )
    print(f"[TqGateway] HTTP 云端 Hub 启动: http://{host}:{http_port}/hubstate (夜盘竞价看板: /wallet)", flush=True)

    clients: Set[Any] = set()

    async def handler(ws: Any) -> None:
        if gateway_token:
            req_path = getattr(getattr(ws, "request", None), "path", None) or getattr(ws, "path", "") or ""
            qtok = (parse_qs(urlparse(req_path).query).get("token") or [""])[0]
            if qtok != gateway_token:
                await ws.send(json.dumps({"type": "error", "error": "unauthorized token"}, ensure_ascii=False))
                await ws.close()
                return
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
                    u = str(msg.get("username") or acc_cfg["username"] or "").strip()
                    p = str(msg.get("password") or acc_cfg["password"] or "").strip()
                    syms = msg.get("symbols") or default_symbols
                    req_mode = str(msg.get("mode") or acc_cfg["mode"] or "sim").strip().lower()
                    b_id = str(msg.get("broker_id") or acc_cfg["broker_id"] or "").strip()
                    b_acc = str(msg.get("broker_account") or acc_cfg["broker_account"] or "").strip()
                    b_pwd = str(msg.get("broker_password") or acc_cfg["broker_password"] or "").strip()
                    if not u or not p:
                        await ws.send(json.dumps({"type": "error", "error": "天勤账号和密码不能为空"}, ensure_ascii=False))
                        continue
                    if core_holder["core"] is not None:
                        core_holder["core"].stop()
                    new_core = TqGatewayCore(
                        username=u,
                        password=p,
                        init_balance=acc_cfg["init_balance"],
                        symbols=list(syms),
                        mode=req_mode,
                        broker_id=b_id,
                        broker_account=b_acc,
                        broker_password=b_pwd,
                    )
                    new_core.start()
                    core_holder["core"] = new_core
                    await ws.send(json.dumps({"type": "status", "message": f"正在连接天勤 ({new_core.broker_label})..."}, ensure_ascii=False))
                elif msg.get("action") == "switch_account":
                    target_mode = str(msg.get("mode") or "kq").strip().lower()
                    res = switch_account_mode(
                        core_holder,
                        target_mode,
                        acc_cfg=acc_cfg,
                        default_symbols=default_symbols,
                    )
                    if res.get("ok"):
                        await ws.send(json.dumps({"type": "status", "message": f"已切换至 {res.get('broker_label')}"}, ensure_ascii=False))
                    else:
                        await ws.send(json.dumps({"type": "error", "error": res.get("error") or "切换账户失败"}, ensure_ascii=False))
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

    print(f"[TqGateway] WebSocket 网关启动: ws://{host}:{ws_port} (模式={acc_cfg['mode']})", flush=True)
    async with websockets.serve(
        handler,
        host,
        ws_port,
        ping_interval=30,
        ping_timeout=30,
        close_timeout=5,
    ):
        await broadcaster()


def run_self_check(mode_override: Optional[str] = None) -> int:
    load_local_env()
    acc = resolve_account_config(mode_override)
    dm = DynamicGridManager()
    na = NightAuctionManager(broker_label=f"{acc['broker_id']}/{acc['broker_account']}", mode=acc["mode"])
    snap_na = na.snapshot()
    print("=== TqGateway 实盘就绪自检 ===")
    print(f"账户模式: {acc['mode']} | 期货公司: {acc['broker_id'] or '-'} | 资金账号: {acc['broker_account'] or '-'} | 天勤账号已填: {bool(acc['username'] and acc['password'])}")
    print(f"默认行情合约: {DEFAULT_SYMBOLS}")
    print(f"动态网格策略数: {len(dm.strategies)}")
    for g in dm.strategies:
        print(f"  - {g.id}: {g.symbol} ({g.direction}) plan={g.plan_lots} step={g.grid_step_points}pt roll={g.roll_enable} rearr={g.rearrange_enable} autoSess={g.auto_session_enable}")
    print(f"夜盘竞价品种数: {len(snap_na['items'])} -> {[i['symbol'] for i in snap_na['items']]}")
    print(f"夜盘竞价窗口: 挂单 {snap_na['place_time']} -> 撤单 {snap_na['open_time']} -> {snap_na['deadline_sec']}s 止损清仓")
    return 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="QuantMobile TqGateway (WS + HTTP Hub)")
    ap.add_argument("--mode", choices=["live", "sim", "kq"], default=None, help="覆盖运行模式")
    ap.add_argument("--ws-port", type=int, default=None, help="WebSocket 端口 (默认 8765)")
    ap.add_argument("--http-port", type=int, default=None, help="HTTP Hub 端口 (默认 8766)")
    ap.add_argument("--check", action="store_true", help="离线自检配置与策略（不连盘口）")
    args = ap.parse_args()
    if args.check:
        raise SystemExit(run_self_check(args.mode))
    asyncio.run(run_server(args.mode, args.ws_port, args.http_port))
