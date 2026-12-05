class Instrument {
  final String symbol;
  final String name;
  final String exchange;
  final double tickSize;
  final double multiplier;
  final double marginRate;
  final double commissionPerLot;

  const Instrument({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.tickSize,
    required this.multiplier,
    required this.marginRate,
    required this.commissionPerLot,
  });

  factory Instrument.fromJson(Map<String, dynamic> j) => Instrument(
        symbol: j['symbol'] as String,
        name: j['name'] as String,
        exchange: j['exchange'] as String,
        tickSize: (j['tick_size'] as num).toDouble(),
        multiplier: (j['multiplier'] as num).toDouble(),
        marginRate: (j['margin_rate'] as num).toDouble(),
        commissionPerLot: (j['commission_per_lot'] as num).toDouble(),
      );
}

class PriceLevel {
  final double price;
  final int volume;

  const PriceLevel({required this.price, required this.volume});

  factory PriceLevel.fromJson(Map<String, dynamic> j) => PriceLevel(
        price: (j['price'] as num).toDouble(),
        volume: (j['volume'] as num).toInt(),
      );
}

class QuoteTick {
  final String symbol;
  final double lastPrice;
  final double preClose;
  final double open;
  final double high;
  final double low;
  final int volume;
  final double change;
  final double changePct;
  final List<PriceLevel> asks;
  final List<PriceLevel> bids;
  final int timestampMs;

  const QuoteTick({
    required this.symbol,
    required this.lastPrice,
    required this.preClose,
    required this.open,
    required this.high,
    required this.low,
    required this.volume,
    required this.change,
    required this.changePct,
    required this.asks,
    required this.bids,
    required this.timestampMs,
  });

  factory QuoteTick.fromJson(Map<String, dynamic> j) => QuoteTick(
        symbol: j['symbol'] as String,
        lastPrice: (j['last_price'] as num).toDouble(),
        preClose: (j['pre_close'] as num).toDouble(),
        open: (j['open'] as num).toDouble(),
        high: (j['high'] as num).toDouble(),
        low: (j['low'] as num).toDouble(),
        volume: (j['volume'] as num).toInt(),
        change: (j['change'] as num).toDouble(),
        changePct: (j['change_pct'] as num).toDouble(),
        asks: (j['asks'] as List).map((e) => PriceLevel.fromJson(e)).toList(),
        bids: (j['bids'] as List).map((e) => PriceLevel.fromJson(e)).toList(),
        timestampMs: (j['timestamp_ms'] as num).toInt(),
      );
}

class KlineBar {
  final int timestampMs;
  final double open;
  final double high;
  final double low;
  final double close;
  final int volume;

  const KlineBar({
    required this.timestampMs,
    required this.open,
    required this.high,
    required this.low,
    required this.close,
    required this.volume,
  });

  factory KlineBar.fromJson(Map<String, dynamic> j) => KlineBar(
        timestampMs: (j['timestamp_ms'] as num).toInt(),
        open: (j['open'] as num).toDouble(),
        high: (j['high'] as num).toDouble(),
        low: (j['low'] as num).toDouble(),
        close: (j['close'] as num).toDouble(),
        volume: (j['volume'] as num).toInt(),
      );
}

class OrderRecord {
  final String id;
  final String symbol;
  final String side; // Buy | Sell
  final String offset; // Open | Close
  final String priceMode; // Counterparty | Queue | Limit | Market
  final double price;
  final int volume;
  final int filledVolume;
  final double filledPrice;
  final String status; // Working | Filled | Cancelled | Rejected
  final String source;
  final String message;

  const OrderRecord({
    required this.id,
    required this.symbol,
    required this.side,
    required this.offset,
    required this.priceMode,
    required this.price,
    required this.volume,
    required this.filledVolume,
    required this.filledPrice,
    required this.status,
    required this.source,
    required this.message,
  });

  factory OrderRecord.fromJson(Map<String, dynamic> j) => OrderRecord(
        id: j['id'] as String,
        symbol: j['symbol'] as String,
        side: j['side'] as String,
        offset: j['offset'] as String,
        priceMode: j['price_mode'] as String,
        price: (j['price'] as num).toDouble(),
        volume: (j['volume'] as num).toInt(),
        filledVolume: (j['filled_volume'] as num).toInt(),
        filledPrice: (j['filled_price'] as num).toDouble(),
        status: j['status'] as String,
        source: j['source'] as String,
        message: j['message'] as String,
      );
}

