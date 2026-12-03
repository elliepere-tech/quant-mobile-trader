use crate::models::{
    round_to_tick, GridCreateRequest, GridLevelState, GridMode, GridSpacing, GridStrategy,
    Instrument, OffsetFlag, OrderRequest, OrderSide, PositionDirection, PriceMode,
};

pub fn build_grid_strategy(
    id: String,
    req: &GridCreateRequest,
    inst: &Instrument,
    base_price: f64,
) -> Result<GridStrategy, String> {
    if req.lower_price <= 0.0 || req.upper_price <= req.lower_price {
        return Err("网格区间无效：上限必须大于下限且大于0".to_string());
    }
    if req.grid_count < 2 || req.grid_count > 50 {
        return Err("网格数量需在 2 到 50 之间".to_string());
    }
    if req.lot_per_grid == 0 {
        return Err("每格手数必须大于 0".to_string());
    }

    let mut levels = Vec::with_capacity(req.grid_count + 1);
    for i in 0..=req.grid_count {
        let ratio = (i as f64) / (req.grid_count as f64);
        let raw_price = match req.spacing {
            GridSpacing::Arithmetic => req.lower_price + (req.upper_price - req.lower_price) * ratio,
            GridSpacing::Geometric => {
                req.lower_price * (req.upper_price / req.lower_price).powf(ratio)
            }
        };
        let price = round_to_tick(raw_price, inst.tick_size);

        let direction = match req.mode {
            GridMode::LongOnly => PositionDirection::Long,
            GridMode::ShortOnly => PositionDirection::Short,
            GridMode::Neutral => {
                if price <= base_price {
                    PositionDirection::Long
                } else {
                    PositionDirection::Short
                }
            }
        };

        levels.push(GridLevelState {
            index: i,
            price,
            has_position: false,
            direction,
            entry_price: 0.0,
        });
    }

    Ok(GridStrategy {
        id,
        symbol: req.symbol.clone(),
        name: if req.name.trim().is_empty() {
            format!("{} 网格", req.symbol)
        } else {
            req.name.clone()
        },
        lower_price: round_to_tick(req.lower_price, inst.tick_size),
        upper_price: round_to_tick(req.upper_price, inst.tick_size),
        base_price,
        grid_count: req.grid_count,
        lot_per_grid: req.lot_per_grid,
        mode: req.mode,
        spacing: req.spacing,
        active: true,
        stop_loss_price: req.stop_loss_price.map(|p| round_to_tick(p, inst.tick_size)),
        take_profit_price: req.take_profit_price.map(|p| round_to_tick(p, inst.tick_size)),
        levels,
        completed_trades: 0,
        realized_profit: 0.0,
        last_trigger_note: format!("已启动，基准价 {:.2}", base_price),
    })
}

