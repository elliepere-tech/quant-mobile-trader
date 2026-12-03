use std::collections::HashMap;

use crate::grid::{build_grid_strategy, evaluate_grid_tick};
use crate::market_sim::MarketSimulator;
use crate::models::{
    round_to_tick, AccountSummary, EngineSnapshot, GridCreateRequest, GridStrategy, Instrument,
    OffsetFlag, Order, OrderRequest, OrderSide, OrderStatus, Position, PositionDirection,
    PriceMode,
};

pub struct PaperTradingEngine {
    market: MarketSimulator,
    initial_balance: f64,
    balance: f64,
    realized_pnl: f64,
    commission: f64,
    positions: HashMap<(String, PositionDirection), Position>,
    orders: Vec<Order>,
    grids: Vec<GridStrategy>,
    next_order_seq: u64,
    next_grid_seq: u64,
}

impl PaperTradingEngine {
    pub fn new(initial_balance: f64, seed: u64) -> Self {
        Self {
            market: MarketSimulator::new(seed),
            initial_balance,
            balance: initial_balance,
            realized_pnl: 0.0,
            commission: 0.0,
            positions: HashMap::new(),
            orders: Vec::new(),
            grids: Vec::new(),
            next_order_seq: 1,
            next_grid_seq: 1,
        }
    }

    pub fn step_tick(&mut self) -> EngineSnapshot {
        let quotes = self.market.step();

        // 1. Match working limit/queue orders against new ticks
        self.match_working_orders();

        // 2. Evaluate active grid strategies
        let mut grid_orders = Vec::new();
        for quote in &quotes {
            if let Some(inst) = self.market.instrument(&quote.symbol).cloned() {
                for grid in &mut self.grids {
                    if grid.symbol == quote.symbol && grid.active {
                        let triggered = evaluate_grid_tick(grid, quote.last_price, &inst);
                        grid_orders.extend(triggered);
                    }
                }
            }
        }
        for req in grid_orders {
            let _ = self.place_order(req);
        }

        // 3. Recompute position mark-to-market PnL
        self.recalculate_positions();

        self.snapshot()
    }

    pub fn place_order(&mut self, req: OrderRequest) -> Result<Order, String> {
        if req.volume == 0 {
            return Err("下单手数必须大于 0".to_string());
        }

        let inst = self
            .market
            .instrument(&req.symbol)
            .cloned()
            .ok_or_else(|| format!("未知合约: {}", req.symbol))?;
        let quote = self
            .market
            .quote(&req.symbol)
            .cloned()
            .ok_or_else(|| format!("暂无行情: {}", req.symbol))?;

        let ask1 = quote.asks.first().map(|l| l.price).unwrap_or(quote.last_price);
        let bid1 = quote.bids.first().map(|l| l.price).unwrap_or(quote.last_price);

        let order_price = match req.price_mode {
            PriceMode::Counterparty | PriceMode::Market => match req.side {
                OrderSide::Buy => ask1,
                OrderSide::Sell => bid1,
            },
            PriceMode::Queue => match req.side {
                OrderSide::Buy => bid1,
                OrderSide::Sell => ask1,
            },
            PriceMode::Limit => {
                let p = req.limit_price.ok_or_else(|| "限价单必须指定价格".to_string())?;
                round_to_tick(p, inst.tick_size)
            }
        };

        let id = format!("ORD{:06}", self.next_order_seq);
        self.next_order_seq += 1;

        let mut order = Order {
            id,
            symbol: req.symbol.clone(),
            side: req.side,
            offset: req.offset,
            price_mode: req.price_mode,
            price: order_price,
            volume: req.volume,
            filled_volume: 0,
            filled_price: 0.0,
            status: OrderStatus::Working,
            source: req.source.unwrap_or_else(|| "manual".to_string()),
            message: "已报".to_string(),
            created_at_ms: self.market.now_ms(),
        };

        // Pre-trade checks
        if order.offset == OffsetFlag::Close {
            let close_dir = match order.side {
                OrderSide::Sell => PositionDirection::Long,
                OrderSide::Buy => PositionDirection::Short,
            };
            let held = self
                .positions
                .get(&(order.symbol.clone(), close_dir))
                .map(|p| p.volume)
                .unwrap_or(0);
            if held < order.volume {
                order.status = OrderStatus::Rejected;
                order.message = format!("可平持仓不足 (当前 {} 手)", held);
                self.push_order(order.clone());
                return Ok(order);
            }
        } else {
            let required_margin =
                order_price * inst.multiplier * (order.volume as f64) * inst.margin_rate;
            let acct = self.account_summary();
            if acct.available < required_margin {
                order.status = OrderStatus::Rejected;
                order.message = format!(
                    "可用资金不足 (需保证金 {:.0}，可用 {:.0})",
                    required_margin, acct.available
                );
                self.push_order(order.clone());
                return Ok(order);
            }
        }

        // Immediate fill check
        let can_fill_now = match order.price_mode {
            PriceMode::Counterparty | PriceMode::Market => true,
            PriceMode::Queue | PriceMode::Limit => match order.side {
                OrderSide::Buy => order.price >= ask1,
                OrderSide::Sell => order.price <= bid1,
            },
        };

        if can_fill_now {
            let fill_price = match order.side {
                OrderSide::Buy => ask1.min(order.price).max(quote.last_price),
                OrderSide::Sell => bid1.max(order.price).min(quote.last_price),
            };
            self.execute_fill(&mut order, round_to_tick(fill_price, inst.tick_size), &inst);
        }

        self.push_order(order.clone());
        self.recalculate_positions();
        Ok(order)
    }