class PositionRecord {
  final String symbol;
  final String direction; // Long | Short
  final int volume;
  final double avgPrice;
  final double lastPrice;
  final double unrealizedPnl;
  final double marginUsed;

  const PositionRecord({
    required this.symbol,
    required this.direction,
    required this.volume,
    required this.avgPrice,
    required this.lastPrice,
    required this.unrealizedPnl,
    required this.marginUsed,
  });

  factory PositionRecord.fromJson(Map<String, dynamic> j) => PositionRecord(
        symbol: j['symbol'] as String,
        direction: j['direction'] as String,
        volume: (j['volume'] as num).toInt(),
        avgPrice: (j['avg_price'] as num).toDouble(),
        lastPrice: (j['last_price'] as num).toDouble(),
        unrealizedPnl: (j['unrealized_pnl'] as num).toDouble(),
        marginUsed: (j['margin_used'] as num).toDouble(),
      );
}

class AccountSummary {
  final double initialBalance;
  final double balance;
  final double equity;
  final double available;
  final double marginUsed;
  final double unrealizedPnl;
  final double realizedPnl;
  final double commission;

  const AccountSummary({
    required this.initialBalance,
    required this.balance,
    required this.equity,
    required this.available,
    required this.marginUsed,
    required this.unrealizedPnl,
    required this.realizedPnl,
    required this.commission,
  });

  factory AccountSummary.fromJson(Map<String, dynamic> j) => AccountSummary(
        initialBalance: (j['initial_balance'] as num).toDouble(),
        balance: (j['balance'] as num).toDouble(),
        equity: (j['equity'] as num).toDouble(),
        available: (j['available'] as num).toDouble(),
        marginUsed: (j['margin_used'] as num).toDouble(),
        unrealizedPnl: (j['unrealized_pnl'] as num).toDouble(),
        realizedPnl: (j['realized_pnl'] as num).toDouble(),
        commission: (j['commission'] as num).toDouble(),
      );
}

class GridLevelState {
  final int index;
  final double price;
  final bool hasPosition;
  final String direction;
  final double entryPrice;

  const GridLevelState({
    required this.index,
    required this.price,
    required this.hasPosition,
    required this.direction,
    required this.entryPrice,
  });

  factory GridLevelState.fromJson(Map<String, dynamic> j) => GridLevelState(
        index: (j['index'] as num).toInt(),
        price: (j['price'] as num).toDouble(),
        hasPosition: j['has_position'] as bool,
        direction: j['direction'] as String,
        entryPrice: (j['entry_price'] as num).toDouble(),
      );
}

class GridStrategy {
  final String id;
  final String symbol;
  final String name;
  final double lowerPrice;
  final double upperPrice;
  final double basePrice;
  final int gridCount;
  final int lotPerGrid;
  final String mode; // LongOnly | ShortOnly | Neutral
  final String spacing; // Arithmetic | Geometric
  final bool active;
  final double? stopLossPrice;
  final double? takeProfitPrice;
  final List<GridLevelState> levels;
  final int completedTrades;
  final double realizedProfit;
  final String lastTriggerNote;

  const GridStrategy({
    required this.id,
    required this.symbol,
    required this.name,
    required this.lowerPrice,
    required this.upperPrice,
    required this.basePrice,
    required this.gridCount,
    required this.lotPerGrid,
    required this.mode,
    required this.spacing,
    required this.active,
    required this.stopLossPrice,
    required this.takeProfitPrice,
    required this.levels,
    required this.completedTrades,
    required this.realizedProfit,
    required this.lastTriggerNote,
  });

  factory GridStrategy.fromJson(Map<String, dynamic> j) => GridStrategy(
        id: j['id'] as String,
        symbol: j['symbol'] as String,
        name: j['name'] as String,
        lowerPrice: (j['lower_price'] as num).toDouble(),
        upperPrice: (j['upper_price'] as num).toDouble(),
        basePrice: (j['base_price'] as num).toDouble(),
        gridCount: (j['grid_count'] as num).toInt(),
        lotPerGrid: (j['lot_per_grid'] as num).toInt(),
        mode: j['mode'] as String,
        spacing: j['spacing'] as String,
        active: j['active'] as bool,
        stopLossPrice: (j['stop_loss_price'] as num?)?.toDouble(),
        takeProfitPrice: (j['take_profit_price'] as num?)?.toDouble(),
        levels:
            (j['levels'] as List).map((e) => GridLevelState.fromJson(e)).toList(),
        completedTrades: (j['completed_trades'] as num).toInt(),
        realizedProfit: (j['realized_profit'] as num).toDouble(),
        lastTriggerNote: j['last_trigger_note'] as String,
      );
}