/// Evaluates a single grid strategy against the latest price and emits paper orders.
pub fn evaluate_grid_tick(
    grid: &mut GridStrategy,
    last_price: f64,
    inst: &Instrument,
) -> Vec<OrderRequest> {
    if !grid.active || grid.levels.len() < 2 {
        return Vec::new();
    }

    // Check stop-loss / take-profit guardrails
    if let Some(sl) = grid.stop_loss_price {
        let hit = match grid.mode {
            GridMode::ShortOnly => last_price >= sl,
            GridMode::LongOnly | GridMode::Neutral => last_price <= sl,
        };
        if hit {
            grid.active = false;
            grid.last_trigger_note = format!("触发止损线 {:.2}，已自动暂停", sl);
            return Vec::new();
        }
    }
    if let Some(tp) = grid.take_profit_price {
        let hit = match grid.mode {
            GridMode::ShortOnly => last_price <= tp,
            GridMode::LongOnly | GridMode::Neutral => last_price >= tp,
        };
        if hit {
            grid.active = false;
            grid.last_trigger_note = format!("触发止盈线 {:.2}，已自动暂停", tp);
            return Vec::new();
        }
    }

    let mut orders = Vec::new();
    let level_count = grid.levels.len();
    let prices: Vec<f64> = grid.levels.iter().map(|l| l.price).collect();
    let source = format!("grid:{}", grid.id);

    for i in 0..level_count {
        let level_price = prices[i];
        let direction = grid.levels[i].direction;

        match direction {
            PositionDirection::Long => {
                // Buy to open when price touches or drops below this level (not top boundary)
                if !grid.levels[i].has_position && i + 1 < level_count && last_price <= level_price {
                    grid.levels[i].has_position = true;
                    grid.levels[i].entry_price = last_price;
                    grid.last_trigger_note =
                        format!("格#{} 触发买开 @ {:.2} ({}手)", i + 1, last_price, grid.lot_per_grid);
                    orders.push(OrderRequest {
                        symbol: grid.symbol.clone(),
                        side: OrderSide::Buy,
                        offset: OffsetFlag::Open,
                        price_mode: PriceMode::Counterparty,
                        limit_price: Some(last_price),
                        volume: grid.lot_per_grid,
                        source: Some(source.clone()),
                    });
                } else if grid.levels[i].has_position && i + 1 < level_count {
                    // Take profit when price reaches the next upper grid line
                    let target_sell = prices[i + 1];
                    if last_price >= target_sell {
                        let entry = grid.levels[i].entry_price;
                        let pnl = (last_price - entry) * inst.multiplier * (grid.lot_per_grid as f64)
                            - inst.commission_per_lot * 2.0 * (grid.lot_per_grid as f64);
                        grid.levels[i].has_position = false;
                        grid.levels[i].entry_price = 0.0;
                        grid.completed_trades += 1;
                        grid.realized_profit += pnl;
                        grid.last_trigger_note = format!(
                            "格#{} 触发卖平 @ {:.2}，套利 {:+.1}",
                            i + 1,
                            last_price,
                            pnl
                        );
                        orders.push(OrderRequest {
                            symbol: grid.symbol.clone(),
                            side: OrderSide::Sell,
                            offset: OffsetFlag::Close,
                            price_mode: PriceMode::Counterparty,
                            limit_price: Some(last_price),
                            volume: grid.lot_per_grid,
                            source: Some(source.clone()),
                        });
                    }
                }
            }
            PositionDirection::Short => {
                // Sell to open when price touches or rises above this level (not bottom boundary)
                if !grid.levels[i].has_position && i > 0 && last_price >= level_price {
                    grid.levels[i].has_position = true;
                    grid.levels[i].entry_price = last_price;
                    grid.last_trigger_note =
                        format!("格#{} 触发卖开 @ {:.2} ({}手)", i + 1, last_price, grid.lot_per_grid);
                    orders.push(OrderRequest {
                        symbol: grid.symbol.clone(),
                        side: OrderSide::Sell,
                        offset: OffsetFlag::Open,
                        price_mode: PriceMode::Counterparty,
                        limit_price: Some(last_price),
                        volume: grid.lot_per_grid,
                        source: Some(source.clone()),
                    });
                } else if grid.levels[i].has_position && i > 0 {
                    // Cover short when price drops to the next lower grid line
                    let target_buy = prices[i - 1];
                    if last_price <= target_buy {
                        let entry = grid.levels[i].entry_price;
                        let pnl = (entry - last_price) * inst.multiplier * (grid.lot_per_grid as f64)
                            - inst.commission_per_lot * 2.0 * (grid.lot_per_grid as f64);
                        grid.levels[i].has_position = false;
                        grid.levels[i].entry_price = 0.0;
                        grid.completed_trades += 1;
                        grid.realized_profit += pnl;
                        grid.last_trigger_note = format!(
                            "格#{} 触发买平 @ {:.2}，套利 {:+.1}",
                            i + 1,
                            last_price,
                            pnl
                        );
                        orders.push(OrderRequest {
                            symbol: grid.symbol.clone(),
                            side: OrderSide::Buy,
                            offset: OffsetFlag::Close,
                            price_mode: PriceMode::Counterparty,
                            limit_price: Some(last_price),
                            volume: grid.lot_per_grid,
                            source: Some(source.clone()),
                        });
                    }
                }
            }
        }
    }

    orders
}
