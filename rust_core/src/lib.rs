pub mod engine;
pub mod ffi;
pub mod grid;
pub mod market_sim;
pub mod models;

#[cfg(test)]
mod tests {
    use crate::engine::PaperTradingEngine;
    use crate::models::{
        GridCreateRequest, GridMode, GridSpacing, OffsetFlag, OrderRequest, OrderSide, OrderStatus,
        PositionDirection, PriceMode,
    };

    #[test]
    fn quick_order_open_and_close_updates_position_and_account() {
        let mut engine = PaperTradingEngine::new(500_000.0, 42);
        let ord = engine
            .place_order(OrderRequest {
                symbol: "rb2605".to_string(),
                side: OrderSide::Buy,
                offset: OffsetFlag::Open,
                price_mode: PriceMode::Counterparty,
                limit_price: None,
                volume: 2,
                source: Some("manual".to_string()),
            })
            .expect("order should succeed");

        assert_eq!(ord.status, OrderStatus::Filled);
        let snap = engine.snapshot();
        assert_eq!(snap.positions.len(), 1);
        assert_eq!(snap.positions[0].direction, PositionDirection::Long);
        assert_eq!(snap.positions[0].volume, 2);

        let closed = engine.close_all_positions(Some("rb2605"));
        assert_eq!(closed.len(), 1);
        assert!(engine.snapshot().positions.is_empty());
    }

    #[test]
    fn grid_strategy_triggers_orders_over_simulated_ticks() {
        let mut engine = PaperTradingEngine::new(500_000.0, 2026);
        let quote = engine
            .snapshot()
            .quotes
            .into_iter()
            .find(|q| q.symbol == "rb2605")
            .unwrap();

        let grid = engine
            .create_grid(GridCreateRequest {
                symbol: "rb2605".to_string(),
                name: "螺纹钢震荡网格".to_string(),
                lower_price: quote.last_price - 20.0,
                upper_price: quote.last_price + 20.0,
                grid_count: 8,
                lot_per_grid: 1,
                mode: GridMode::Neutral,
                spacing: GridSpacing::Arithmetic,
                stop_loss_price: None,
                take_profit_price: None,
            })
            .expect("grid should be created");

        assert_eq!(grid.levels.len(), 9);

        for _ in 0..120 {
            engine.step_tick();
        }

        let snap = engine.snapshot();
        assert!(!snap.orders.is_empty(), "grid should trigger simulated orders");
    }
}
