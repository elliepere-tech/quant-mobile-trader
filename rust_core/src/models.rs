use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Instrument {
    pub symbol: String,
    pub name: String,
    pub exchange: String,
    pub tick_size: f64,
    pub multiplier: f64,
    pub margin_rate: f64,
    pub commission_per_lot: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PriceLevel {
    pub price: f64,
    pub volume: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct QuoteTick {
    pub symbol: String,
    pub last_price: f64,
    pub pre_close: f64,
    pub open: f64,
    pub high: f64,
    pub low: f64,
    pub volume: u64,
    pub change: f64,
    pub change_pct: f64,
    pub asks: Vec<PriceLevel>, // 卖一到卖五 (ascending)
    pub bids: Vec<PriceLevel>, // 买一到买五 (descending)
    pub timestamp_ms: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct KlineBar {
    pub timestamp_ms: u64,
    pub open: f64,
    pub high: f64,
    pub low: f64,
    pub close: f64,
    pub volume: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum OrderSide {
    Buy,
    Sell,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum OffsetFlag {
    Open,
    Close,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum PriceMode {
    Counterparty, // 对手价
    Queue,        // 排队价
    Limit,        // 限价
    Market,       // 市价
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum OrderStatus {
    Working,
    Filled,
    Cancelled,
    Rejected,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct OrderRequest {
    pub symbol: String,
    pub side: OrderSide,
    pub offset: OffsetFlag,
    pub price_mode: PriceMode,
    pub limit_price: Option<f64>,
    pub volume: u32,
    pub source: Option<String>, // e.g. "manual", "grid:<id>"
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Order {
    pub id: String,
    pub symbol: String,
    pub side: OrderSide,
    pub offset: OffsetFlag,
    pub price_mode: PriceMode,
    pub price: f64,
    pub volume: u32,
    pub filled_volume: u32,
    pub filled_price: f64,
    pub status: OrderStatus,
    pub source: String,
    pub message: String,
    pub created_at_ms: u64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum PositionDirection {
    Long,
    Short,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Position {
    pub symbol: String,
    pub direction: PositionDirection,
    pub volume: u32,
    pub avg_price: f64,
    pub last_price: f64,
    pub unrealized_pnl: f64,
    pub margin_used: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AccountSummary {
    pub initial_balance: f64,
    pub balance: f64,         // 静态权益 + 平仓盈亏 - 手续费
    pub equity: f64,          // 动态权益
    pub available: f64,       // 可用资金
    pub margin_used: f64,     // 占用保证金
    pub unrealized_pnl: f64,  // 持仓浮盈
    pub realized_pnl: f64,    // 平仓盈亏
    pub commission: f64,      // 累计手续费
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum GridMode {
    LongOnly,  // 做多网格：下跌买入开多，上涨卖出平多
    ShortOnly, // 做空网格：上涨卖出开空，下跌买入平空
    Neutral,   // 中性网格：基准价下方做多，上方做空
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum GridSpacing {
    Arithmetic, // 等差网格
    Geometric,  // 等比网格
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GridCreateRequest {
    pub symbol: String,
    pub name: String,
    pub lower_price: f64,
    pub upper_price: f64,
    pub grid_count: usize,
    pub lot_per_grid: u32,
    pub mode: GridMode,
    pub spacing: GridSpacing,
    pub stop_loss_price: Option<f64>,
    pub take_profit_price: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GridLevelState {
    pub index: usize,
    pub price: f64,
    pub has_position: bool,
    pub direction: PositionDirection,
    pub entry_price: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GridStrategy {
    pub id: String,
    pub symbol: String,
    pub name: String,
    pub lower_price: f64,
    pub upper_price: f64,
    pub base_price: f64,
    pub grid_count: usize,
    pub lot_per_grid: u32,
    pub mode: GridMode,
    pub spacing: GridSpacing,
    pub active: bool,
    pub stop_loss_price: Option<f64>,
    pub take_profit_price: Option<f64>,
    pub levels: Vec<GridLevelState>,
    pub completed_trades: u32,
    pub realized_profit: f64,
    pub last_trigger_note: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct EngineSnapshot {
    pub instruments: Vec<Instrument>,
    pub quotes: Vec<QuoteTick>,
    pub klines: std::collections::HashMap<String, Vec<KlineBar>>,
    pub account: AccountSummary,
    pub positions: Vec<Position>,
    pub orders: Vec<Order>,
    pub grids: Vec<GridStrategy>,
}

pub fn round_to_tick(price: f64, tick_size: f64) -> f64 {
    if tick_size <= 0.0 {
        return price;
    }
    let steps = (price / tick_size).round();
    let rounded = steps * tick_size;
    // Avoid floating point noise like 3520.0000000000005
    (rounded * 1_000_000.0).round() / 1_000_000.0
}