    pub fn cancel_order(&mut self, order_id: &str) -> Result<(), String> {
        let order = self
            .orders
            .iter_mut()
            .find(|o| o.id == order_id)
            .ok_or_else(|| format!("未找到委托 {}", order_id))?;
        if order.status != OrderStatus::Working {
            return Err("该委托非挂单状态，无法撤单".to_string());
        }
        order.status = OrderStatus::Cancelled;
        order.message = "已撤单".to_string();
        Ok(())
    }

    /// InfiniTrader-style reverse (反手): close existing position and open equal volume in opposite direction.
    pub fn reverse_position(
        &mut self,
        symbol: &str,
        direction: PositionDirection,
    ) -> Result<Vec<Order>, String> {
        let pos = self
            .positions
            .get(&(symbol.to_string(), direction))
            .cloned()
            .ok_or_else(|| "当前无对应持仓可反手".to_string())?;
        if pos.volume == 0 {
            return Err("当前无对应持仓可反手".to_string());
        }

        let (close_side, open_side) = match direction {
            PositionDirection::Long => (OrderSide::Sell, OrderSide::Sell),
            PositionDirection::Short => (OrderSide::Buy, OrderSide::Buy),
        };

        let close_ord = self.place_order(OrderRequest {
            symbol: symbol.to_string(),
            side: close_side,
            offset: OffsetFlag::Close,
            price_mode: PriceMode::Counterparty,
            limit_price: None,
            volume: pos.volume,
            source: Some("reverse_close".to_string()),
        })?;

        let open_ord = self.place_order(OrderRequest {
            symbol: symbol.to_string(),
            side: open_side,
            offset: OffsetFlag::Open,
            price_mode: PriceMode::Counterparty,
            limit_price: None,
            volume: pos.volume,
            source: Some("reverse_open".to_string()),
        })?;

        Ok(vec![close_ord, open_ord])
    }

    /// Close all open positions at counterparty price (一键全平).
    pub fn close_all_positions(&mut self, symbol_filter: Option<&str>) -> Vec<Order> {
        let targets: Vec<Position> = self
            .positions
            .values()
            .filter(|p| p.volume > 0 && symbol_filter.map(|s| s == p.symbol).unwrap_or(true))
            .cloned()
            .collect();

        let mut results = Vec::new();
        for pos in targets {
            let side = match pos.direction {
                PositionDirection::Long => OrderSide::Sell,
                PositionDirection::Short => OrderSide::Buy,
            };
            if let Ok(ord) = self.place_order(OrderRequest {
                symbol: pos.symbol,
                side,
                offset: OffsetFlag::Close,
                price_mode: PriceMode::Counterparty,
                limit_price: None,
                volume: pos.volume,
                source: Some("close_all".to_string()),
            }) {
                results.push(ord);
            }
        }
        results
    }

    pub fn create_grid(&mut self, req: GridCreateRequest) -> Result<GridStrategy, String> {
        let inst = self
            .market
            .instrument(&req.symbol)
            .cloned()
            .ok_or_else(|| format!("未知合约: {}", req.symbol))?;
        let quote = self
            .market
            .quote(&req.symbol)
            .cloned()
            .ok_or_else(|| format!("暂无行情: {}", req.symbol))?;

        let id = format!("GRID{:03}", self.next_grid_seq);
        self.next_grid_seq += 1;

        let grid = build_grid_strategy(id, &req, &inst, quote.last_price)?;
        self.grids.push(grid.clone());
        Ok(grid)
    }

    pub fn toggle_grid(&mut self, grid_id: &str) -> Result<bool, String> {
        let grid = self
            .grids
            .iter_mut()
            .find(|g| g.id == grid_id)
            .ok_or_else(|| format!("未找到网格 {}", grid_id))?;
        grid.active = !grid.active;
        grid.last_trigger_note = if grid.active {
            "手动恢复运行".to_string()
        } else {
            "手动暂停".to_string()
        };
        Ok(grid.active)
    }

    pub fn delete_grid(&mut self, grid_id: &str) -> Result<(), String> {
        let before = self.grids.len();
        self.grids.retain(|g| g.id != grid_id);
        if self.grids.len() == before {
            return Err(format!("未找到网格 {}", grid_id));
        }
        Ok(())
    }