class AdvancedGridEntry {
  final int id;
  final double entryPrice;
  final double targetClosePrice;
  final int volume;

  const AdvancedGridEntry({
    required this.id,
    required this.entryPrice,
    required this.targetClosePrice,
    required this.volume,
  });
}

/// Advanced dynamic chain grid modeled after LongP2705_pure.py:
/// supports auto-gear table (76->58 / 67->85), step widening (+1..+5 ticks),
/// hot plan_lots adjustment (-10/-1/+1/+10), and price floor/ceil guardrails.
class AdvancedGridStrategy {
  final String id;
  final String symbol;
  final String name;
  final String direction; // Long | Short
  final int planLots;
  final int lotsPerOrder;
  final int gridStepPoints;
  final int sellGap; // 多单参数 (fixed when gearEnable == false)
  final int buyGap; // 空单参数 (fixed when gearEnable == false)
  final bool gearEnable;
  final bool stepWidenEnable;
  final bool rollEnable; // 满套/低仓滚动移单（盈利池达标搬最浅套单）
  final int rollPoolPct; // 盈利池门槛比例 0~100%（0%=不用盈利直接搬，50%=攒够一半就搬）
  final bool rearrangeEnable; // 无成交重排（60秒无成交+上下8tick真空）
  final bool rearrangeFullEnable; // 是否允许满套对手价重排（默认false，可通过strategies.json热更新）
  final int noFillRearrangeSec; // 无成交重排超时秒数（默认60s）
  final bool autoSessionEnable; // 按期货交易时段自动停开（日盘09:00-15:00/夜盘21:00-23:00）
  final double? pxFloor;
  final double? pxCeil;
  final bool active;

  // Live runtime state
  final double nextOpenPrice;
  final int activeSellGap;
  final int activeBuyGap;
  final int effectiveStepTicks;
  final List<AdvancedGridEntry> entries;
  final int pairCount;
  final double realizedPoints;
  final double rollAccPts; // 滚动移单累积盈利池（点）
  final double rollNeedPts; // 当前移单所需门槛（点）
  final String rollSide; // '' | 'low' | 'high'
  final int rollCount; // 已完成移单次数
  final int rearrangeCount; // 已完成无成交重排次数
  final int lastFillMs; // 最近一次成交时间戳
  final int lastRearrangeMs; // 最近一次重排时间戳（60s 节流）
  final String lastEvent;

  const AdvancedGridStrategy({
    required this.id,
    required this.symbol,
    required this.name,
    required this.direction,
    required this.planLots,
    required this.lotsPerOrder,
    required this.gridStepPoints,
    required this.sellGap,
    required this.buyGap,
    required this.gearEnable,
    required this.stepWidenEnable,
    this.rollEnable = true,
    this.rollPoolPct = 100,
    this.rearrangeEnable = true,
    this.rearrangeFullEnable = false,
    this.noFillRearrangeSec = 60,
    this.autoSessionEnable = true,
    required this.pxFloor,
    required this.pxCeil,
    required this.active,
    required this.nextOpenPrice,
    required this.activeSellGap,
    required this.activeBuyGap,
    required this.effectiveStepTicks,
    required this.entries,
    required this.pairCount,
    required this.realizedPoints,
    this.rollAccPts = 0.0,
    this.rollNeedPts = 0.0,
    this.rollSide = '',
    this.rollCount = 0,
    this.rearrangeCount = 0,
    this.lastFillMs = 0,
    this.lastRearrangeMs = 0,
    required this.lastEvent,
  });

  int get heldLots => entries.fold(0, (s, e) => s + e.volume);

  String get gearLabel => '$activeSellGap/$activeBuyGap';

