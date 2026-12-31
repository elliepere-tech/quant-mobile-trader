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

  factory AdvancedGridEntry.fromJson(Map<String, dynamic> j) => AdvancedGridEntry(
        id: (j['id'] as num?)?.toInt() ?? 0,
        entryPrice: (j['entry_price'] as num? ?? j['entryPrice'] as num?)?.toDouble() ?? 0.0,
        targetClosePrice: (j['target_close_price'] as num? ?? j['targetClosePrice'] as num?)?.toDouble() ?? 0.0,
        volume: (j['volume'] as num?)?.toInt() ?? 1,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'entry_price': entryPrice,
        'target_close_price': targetClosePrice,
        'volume': volume,
      };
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
  final int rollDepositPct; // 盈利入池比例 0~100%（只拿多少%已实现盈利进移单池）
  final bool rearrangeEnable; // 无成交重排（60秒无成交+上下8tick真空）
  final bool rearrangeFullEnable; // 是否允许满套对手价重排（默认false，可通过strategies.json热更新）
  final int noFillRearrangeSec; // 无成交重排超时秒数（默认60s）
  final bool autoSessionEnable; // 按期货交易时段自动停开（日盘09:00-15:00/夜盘21:00-23:00）
  final bool keepActiveAfterClose; // 全天候收盘不停机（14:59撤单待机、21:01/09:01自动恢复）
  final bool overboughtGuardEnable; // 15m RSI6>=78 短线超买冻结追高（<=65解除）
  final bool overboughtPaused;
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
  final int? flowHoldRemSec;
  final String optSymbol;
  final int optLots;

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
    this.rollDepositPct = 100,
    this.rearrangeEnable = true,
    this.rearrangeFullEnable = false,
    this.noFillRearrangeSec = 60,
    this.autoSessionEnable = true,
    this.keepActiveAfterClose = false,
    this.overboughtGuardEnable = true,
    this.overboughtPaused = false,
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
    this.flowHoldRemSec,
    this.optSymbol = '',
    this.optLots = 0,
  });

  int get heldLots => entries.fold(0, (s, e) => s + e.volume);

  String get gearLabel => '$activeSellGap/$activeBuyGap';

  factory AdvancedGridStrategy.fromJson(Map<String, dynamic> j) {
    final dir = '${j['direction']}'.toLowerCase() == 'short' ? 'Short' : 'Long';
    final rawEntries = j['entries'] as List? ?? const [];
    return AdvancedGridStrategy(
      id: '${j['id'] ?? ''}',
      symbol: '${j['symbol'] ?? 'DCE.p2705'}',
      name: '${j['name'] ?? ''}',
      direction: dir,
      planLots: (j['plan_lots'] as num? ?? j['planLots'] as num?)?.toInt() ?? 100,
      lotsPerOrder: (j['lots_per_order'] as num? ?? j['lotsPerOrder'] as num?)?.toInt() ?? 1,
      gridStepPoints: (j['grid_step_points'] as num? ?? j['gridStepPoints'] as num?)?.toInt() ?? 4,
      sellGap: (j['sell_gap'] as num? ?? j['sellGap'] as num?)?.toInt() ?? 7,
      buyGap: (j['buy_gap'] as num? ?? j['buyGap'] as num?)?.toInt() ?? 5,
      gearEnable: (j['gear_enable'] ?? j['gearEnable']) as bool? ?? true,
      stepWidenEnable: (j['step_widen_enable'] ?? j['stepWidenEnable']) as bool? ?? true,
      rollEnable: (j['roll_enable'] ?? j['rollEnable']) as bool? ?? true,
      rollPoolPct: (j['roll_pool_pct'] as num? ?? j['rollPoolPct'] as num?)?.toInt() ?? 100,
      rollDepositPct: (j['roll_deposit_pct'] as num? ?? j['rollDepositPct'] as num?)?.toInt() ?? 100,
      rearrangeEnable: (j['rearrange_enable'] ?? j['rearrangeEnable']) as bool? ?? true,
      rearrangeFullEnable: (j['rearrange_full_enable'] ?? j['rearrangeFullEnable']) as bool? ?? false,
      noFillRearrangeSec: (j['no_fill_rearrange_sec'] as num? ?? j['noFillRearrangeSec'] as num?)?.toInt() ?? 60,
      autoSessionEnable: (j['auto_session_enable'] ?? j['autoSessionEnable']) as bool? ?? true,
      keepActiveAfterClose: (j['keep_active_after_close'] ?? j['keepActiveAfterClose']) as bool? ?? false,
      overboughtGuardEnable: (j['overbought_guard_enable'] ?? j['overboughtGuardEnable']) as bool? ?? true,
      overboughtPaused: (j['overbought_paused'] ?? j['overboughtPaused']) as bool? ?? false,
      pxFloor: (j['px_floor'] as num? ?? j['pxFloor'] as num?)?.toDouble(),
      pxCeil: (j['px_ceil'] as num? ?? j['pxCeil'] as num?)?.toDouble(),
      active: j['active'] as bool? ?? false,
      nextOpenPrice: (j['next_open_price'] as num? ?? j['nextOpenPrice'] as num?)?.toDouble() ?? 0.0,
      activeSellGap: (j['active_sell_gap'] as num? ?? j['activeSellGap'] as num?)?.toInt() ?? (dir == 'Long' ? 7 : 6),
      activeBuyGap: (j['active_buy_gap'] as num? ?? j['activeBuyGap'] as num?)?.toInt() ?? (dir == 'Long' ? 6 : 7),
      effectiveStepTicks: (j['effective_step_ticks'] as num? ?? j['effectiveStepTicks'] as num?)?.toInt() ?? 4,
      entries: rawEntries
          .whereType<Map>()
          .map((e) => AdvancedGridEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      pairCount: (j['pair_count'] as num? ?? j['pairCount'] as num?)?.toInt() ?? 0,
      realizedPoints: (j['realized_points'] as num? ?? j['realizedPoints'] as num?)?.toDouble() ?? 0.0,
      rollAccPts: (j['roll_acc_pts'] as num? ?? j['rollAccPts'] as num?)?.toDouble() ?? 0.0,
      rollNeedPts: (j['roll_need_pts'] as num? ?? j['rollNeedPts'] as num?)?.toDouble() ?? 0.0,
      rollSide: '${j['roll_side'] ?? j['rollSide'] ?? ''}',
      rollCount: (j['roll_count'] as num? ?? j['rollCount'] as num?)?.toInt() ?? 0,
      rearrangeCount: (j['rearrange_count'] as num? ?? j['rearrangeCount'] as num?)?.toInt() ?? 0,
      lastFillMs: (j['last_fill_ms'] as num? ?? j['lastFillMs'] as num?)?.toInt() ?? 0,
      lastRearrangeMs: (j['last_rearrange_ms'] as num? ?? j['lastRearrangeMs'] as num?)?.toInt() ?? 0,
      lastEvent: '${j['last_event'] ?? j['lastEvent'] ?? ''}',
      flowHoldRemSec: (j['flow_hold_rem_sec'] as num? ?? j['flowHoldRemSec'] as num?)?.toInt(),
      optSymbol: '${j['opt_symbol'] ?? j['optSymbol'] ?? ''}',
      optLots: (j['opt_lots'] as num? ?? j['optLots'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'symbol': symbol,
        'name': name,
        'direction': direction,
        'plan_lots': planLots,
        'lots_per_order': lotsPerOrder,
        'grid_step_points': gridStepPoints,
        'sell_gap': sellGap,
        'buy_gap': buyGap,
        'gear_enable': gearEnable,
        'step_widen_enable': stepWidenEnable,
        'roll_enable': rollEnable,
        'roll_pool_pct': rollPoolPct,
        'roll_deposit_pct': rollDepositPct,
        'rearrange_enable': rearrangeEnable,
        'rearrange_full_enable': rearrangeFullEnable,
        'no_fill_rearrange_sec': noFillRearrangeSec,
        'auto_session_enable': autoSessionEnable,
        'keep_active_after_close': keepActiveAfterClose,
        'overbought_guard_enable': overboughtGuardEnable,
        'px_floor': pxFloor,
        'px_ceil': pxCeil,
        'opt_symbol': optSymbol,
        'opt_lots': optLots,
        'active': active,
      };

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
    int? rollDepositPct,
    bool? rearrangeEnable,
    bool? rearrangeFullEnable,
    int? noFillRearrangeSec,
    bool? autoSessionEnable,
    bool? keepActiveAfterClose,
    bool? overboughtGuardEnable,
    bool? overboughtPaused,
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
    int? flowHoldRemSec,
    String? optSymbol,
    int? optLots,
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
        rollDepositPct: rollDepositPct ?? this.rollDepositPct,
        rearrangeEnable: rearrangeEnable ?? this.rearrangeEnable,
        rearrangeFullEnable: rearrangeFullEnable ?? this.rearrangeFullEnable,
        noFillRearrangeSec: noFillRearrangeSec ?? this.noFillRearrangeSec,
        autoSessionEnable: autoSessionEnable ?? this.autoSessionEnable,
        keepActiveAfterClose: keepActiveAfterClose ?? this.keepActiveAfterClose,
        overboughtGuardEnable: overboughtGuardEnable ?? this.overboughtGuardEnable,
        overboughtPaused: overboughtPaused ?? this.overboughtPaused,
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
        flowHoldRemSec: flowHoldRemSec ?? this.flowHoldRemSec,
        optSymbol: optSymbol ?? this.optSymbol,
        optLots: optLots ?? this.optLots,
      );
}

class NightAuctionSideSummary {
  final int n;
  final int filled;
  final int closed;
  final double? openAvg;
  final double? closeAvg;

  const NightAuctionSideSummary({
    this.n = 0,
    this.filled = 0,
    this.closed = 0,
    this.openAvg,
    this.closeAvg,
  });

  factory NightAuctionSideSummary.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const NightAuctionSideSummary();
    return NightAuctionSideSummary(
      n: (j['n'] as num?)?.toInt() ?? 0,
      filled: (j['filled'] as num?)?.toInt() ?? 0,
      closed: (j['closed'] as num?)?.toInt() ?? 0,
      openAvg: (j['open_avg'] as num?)?.toDouble(),
      closeAvg: (j['close_avg'] as num?)?.toDouble(),
    );
  }
}

class NightAuctionLadderOrder {
  final String side;
  final String kind;
  final int level;
  final String label;
  final double? price;
  final int lots;
  final int filled;
  final String status;

  const NightAuctionLadderOrder({
    required this.side,
    this.kind = 'entry',
    this.level = 1,
    this.label = '',
    this.price,
    this.lots = 5,
    this.filled = 0,
    this.status = '待挂',
  });

  factory NightAuctionLadderOrder.fromJson(Map<String, dynamic> j) => NightAuctionLadderOrder(
        side: '${j['side'] ?? ''}',
        kind: '${j['kind'] ?? 'entry'}',
        level: (j['level'] as num?)?.toInt() ?? 1,
        label: '${j['label'] ?? ''}',
        price: (j['price'] as num?)?.toDouble(),
        lots: (j['lots'] as num?)?.toInt() ?? 0,
        filled: (j['filled'] as num?)?.toInt() ?? 0,
        status: '${j['status'] ?? ''}',
      );
}

class NightAuctionItem {
  final String symbol;
  final bool enabled;
  final double buyOff;
  final double sellOff;
  final int lots;
  final int? step;
  final int? levels;
  final double? preClose;
  final double? manualPreClose;
  final double? placedPc;
  final double? buyStart;
  final double? sellStart;
  final double? last;
  final bool placed;
  final bool opened;
  final bool finished;
  final int aliveOrders;
  final List<NightAuctionLadderOrder> ladders;
  final NightAuctionSideSummary buySummary;
  final NightAuctionSideSummary sellSummary;
  final String msg;

  const NightAuctionItem({
    required this.symbol,
    this.enabled = true,
    this.buyOff = -40,
    this.sellOff = 20,
    this.lots = 5,
    this.step,
    this.levels,
    this.preClose,
    this.manualPreClose,
    this.placedPc,
    this.buyStart,
    this.sellStart,
    this.last,
    this.placed = false,
    this.opened = false,
    this.finished = false,
    this.aliveOrders = 0,
    this.ladders = const [],
    this.buySummary = const NightAuctionSideSummary(),
    this.sellSummary = const NightAuctionSideSummary(),
    this.msg = '',
  });

  List<NightAuctionLadderOrder> effectiveLadders(int levels, int step) {
    if (ladders.isNotEmpty) return ladders;
    final pc = placedPc ?? preClose;
    final out = <NightAuctionLadderOrder>[];
    for (var i = levels - 1; i >= 0; i--) {
      out.add(NightAuctionLadderOrder(
        side: 'SELL',
        level: i + 1,
        label: '卖${i + 1}',
        price: pc == null ? null : pc + sellOff + i * step,
        lots: lots,
        status: enabled ? (placed ? '已挂' : '待挂') : '停用',
      ));
    }
    for (var i = 0; i < levels; i++) {
      out.add(NightAuctionLadderOrder(
        side: 'BUY',
        level: i + 1,
        label: '买${i + 1}',
        price: pc == null ? null : pc + buyOff - i * step,
        lots: lots,
        status: enabled ? (placed ? '已挂' : '待挂') : '停用',
      ));
    }
    return out;
  }

  factory NightAuctionItem.fromJson(Map<String, dynamic> j) {
    final summ = j['summary'] as Map<String, dynamic>?;
    final rawLadders = j['ladders'] as List? ?? const [];
    return NightAuctionItem(
      symbol: '${j['symbol'] ?? ''}',
      enabled: j['enabled'] as bool? ?? true,
      buyOff: (j['buy_off'] as num? ?? j['buy_offset'] as num?)?.toDouble() ?? -40.0,
      sellOff: (j['sell_off'] as num? ?? j['sell_offset'] as num?)?.toDouble() ?? 20.0,
      lots: (j['lots'] as num?)?.toInt() ?? 5,
      step: (j['step'] as num? ?? j['step_points'] as num?)?.toInt(),
      levels: (j['levels'] as num?)?.toInt(),
      preClose: (j['pre_close'] as num?)?.toDouble(),
      manualPreClose: (j['manual_pre_close'] as num?)?.toDouble(),
      placedPc: (j['placed_pc'] as num?)?.toDouble(),
      buyStart: (j['buy_start'] as num?)?.toDouble(),
      sellStart: (j['sell_start'] as num?)?.toDouble(),
      last: (j['last'] as num?)?.toDouble(),
      placed: j['placed'] as bool? ?? false,
      opened: j['opened'] as bool? ?? false,
      finished: j['finished'] as bool? ?? false,
      aliveOrders: (j['alive_orders'] as num?)?.toInt() ?? 0,
      ladders: rawLadders
          .whereType<Map>()
          .map((e) => NightAuctionLadderOrder.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      buySummary: NightAuctionSideSummary.fromJson(summ?['BUY'] as Map<String, dynamic>?),
      sellSummary: NightAuctionSideSummary.fromJson(summ?['SELL'] as Map<String, dynamic>?),
      msg: '${j['msg'] ?? ''}',
    );
  }

  Map<String, dynamic> toSymbolConfigJson() => {
        'symbol': symbol.contains('.') ? symbol.split('.').last : symbol,
        'buy_offset': buyOff,
        'sell_offset': sellOff,
        'lots': lots,
        if (step != null) 'step': step,
        if (levels != null) 'levels': levels,
        if (manualPreClose != null && manualPreClose! > 0) 'manual_pre_close': manualPreClose,
        'enabled': enabled,
      };

  NightAuctionItem copyWith({
    String? symbol,
    bool? enabled,
    double? buyOff,
    double? sellOff,
    int? lots,
    int? step,
    int? levels,
    double? preClose,
    double? manualPreClose,
    bool clearManualPreClose = false,
    double? placedPc,
    double? buyStart,
    double? sellStart,
    double? last,
    bool? placed,
    bool? opened,
    bool? finished,
    int? aliveOrders,
    List<NightAuctionLadderOrder>? ladders,
    NightAuctionSideSummary? buySummary,
    NightAuctionSideSummary? sellSummary,
    String? msg,
  }) =>
      NightAuctionItem(
        symbol: symbol ?? this.symbol,
        enabled: enabled ?? this.enabled,
        buyOff: buyOff ?? this.buyOff,
        sellOff: sellOff ?? this.sellOff,
        lots: lots ?? this.lots,
        step: step ?? this.step,
        levels: levels ?? this.levels,
        preClose: preClose ?? this.preClose,
        manualPreClose: clearManualPreClose ? null : (manualPreClose ?? this.manualPreClose),
        placedPc: placedPc ?? this.placedPc,
        buyStart: buyStart ?? this.buyStart,
        sellStart: sellStart ?? this.sellStart,
        last: last ?? this.last,
        placed: placed ?? this.placed,
        opened: opened ?? this.opened,
        finished: finished ?? this.finished,
        aliveOrders: aliveOrders ?? this.aliveOrders,
        ladders: ladders ?? this.ladders,
        buySummary: buySummary ?? this.buySummary,
        sellSummary: sellSummary ?? this.sellSummary,
        msg: msg ?? this.msg,
      );
}

class NightAuctionState {
  final bool running;
  final String ctrlState;
  final String err;
  final String phase;
  final String msg;
  final String placeTime;
  final String openTime;
  final int deadlineSec;
  final double? countdown;
  final double pnlPoints;
  final int step;
  final int levels;
  final List<double> exits;
  final List<int> split;
  final List<NightAuctionItem> items;
  final String account;
  final String mode;
  final String now;
  final String session;
  final String defaultExpanded;
  final NightAuctionState? morning;
  final NightAuctionState? night;

  const NightAuctionState({
    this.running = false,
    this.ctrlState = 'stopped',
    this.err = '',
    this.phase = 'idle',
    this.msg = '未启动 —— 点「启动竞价」备战',
    this.placeTime = '20:55:01',
    this.openTime = '21:00:00',
    this.deadlineSec = 60,
    this.countdown,
    this.pnlPoints = 0.0,
    this.step = 1,
    this.levels = 5,
    this.exits = const [7.0, 10.0, 13.0],
    this.split = const [2, 2, 1],
    this.items = const [],
    this.account = '',
    this.mode = 'local',
    this.now = '',
    this.session = 'night',
    this.defaultExpanded = 'night',
    this.morning,
    this.night,
  });

  factory NightAuctionState.fromJson(Map<String, dynamic> j) {
    final rawExits = j['exits'] as List? ?? j['exit_offsets'] as List? ?? const [7, 10, 13];
    final rawSplit = j['split'] as List? ?? j['exit_split'] as List? ?? const [2, 2, 1];
    final rawItems = j['items'] as List? ?? j['symbols'] as List? ?? const [];
    return NightAuctionState(
      running: j['running'] as bool? ?? false,
      ctrlState: '${j['ctrl_state'] ?? 'stopped'}',
      err: '${j['err'] ?? ''}',
      phase: '${j['phase'] ?? 'idle'}',
      msg: '${j['msg'] ?? ''}',
      placeTime: '${j['place_time'] ?? '20:55:01'}',
      openTime: '${j['open_time'] ?? '21:00:00'}',
      deadlineSec: (j['deadline_sec'] as num?)?.toInt() ?? 60,
      countdown: (j['countdown'] as num?)?.toDouble(),
      pnlPoints: (j['pnl_points'] as num?)?.toDouble() ?? 0.0,
      step: (j['step'] as num? ?? j['step_points'] as num?)?.toInt() ?? 1,
      levels: (j['levels'] as num?)?.toInt() ?? 5,
      exits: rawExits.map((e) => (e as num).toDouble()).toList(),
      split: rawSplit.map((e) => (e as num).toInt()).toList(),
      items: rawItems
          .whereType<Map>()
          .map((e) => NightAuctionItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      account: '${j['account'] ?? ''}',
      mode: '${j['mode'] ?? ''}',
      now: '${j['now'] ?? ''}',
      session: '${j['session'] ?? 'night'}',
      defaultExpanded: '${j['default_expanded'] ?? 'night'}',
      morning: j['morning'] is Map
          ? NightAuctionState.fromJson(Map<String, dynamic>.from(j['morning'] as Map))
          : null,
      night: j['night'] is Map
          ? NightAuctionState.fromJson(Map<String, dynamic>.from(j['night'] as Map))
          : null,
    );
  }

  Map<String, dynamic> toConfigJson({String? sessionOverride}) => {
        'session': sessionOverride ?? session,
        'place_time': placeTime,
        'open_time': openTime,
        'deadline_sec': deadlineSec,
        'step_points': step,
        'levels': levels,
        'lots_per_level': items.isNotEmpty ? items.first.lots : 5,
        'exit_offsets': exits,
        'exit_split': split,
        'symbols': items.map((e) => e.toSymbolConfigJson()).toList(),
      };

  NightAuctionState copyWith({
    bool? running,
    String? ctrlState,
    String? err,
    String? phase,
    String? msg,
    String? placeTime,
    String? openTime,
    int? deadlineSec,
    double? countdown,
    double? pnlPoints,
    int? step,
    int? levels,
    List<double>? exits,
    List<int>? split,
    List<NightAuctionItem>? items,
    String? account,
    String? mode,
    String? now,
    String? session,
    String? defaultExpanded,
    NightAuctionState? morning,
    NightAuctionState? night,
  }) =>
      NightAuctionState(
        running: running ?? this.running,
        ctrlState: ctrlState ?? this.ctrlState,
        err: err ?? this.err,
        phase: phase ?? this.phase,
        msg: msg ?? this.msg,
        placeTime: placeTime ?? this.placeTime,
        openTime: openTime ?? this.openTime,
        deadlineSec: deadlineSec ?? this.deadlineSec,
        countdown: countdown ?? this.countdown,
        pnlPoints: pnlPoints ?? this.pnlPoints,
        step: step ?? this.step,
        levels: levels ?? this.levels,
        exits: exits ?? this.exits,
        split: split ?? this.split,
        items: items ?? this.items,
        account: account ?? this.account,
        mode: mode ?? this.mode,
        now: now ?? this.now,
        session: session ?? this.session,
        defaultExpanded: defaultExpanded ?? this.defaultExpanded,
        morning: morning ?? this.morning,
        night: night ?? this.night,
      );
}

class EngineSnapshot {
  final List<Instrument> instruments;
  final List<QuoteTick> quotes;
  final Map<String, List<KlineBar>> klines;
  final AccountSummary account;
  final List<PositionRecord> positions;
  final List<OrderRecord> orders;
  final List<OrderRecord> trades;
  final List<Map<String, dynamic>> tradeSummary;
  final List<GridStrategy> grids;
  final List<AdvancedGridStrategy> advancedGrids;
  final NightAuctionState? nightAuction;
  final String? accountMode;
  final String? brokerLabel;
  final bool hasLiveConfig;
  final bool hasKqConfig;

  const EngineSnapshot({
    required this.instruments,
    required this.quotes,
    required this.klines,
    required this.account,
    required this.positions,
    required this.orders,
    this.trades = const [],
    this.tradeSummary = const [],
    required this.grids,
    this.advancedGrids = const [],
    this.nightAuction,
    this.accountMode,
    this.brokerLabel,
    this.hasLiveConfig = false,
    this.hasKqConfig = false,
  });

  factory EngineSnapshot.fromJson(Map<String, dynamic> j) {
    final rawKlines = j['klines'] as Map<String, dynamic>;
    final parsedKlines = <String, List<KlineBar>>{};
    rawKlines.forEach((k, v) {
      parsedKlines[k] = (v as List).map((e) => KlineBar.fromJson(e)).toList();
    });

    final rawAdv = j['advanced_grids'] as List? ?? const [];
    final rawTrades = j['trades'] as List? ?? const [];
    final rawTradeSummary = j['trade_summary'] as List? ?? const [];
    final rawAuction = j['night_auction'] as Map<String, dynamic>?;

    return EngineSnapshot(
      instruments:
          (j['instruments'] as List).map((e) => Instrument.fromJson(e)).toList(),
      quotes: (j['quotes'] as List).map((e) => QuoteTick.fromJson(e)).toList(),
      klines: parsedKlines,
      account: AccountSummary.fromJson(j['account'] as Map<String, dynamic>),
      positions:
          (j['positions'] as List).map((e) => PositionRecord.fromJson(e)).toList(),
      orders: (j['orders'] as List).map((e) => OrderRecord.fromJson(e)).toList(),
      trades: rawTrades
          .whereType<Map>()
          .map((e) => OrderRecord(
                id: '${e['id'] ?? ''}',
                symbol: '${e['symbol'] ?? ''}',
                side: '${e['side'] ?? 'Buy'}',
                offset: '${e['offset'] ?? 'Open'}',
                priceMode: 'Limit',
                price: (e['price'] as num?)?.toDouble() ?? 0.0,
                volume: (e['volume'] as num?)?.toInt() ?? 0,
                filledVolume: (e['volume'] as num?)?.toInt() ?? 0,
                filledPrice: (e['price'] as num?)?.toDouble() ?? 0.0,
                status: 'Filled',
                source: '${e['source'] ?? 'live'}',
                message: '${e['time'] ?? '已成交'}',
              ))
          .toList(),
      tradeSummary: rawTradeSummary
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      grids: (j['grids'] as List).map((e) => GridStrategy.fromJson(e)).toList(),
      advancedGrids: rawAdv
          .whereType<Map>()
          .map((e) => AdvancedGridStrategy.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      nightAuction: rawAuction != null ? NightAuctionState.fromJson(rawAuction) : null,
      accountMode: j['account_mode'] as String?,
      brokerLabel: j['broker_label'] as String?,
      hasLiveConfig: j['has_live_config'] == true,
      hasKqConfig: j['has_kq_config'] == true,
    );
  }
}