    fn match_working_orders(&mut self) {
        let mut to_fill: Vec<(usize, f64, Instrument)> = Vec::new();

        for (idx, order) in self.orders.iter().enumerate() {
            if order.status != OrderStatus::Working {
                continue;
            }
            let (Some(quote), Some(inst)) = (
                self.market.quote(&order.symbol),
                self.market.instrument(&order.symbol),
            ) else {
                continue;
            };

            let ask1 = quote.asks.first().map(|l| l.price).unwrap_or(quote.last_price);
            let bid1 = quote.bids.first().map(|l| l.price).unwrap_or(quote.last_price);

            let matched = match order.side {
                OrderSide::Buy => order.price >= ask1 || quote.last_price <= order.price,
                OrderSide::Sell => order.price <= bid1 || quote.last_price >= order.price,
            };

            if matched {
                to_fill.push((idx, order.price, inst.clone()));
            }
        }

        for (idx, fill_price, inst) in to_fill {
            let mut order = self.orders[idx].clone();
            self.execute_fill(&mut order, fill_price, &inst);
            self.orders[idx] = order;
        }
    }

    fn execute_fill(&mut self, order: &mut Order, fill_price: f64, inst: &Instrument) {
        let fee = inst.commission_per_lot * (order.volume as f64);
        self.commission += fee;
        self.balance -= fee;

        match order.offset {
            OffsetFlag::Open => {
                let dir = match order.side {
                    OrderSide::Buy => PositionDirection::Long,
                    OrderSide::Sell => PositionDirection::Short,
                };
                let key = (order.symbol.clone(), dir);
                let entry = self.positions.entry(key).or_insert(Position {
                    symbol: order.symbol.clone(),
                    direction: dir,
                    volume: 0,
                    avg_price: 0.0,
                    last_price: fill_price,
                    unrealized_pnl: 0.0,
                    margin_used: 0.0,
                });
                let total_cost =
                    entry.avg_price * (entry.volume as f64) + fill_price * (order.volume as f64);
                entry.volume += order.volume;
                entry.avg_price = total_cost / (entry.volume as f64);
            }
            OffsetFlag::Close => {
                let dir = match order.side {
                    OrderSide::Sell => PositionDirection::Long,
                    OrderSide::Buy => PositionDirection::Short,
                };
                let key = (order.symbol.clone(), dir);
                if let Some(pos) = self.positions.get_mut(&key) {
                    let close_vol = order.volume.min(pos.volume);
                    let pnl = match dir {
                        PositionDirection::Long => {
                            (fill_price - pos.avg_price) * inst.multiplier * (close_vol as f64)
                        }
                        PositionDirection::Short => {
                            (pos.avg_price - fill_price) * inst.multiplier * (close_vol as f64)
                        }
                    };
                    self.realized_pnl += pnl;
                    self.balance += pnl;
                    pos.volume -= close_vol;
                    if pos.volume == 0 {
                        self.positions.remove(&key);
                    }
                }
            }
        }

        order.filled_volume = order.volume;
        order.filled_price = fill_price;
        order.status = OrderStatus::Filled;
        order.message = format!("全部成交 @ {:.2}", fill_price);
    }

    fn recalculate_positions(&mut self) {
        for pos in self.positions.values_mut() {
            if let (Some(quote), Some(inst)) = (
                self.market.quote(&pos.symbol),
                self.market.instrument(&pos.symbol),
            ) {
                pos.last_price = quote.last_price;
                pos.unrealized_pnl = match pos.direction {
                    PositionDirection::Long => {
                        (quote.last_price - pos.avg_price) * inst.multiplier * (pos.volume as f64)
                    }
                    PositionDirection::Short => {
                        (pos.avg_price - quote.last_price) * inst.multiplier * (pos.volume as f64)
                    }
                };
                pos.margin_used =
                    quote.last_price * inst.multiplier * (pos.volume as f64) * inst.margin_rate;
            }
        }
    }

    pub fn account_summary(&self) -> AccountSummary {
        let unrealized_pnl: f64 = self.positions.values().map(|p| p.unrealized_pnl).sum();
        let margin_used: f64 = self.positions.values().map(|p| p.margin_used).sum();
        let equity = self.balance + unrealized_pnl;
        let available = (equity - margin_used).max(0.0);

        AccountSummary {
            initial_balance: self.initial_balance,
            balance: self.balance,
            equity,
            available,
            margin_used,
            unrealized_pnl,
            realized_pnl: self.realized_pnl,
            commission: self.commission,
        }
    }

    fn push_order(&mut self, order: Order) {
        self.orders.insert(0, order);
        if self.orders.len() > 200 {
            self.orders.truncate(200);
        }
    }

    pub fn snapshot(&self) -> EngineSnapshot {
        let mut positions: Vec<Position> = self.positions.values().cloned().collect();
        positions.sort_by(|a, b| a.symbol.cmp(&b.symbol));

        EngineSnapshot {
            instruments: self.market.instruments().to_vec(),
            quotes: self.market.all_quotes(),
            klines: self.market.all_klines(),
            account: self.account_summary(),
            positions,
            orders: self.orders.clone(),
            grids: self.grids.clone(),
        }
    }
}