  AdvancedGridStrategy copyWith({
    String? name,
    String? symbol,
    String? direction,
    int? planLots,
    int? lotsPerOrder,
    int? gridStepPoints,
    int? sellGap,
    int? buyGap,
    bool? gearEnable,
    bool? stepWidenEnable,
    bool? rollEnable,
    int? rollPoolPct,
    bool? rearrangeEnable,
    bool? rearrangeFullEnable,
    int? noFillRearrangeSec,
    bool? autoSessionEnable,
    double? pxFloor,
    double? pxCeil,
    bool clearFloor = false,
    bool clearCeil = false,
    bool? active,
    double? nextOpenPrice,
    int? activeSellGap,
    int? activeBuyGap,
    int? effectiveStepTicks,
    List<AdvancedGridEntry>? entries,
    int? pairCount,
    double? realizedPoints,
    double? rollAccPts,
    double? rollNeedPts,
    String? rollSide,
    int? rollCount,
    int? rearrangeCount,
    int? lastFillMs,
    int? lastRearrangeMs,
    String? lastEvent,
  }) =>
      AdvancedGridStrategy(
        id: id,
        symbol: symbol ?? this.symbol,
        name: name ?? this.name,
        direction: direction ?? this.direction,
        planLots: planLots ?? this.planLots,
        lotsPerOrder: lotsPerOrder ?? this.lotsPerOrder,
        gridStepPoints: gridStepPoints ?? this.gridStepPoints,
        sellGap: sellGap ?? this.sellGap,
        buyGap: buyGap ?? this.buyGap,
        gearEnable: gearEnable ?? this.gearEnable,
        stepWidenEnable: stepWidenEnable ?? this.stepWidenEnable,
        rollEnable: rollEnable ?? this.rollEnable,
        rollPoolPct: rollPoolPct ?? this.rollPoolPct,
        rearrangeEnable: rearrangeEnable ?? this.rearrangeEnable,
        rearrangeFullEnable: rearrangeFullEnable ?? this.rearrangeFullEnable,
        noFillRearrangeSec: noFillRearrangeSec ?? this.noFillRearrangeSec,
        autoSessionEnable: autoSessionEnable ?? this.autoSessionEnable,
        pxFloor: clearFloor ? null : (pxFloor ?? this.pxFloor),
        pxCeil: clearCeil ? null : (pxCeil ?? this.pxCeil),
        active: active ?? this.active,
        nextOpenPrice: nextOpenPrice ?? this.nextOpenPrice,
        activeSellGap: activeSellGap ?? this.activeSellGap,
        activeBuyGap: activeBuyGap ?? this.activeBuyGap,
        effectiveStepTicks: effectiveStepTicks ?? this.effectiveStepTicks,
        entries: entries ?? this.entries,
        pairCount: pairCount ?? this.pairCount,
        realizedPoints: realizedPoints ?? this.realizedPoints,
        rollAccPts: rollAccPts ?? this.rollAccPts,
        rollNeedPts: rollNeedPts ?? this.rollNeedPts,
        rollSide: rollSide ?? this.rollSide,
        rollCount: rollCount ?? this.rollCount,
        rearrangeCount: rearrangeCount ?? this.rearrangeCount,
        lastFillMs: lastFillMs ?? this.lastFillMs,
        lastRearrangeMs: lastRearrangeMs ?? this.lastRearrangeMs,
        lastEvent: lastEvent ?? this.lastEvent,
      );
}

class EngineSnapshot {
  final List<Instrument> instruments;
  final List<QuoteTick> quotes;
  final Map<String, List<KlineBar>> klines;
  final AccountSummary account;
  final List<PositionRecord> positions;
  final List<OrderRecord> orders;
  final List<GridStrategy> grids;

  const EngineSnapshot({
    required this.instruments,
    required this.quotes,
    required this.klines,
    required this.account,
    required this.positions,
    required this.orders,
    required this.grids,
  });

  factory EngineSnapshot.fromJson(Map<String, dynamic> j) {
    final rawKlines = j['klines'] as Map<String, dynamic>;
    final parsedKlines = <String, List<KlineBar>>{};
    rawKlines.forEach((k, v) {
      parsedKlines[k] = (v as List).map((e) => KlineBar.fromJson(e)).toList();
    });

    return EngineSnapshot(
      instruments:
          (j['instruments'] as List).map((e) => Instrument.fromJson(e)).toList(),
      quotes: (j['quotes'] as List).map((e) => QuoteTick.fromJson(e)).toList(),
      klines: parsedKlines,
      account: AccountSummary.fromJson(j['account'] as Map<String, dynamic>),
      positions:
          (j['positions'] as List).map((e) => PositionRecord.fromJson(e)).toList(),
      orders: (j['orders'] as List).map((e) => OrderRecord.fromJson(e)).toList(),
      grids: (j['grids'] as List).map((e) => GridStrategy.fromJson(e)).toList(),
    );
  }
}
