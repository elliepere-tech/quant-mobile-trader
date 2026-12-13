import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/trading_bridge.dart';

/// 无限易「无限下单」DOM 价格阶梯 + 币安/OKX分栏下单板
class DomOrderPanel extends StatefulWidget {
  final TradingController controller;
  final bool splitMode;

  const DomOrderPanel({
    super.key,
    required this.controller,
    this.splitMode = true,
  });

  @override
  State<DomOrderPanel> createState() => _DomOrderPanelState();
}

class _DomOrderPanelState extends State<DomOrderPanel> {
  String _offsetMode = 'Auto'; // Auto(平今优先) | Open | Close
  int _volume = 1;
  double? _centerPrice;
  double? _selectedPx;
  String? _lastSymbol;
  bool _autoCenter = true;
  double _dragAccum = 0.0;
  final ScrollController _splitScrollCtrl = ScrollController();

  @override
  void dispose() {
    _splitScrollCtrl.dispose();
    super.dispose();
  }

  void _ensureCenter(QuoteTick quote, double tick) {
    if (_lastSymbol != quote.symbol) {
      _lastSymbol = quote.symbol;
      _autoCenter = true;
      _selectedPx = quote.lastPrice > 0 ? _roundTick(quote.lastPrice, tick) : null;
    }
    if (_selectedPx == null && quote.lastPrice > 0) {
      _selectedPx = _roundTick(quote.lastPrice, tick);
    }
    if (_autoCenter || _centerPrice == null) {
      if (quote.lastPrice > 0) {
        _centerPrice = _roundTick(quote.lastPrice, tick);
      } else {
        _centerPrice ??= 0;
      }
    }
  }

  double _roundTick(double px, double tick) {
    if (tick <= 0) return px;
    return (px / tick).roundToDouble() * tick;
  }

  String _fmtPx(double px, double tick) {
    if (tick >= 1) return px.toStringAsFixed(0);
    if (tick >= 0.1) return px.toStringAsFixed(1);
    return px.toStringAsFixed(2);
  }

  void _recenter() {
    final q = widget.controller.currentQuote;
    final tick = widget.controller.currentInstrument.tickSize;
    setState(() {
      _autoCenter = true;
      _centerPrice = _roundTick(q.lastPrice, tick);
    });
  }

  void _onLadderDragUpdate(DragUpdateDetails d, double tick) {
    _dragAccum += d.delta.dy;
    const rowH = 24.0;
    final steps = (_dragAccum / rowH).truncate();
    if (steps != 0) {
      _dragAccum -= steps * rowH;
      final cur = _centerPrice ?? _roundTick(widget.controller.currentQuote.lastPrice, tick);
      setState(() {
        _autoCenter = false;
        _centerPrice = _roundTick(cur + steps * tick, tick);
      });
    }
  }

  void _submitAtPrice(String side, double price) {
    final sym = widget.controller.selectedSymbol;
    String offset = 'Open';
    if (_offsetMode == 'Close') {
      offset = 'Close';
    } else if (_offsetMode == 'Auto') {
      // 自动(平今优先)：有反向持仓优先平仓，否则开仓
      final hasOpposite = widget.controller.snapshot.positions.any(
        (p) =>
            p.symbol == sym &&
            p.volume > 0 &&
            ((side == 'Buy' && p.direction == 'Short') ||
                (side == 'Sell' && p.direction == 'Long')),
      );
      offset = hasOpposite ? 'Close' : 'Open';
    }

    final err = widget.controller.submitOrder(
      side: side,
      offset: offset,
      priceMode: 'Limit',
      limitPrice: price,
      volume: _volume,
    );
    if (!mounted) return;
    final tick = widget.controller.currentInstrument.tickSize;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1100),
        backgroundColor: err == null ? const Color(0xFF1F2B3D) : const Color(0xFFB71C1C),
        content: Text(
          err ??
              '无限下单: ${side == 'Buy' ? '买' : '卖'}${offset == 'Open' ? '开' : '平'} $_volume手 @ ${_fmtPx(price, tick)}',
        ),
      ),
    );
  }

  void _cancelAtPrice(List<OrderRecord> orders) {
    for (final o in orders) {
      widget.controller.cancelOrder(o.id);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 900),
        content: Text('已撤 ${orders.length} 笔挂单'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final pal = ctrl.palette;
    final quote = ctrl.currentQuote;
    final inst = ctrl.currentInstrument;
    final tick = inst.tickSize > 0 ? inst.tickSize : 1.0;
    _ensureCenter(quote, tick);

    final sym = ctrl.selectedSymbol;
    final positions = ctrl.snapshot.positions.where((p) => p.symbol == sym).toList();
    final longVol = positions.where((p) => p.direction == 'Long').fold<int>(0, (s, p) => s + p.volume);
    final shortVol = positions.where((p) => p.direction == 'Short').fold<int>(0, (s, p) => s + p.volume);
    final totalPnl = positions.fold<double>(0, (s, p) => s + p.unrealizedPnl);

    final workingOrders = ctrl.snapshot.orders
        .where((o) => o.symbol == sym && o.status == 'Working')
        .toList();

    final ask1Key = quote.asks.isNotEmpty ? (quote.asks.first.price / tick).round() : null;
    final bid1Key = quote.bids.isNotEmpty ? (quote.bids.first.price / tick).round() : null;
    final orderMap = <int, List<OrderRecord>>{};
    for (final o in workingOrders) {
      final k = (o.price / tick).round();
      orderMap.putIfAbsent(k, () => []).add(o);
    }

    // 未排队的隐藏单（真实 Pending/Hidden 订单 + 运行中动态网格的隐身待开仓位 nextOpenPrice）
    final hiddenBuyMap = <int, int>{};
    final hiddenSellMap = <int, int>{};
    for (final o in ctrl.snapshot.orders) {
      if (o.symbol == sym && (o.status == 'Pending' || o.status == 'Hidden')) {
        final k = (o.price / tick).round();
        final rem = max(0, o.volume - o.filledVolume);
        if (rem <= 0) continue;
        if (o.side == 'Buy') {
          hiddenBuyMap[k] = (hiddenBuyMap[k] ?? 0) + rem;
        } else {
          hiddenSellMap[k] = (hiddenSellMap[k] ?? 0) + rem;
        }
      }
    }
    for (final g in ctrl.currentSymbolAdvancedGrids) {
      if (!g.active || g.nextOpenPrice <= 0) continue;
      final held = g.entries.fold<int>(0, (s, e) => s + e.volume);
      if (held + g.lotsPerOrder > g.planLots) continue;
      final isLong = g.direction == 'Long';
      final openSide = isLong ? 'Buy' : 'Sell';
      final inBand = isLong
          ? (g.pxCeil == null || g.nextOpenPrice <= g.pxCeil!)
          : (g.pxFloor == null || g.nextOpenPrice >= g.pxFloor!);
      if (!inBand) continue;
      final k = (g.nextOpenPrice / tick).round();
      final alreadyWorking = (orderMap[k] ?? const []).any((o) => o.side == openSide);
      if (alreadyWorking) continue;
      if (openSide == 'Buy') {
        hiddenBuyMap[k] = (hiddenBuyMap[k] ?? 0) + g.lotsPerOrder;
      } else {
        hiddenSellMap[k] = (hiddenSellMap[k] ?? 0) + g.lotsPerOrder;
      }
    }

    final center = _centerPrice ?? _roundTick(quote.lastPrice, tick);
    final lastKey = (quote.lastPrice / tick).round();
    const halfRows = 7; // 15 price rows total
    final rows = List<double>.generate(
      halfRows * 2 + 1,
      (i) => _roundTick(center + (halfRows - i) * tick, tick),
    );

    final ask1Vol = quote.asks.isNotEmpty ? quote.asks.first.volume : 0;
    final bid1Vol = quote.bids.isNotEmpty ? quote.bids.first.volume : 0;
    final buyCancelVol = workingOrders
        .where((o) => o.side == 'Buy')
        .fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
    final sellCancelVol = workingOrders
        .where((o) => o.side == 'Sell')
        .fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
    final buyHiddenTotal = hiddenBuyMap.values.fold<int>(0, (s, v) => s + v);
    final sellHiddenTotal = hiddenSellMap.values.fold<int>(0, (s, v) => s + v);

    if (widget.splitMode) {
      return _buildSplitOrderLayout(
        ctrl: ctrl,
        pal: pal,
        quote: quote,
        tick: tick,
        sym: sym,
        positions: positions,
        workingOrders: workingOrders,
        orderMap: orderMap,
        hiddenBuyMap: hiddenBuyMap,
        hiddenSellMap: hiddenSellMap,
        ask1Key: ask1Key,
        bid1Key: bid1Key,
        ask1Vol: ask1Vol,
        bid1Vol: bid1Vol,
        lastKey: lastKey,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部持仓 & 持盈栏（对齐无限易）
          Row(
            children: [
              Text('持仓 ', style: TextStyle(fontSize: 11, color: pal.textSecondary)),
              Text('$longVol', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFEF5350))),
              Text('|', style: TextStyle(fontSize: 11, color: pal.textSecondary)),
              Text('$shortVol', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF26A69A))),
              const SizedBox(width: 10),
              Text('持盈 ', style: TextStyle(fontSize: 11, color: pal.textSecondary)),
              Text(
                '${totalPnl >= 0 ? '+' : ''}${totalPnl.toStringAsFixed(0)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: totalPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                ),
              ),
              const Spacer(),
              InkWell(
                onTap: _recenter,
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: pal.cardBg2,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: pal.border),
                  ),
                  child: const Text('价格居中', style: TextStyle(fontSize: 10.5, color: Color(0xFF93C5FD))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),

          // 主体：左侧控制区 + 右侧 DOM 价格阶梯
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左侧控制栏
              SizedBox(
                width: 96,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 开平模式
                    for (final m in [
                      ('Auto', '自动(平今)'),
                      ('Open', '仅开仓'),
                      ('Close', '仅平仓'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: InkWell(
                          onTap: () => setState(() => _offsetMode = m.$1),
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _offsetMode == m.$1 ? const Color(0xFF2962FF) : pal.cardBg2,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: _offsetMode == m.$1 ? const Color(0xFF2962FF) : pal.border,
                              ),
                            ),
                            child: Text(
                              m.$2,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: _offsetMode == m.$1 ? Colors.white : pal.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 4),
                    // 手数步进
                    Row(
                      children: [
                        _stepBtn(Icons.remove, () => setState(() => _volume = (_volume - 1).clamp(1, 500)), pal),
                        Expanded(
                          child: Text(
                            '$_volume',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: pal.textPrimary),
                          ),
                        ),
                        _stepBtn(Icons.add, () => setState(() => _volume = (_volume + 1).clamp(1, 500)), pal),
                      ],
                    ),
                    const SizedBox(height: 5),
                    // 快捷手数 1/5/10/20/30/50
                    Wrap(
                      spacing: 3,
                      runSpacing: 3,
                      children: [
                        for (final p in [1, 5, 10, 20, 30, 50])
                          InkWell(
                            onTap: () => setState(() => _volume = p),
                            child: Container(
                              width: 30,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _volume == p ? const Color(0xFF2962FF) : pal.cardBg2,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '$p',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: _volume == p ? Colors.white : pal.textPrimary,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 平净仓（蓝底白字，对齐无限易）
                    ElevatedButton(
                      onPressed: () {
                        ctrl.closeAll(symbol: sym);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(duration: Duration(milliseconds: 1100), content: Text('已发送平净仓指令')),
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2962FF),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                      ),
                      child: const Text('平净仓', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(height: 5),
                    OutlinedButton(
                      onPressed: () => _cancelAtPrice(workingOrders),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFFCA5A5),
                        side: BorderSide(color: pal.border),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text('全撤(${workingOrders.length})', style: const TextStyle(fontSize: 10.5)),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),

              // 右侧 DOM 阶梯表格：可撤 | 买入 | 卖出 | 价格
              Expanded(
                child: Column(
                  children: [
                    // 表头
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      decoration: BoxDecoration(
                        color: pal.cardBg2,
                        border: Border.all(color: pal.border),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                      ),
                      child: const Row(
                        children: [
                          Expanded(flex: 2, child: Text('可撤', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)))),
                          Expanded(flex: 2, child: Text('买入', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFFEF5350)))),
                          Expanded(flex: 2, child: Text('卖出', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFF26A69A)))),
                          Expanded(flex: 3, child: Text('价格', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: Color(0xFF9CA3AF)))),
                        ],
                      ),
                    ),
                    // 汇总行
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      decoration: BoxDecoration(
                        color: pal.cardBg,
                        border: Border(
                          left: BorderSide(color: pal.border),
                          right: BorderSide(color: pal.border),
                          bottom: BorderSide(color: pal.border),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: InkWell(
                              onTap: () => _cancelAtPrice(workingOrders),
                              borderRadius: BorderRadius.circular(3),
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 2),
                                padding: const EdgeInsets.symmetric(vertical: 1),
                                decoration: BoxDecoration(
                                  color: workingOrders.isNotEmpty
                                      ? const Color(0xFF7F1D1D).withOpacity(0.35)
                                      : pal.cardBg2,
                                  borderRadius: BorderRadius.circular(3),
                                  border: Border.all(
                                    color: workingOrders.isNotEmpty
                                        ? const Color(0xFFEF5350).withOpacity(0.6)
                                        : pal.border.withOpacity(0.5),
                                    width: 0.6,
                                  ),
                                ),
                                child: RichText(
                                  textAlign: TextAlign.center,
                                  text: TextSpan(
                                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold),
                                    children: [
                                      TextSpan(text: '($buyHiddenTotal)$buyCancelVol', style: const TextStyle(color: Color(0xFFEF5350))),
                                      TextSpan(text: '|', style: TextStyle(color: pal.textSecondary)),
                                      TextSpan(text: '$sellCancelVol($sellHiddenTotal)', style: const TextStyle(color: Color(0xFF26A69A))),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text('$bid1Vol', textAlign: TextAlign.center, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFEF5350))),
                          ),
                          Expanded(
                            flex: 2,
                            child: Text('$ask1Vol', textAlign: TextAlign.center, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFF26A69A))),
                          ),
                          Expanded(
                            flex: 3,
                            child: Text(
                              _fmtPx(quote.lastPrice, tick),
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFFFCA28)),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 价格阶梯行（支持上下滑动平移价位）
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onVerticalDragStart: (_) => _dragAccum = 0.0,
                      onVerticalDragUpdate: (d) => _onLadderDragUpdate(d, tick),
                      child: Column(
                        children: [
                          for (final px in rows)
                            Builder(
                        builder: (context) {
                          final key = (px / tick).round();
                          final isLast = key == lastKey;
                          final isAskSide = px > quote.lastPrice + tick * 0.1;
                          final isBidSide = px <= quote.lastPrice + tick * 0.1;
                          final aVol = (ask1Key != null && key == ask1Key) ? ask1Vol : 0;
                          final bVol = (bid1Key != null && key == bid1Key) ? bid1Vol : 0;
                          final ords = orderMap[key] ?? const [];
                          final buyOrdVol = ords.where((o) => o.side == 'Buy').fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
                          final sellOrdVol = ords.where((o) => o.side == 'Sell').fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
                          final buyHiddenVol = hiddenBuyMap[key] ?? 0;
                          final sellHiddenVol = hiddenSellMap[key] ?? 0;
                          final hasBuy = buyOrdVol > 0 || buyHiddenVol > 0;
                          final hasSell = sellOrdVol > 0 || sellHiddenVol > 0;
                          final hasAnyCancelCol = ords.isNotEmpty || hasBuy || hasSell;

                          return Container(
                            height: 24,
                            decoration: BoxDecoration(
                              border: Border(
                                left: BorderSide(color: pal.border),
                                right: BorderSide(color: pal.border),
                                bottom: BorderSide(
                                  color: isLast ? const Color(0xFFFFCA28) : pal.border.withOpacity(0.5),
                                  width: isLast ? 1.2 : 0.6,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                // 可撤列（纯数字为排队挂单，括号数字为未排队隐藏单：红买/绿卖）
                                Expanded(
                                  flex: 2,
                                  child: InkWell(
                                    onTap: !hasAnyCancelCol
                                        ? null
                                        : () {
                                            if (ords.isNotEmpty) {
                                              _cancelAtPrice(ords);
                                            } else {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(
                                                  duration: Duration(milliseconds: 1400),
                                                  content: Text('未排队隐藏单：到该价位附近才挂，可能随躲单/移单调整'),
                                                ),
                                              );
                                            }
                                          },
                                    child: Center(
                                      child: !hasAnyCancelCol
                                          ? const SizedBox.shrink()
                                          : RichText(
                                              text: TextSpan(
                                                style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
                                                children: [
                                                  if (buyHiddenVol > 0)
                                                    TextSpan(text: '($buyHiddenVol)', style: const TextStyle(color: Color(0xFFEF5350))),
                                                  if (buyOrdVol > 0)
                                                    TextSpan(text: '$buyOrdVol', style: const TextStyle(color: Color(0xFFEF5350))),
                                                  if (hasBuy && hasSell)
                                                    TextSpan(text: '|', style: TextStyle(color: pal.textSecondary)),
                                                  if (sellOrdVol > 0)
                                                    TextSpan(text: '$sellOrdVol', style: const TextStyle(color: Color(0xFF26A69A))),
                                                  if (sellHiddenVol > 0)
                                                    TextSpan(text: '($sellHiddenVol)', style: const TextStyle(color: Color(0xFF26A69A))),
                                                ],
                                              ),
                                            ),
                                    ),
                                  ),
                                ),
                                // 买入列（点击按该价买入，保持干净仅显示盘口买量）
                                Expanded(
                                  flex: 2,
                                  child: InkWell(
                                    onTap: () => _submitAtPrice('Buy', px),
                                    child: Container(
                                      height: double.infinity,
                                      alignment: Alignment.center,
                                      color: isBidSide
                                          ? (bVol > 0 ? const Color(0xFFD32F2F) : const Color(0xFF991B1B).withOpacity(0.72))
                                          : const Color(0xFF450A0A).withOpacity(0.65),
                                      child: Text(
                                        bVol > 0 ? '$bVol' : '',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                                      ),
                                    ),
                                  ),
                                ),
                                // 卖出列（点击按该价卖出，保持干净仅显示盘口卖量）
                                Expanded(
                                  flex: 2,
                                  child: InkWell(
                                    onTap: () => _submitAtPrice('Sell', px),
                                    child: Container(
                                      height: double.infinity,
                                      alignment: Alignment.center,
                                      color: isAskSide
                                          ? (aVol > 0 ? const Color(0xFF00897B) : const Color(0xFF065F46).withOpacity(0.78))
                                          : const Color(0xFF022C22).withOpacity(0.75),
                                      child: Text(
                                        aVol > 0 ? '$aVol' : '',
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                                      ),
                                    ),
                                  ),
                                ),
                                // 价格列
                                Expanded(
                                  flex: 3,
                                  child: Container(
                                    height: double.infinity,
                                    alignment: Alignment.center,
                                    decoration: isLast
                                        ? BoxDecoration(
                                            color: const Color(0xFF422006).withOpacity(0.65),
                                            border: Border.all(color: const Color(0xFFFFCA28), width: 1),
                                          )
                                        : null,
                                    child: Text(
                                      _fmtPx(px, tick),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: isLast ? FontWeight.bold : FontWeight.w600,
                                        color: isLast
                                            ? const Color(0xFFFFCA28)
                                            : (isAskSide ? const Color(0xFF26A69A) : pal.textPrimary),
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSplitOrderLayout({
    required TradingController ctrl,
    required dynamic pal,
    required QuoteTick quote,
    required double tick,
    required String sym,
    required List<PositionRecord> positions,
    required List<OrderRecord> workingOrders,
    required Map<int, List<OrderRecord>> orderMap,
    required Map<int, int> hiddenBuyMap,
    required Map<int, int> hiddenSellMap,
    required int? ask1Key,
    required int? bid1Key,
    required int ask1Vol,
    required int bid1Vol,
    required int lastKey,
  }) {
    final selPx = _selectedPx ?? _roundTick(quote.lastPrice, tick);
    final keySet = <int>{};
    for (var d = -10; d <= 10; d++) {
      keySet.add(lastKey + d);
    }
    keySet.addAll(orderMap.keys);
    keySet.addAll(hiddenBuyMap.keys);
    keySet.addAll(hiddenSellMap.keys);
    final allKeys = keySet.toList()..sort((a, b) => b.compareTo(a));
    final sellKeys = allKeys.where((k) => k > lastKey).toList();
    final buyKeys = allKeys.where((k) => k < lastKey).toList();

    Widget buildDepthRow(int key, bool isSell) {
      final px = _roundTick(key * tick, tick);
      final isSel = (_roundTick(selPx, tick) / tick).round() == key;
      final ords = orderMap[key] ?? const <OrderRecord>[];
      final bOrdV = ords.where((o) => o.side == 'Buy').fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
      final sOrdV = ords.where((o) => o.side == 'Sell').fold<int>(0, (s, o) => s + max(0, o.volume - o.filledVolume));
      final bHidV = hiddenBuyMap[key] ?? 0;
      final sHidV = hiddenSellMap[key] ?? 0;
      final bookQty = isSell
          ? ((ask1Key != null && key == ask1Key) ? ask1Vol : (sOrdV + sHidV))
          : ((bid1Key != null && key == bid1Key) ? bid1Vol : (bOrdV + bHidV));
      final pct = bookQty > 0 ? (bookQty * 0.12).clamp(0.18, 0.92) : 0.0;

      return InkWell(
        onTap: () => setState(() => _selectedPx = px),
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: isSel ? const Color(0xFF60A5FA) : Colors.transparent),
          ),
          child: Stack(
            children: [
              if (pct > 0)
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FractionallySizedBox(
                      widthFactor: pct,
                      child: Container(
                        decoration: BoxDecoration(
                          color: (isSell ? const Color(0xFF26A69A) : const Color(0xFFEF5350)).withOpacity(0.18),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                child: Row(
                  children: [
                    Text(
                      _fmtPx(px, tick),
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: isSell ? const Color(0xFF6EE7B7) : const Color(0xFFFCA5A5),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const Spacer(),
                    if (bHidV > 0)
                      Container(
                        margin: const EdgeInsets.only(left: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF5350).withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFFEF5350)),
                        ),
                        child: Text('买($bHidV)', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFFCA5A5))),
                      ),
                    if (bOrdV > 0)
                      InkWell(
                        onTap: () => _cancelAtPrice(ords.where((o) => o.side == 'Buy').toList()),
                        child: Container(
                          margin: const EdgeInsets.only(left: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFFB91C1C),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('买$bOrdV ×', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                      ),
                    if (sOrdV > 0)
                      InkWell(
                        onTap: () => _cancelAtPrice(ords.where((o) => o.side == 'Sell').toList()),
                        child: Container(
                          margin: const EdgeInsets.only(left: 3),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFF047857),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('卖$sOrdV ×', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                      ),
                    if (sHidV > 0)
                      Container(
                        margin: const EdgeInsets.only(left: 3),
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0xFF26A69A).withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: const Color(0xFF26A69A)),
                        ),
                        child: Text('卖($sHidV)', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF6EE7B7))),
                      ),
                    if (bHidV == 0 && bOrdV == 0 && sOrdV == 0 && sHidV == 0)
                      Text(
                        bookQty > 0 ? '$bookQty' : '-',
                        style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 左侧：固定下单控制区（不随右侧盘口滚动）
              Expanded(
                flex: 11,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: pal.cardBg2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          for (final m in [('Open', '开仓'), ('Close', '平仓'), ('Auto', '自动')])
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                                child: InkWell(
                                  onTap: () => setState(() => _offsetMode = m.$1),
                                  borderRadius: BorderRadius.circular(5),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 5),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _offsetMode == m.$1 ? const Color(0xFF2962FF) : pal.cardBg,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(color: _offsetMode == m.$1 ? const Color(0xFF2962FF) : pal.border),
                                    ),
                                    child: Text(
                                      m.$2,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: _offsetMode == m.$1 ? Colors.white : pal.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          _stepBtn(Icons.remove, () => setState(() => _selectedPx = _roundTick(selPx - tick, tick)), pal),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: pal.isLight ? const Color(0xFFFEF3C7) : const Color(0xFF1E293B),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _fmtPx(selPx, tick),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: pal.isLight ? const Color(0xFFB45309) : const Color(0xFFFFCA28),
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          _stepBtn(Icons.add, () => setState(() => _selectedPx = _roundTick(selPx + tick, tick)), pal),
                        ],
                      ),
                      const SizedBox(height: 7),
                      Row(
                        children: [
                          for (final v in [1, 2, 5, 10])
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                                child: InkWell(
                                  onTap: () => setState(() => _volume = v),
                                  borderRadius: BorderRadius.circular(5),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 5),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: _volume == v ? const Color(0xFF2962FF) : pal.cardBg,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(color: _volume == v ? const Color(0xFF2962FF) : pal.border),
                                    ),
                                    child: Text(
                                      '${v}手',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: _volume == v ? Colors.white : pal.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ElevatedButton(
                        onPressed: () => _submitAtPrice('Buy', selPx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFD32F2F),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        child: const Text('买入', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(height: 5),
                      ElevatedButton(
                        onPressed: () => _submitAtPrice('Sell', selPx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00897B),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        child: const Text('卖出', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () {
                                ctrl.closeAll(symbol: sym);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(duration: Duration(milliseconds: 1100), content: Text('已发送平净仓指令')),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                side: BorderSide(color: pal.border),
                              ),
                              child: Text('平净仓', style: TextStyle(fontSize: 10.5, color: pal.textPrimary)),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _cancelAtPrice(workingOrders),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                side: BorderSide(color: workingOrders.isNotEmpty ? const Color(0xFFEF5350) : pal.border),
                              ),
                              child: Text('全撤(${workingOrders.length})', style: const TextStyle(fontSize: 10.5, color: Color(0xFFFCA5A5))),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 右侧：可上下滚动深度盘口 + 网格(1)徽标
              Expanded(
                flex: 10,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: pal.cardBg2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: pal.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Text('价格', style: TextStyle(fontSize: 9.5, color: pal.textSecondary)),
                            const SizedBox(width: 4),
                            Text('网格(1)', style: TextStyle(fontSize: 9.5, color: pal.textSecondary)),
                            const Spacer(),
                            InkWell(
                              onTap: () {
                                setState(() => _selectedPx = _roundTick(quote.lastPrice, tick));
                                if (_splitScrollCtrl.hasClients) {
                                  final target = (sellKeys.length * 29.0 - 108.0)
                                      .clamp(0.0, _splitScrollCtrl.position.maxScrollExtent);
                                  _splitScrollCtrl.animateTo(
                                    target,
                                    duration: const Duration(milliseconds: 200),
                                    curve: Curves.easeOut,
                                  );
                                }
                              },
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: pal.isLight ? const Color(0xFFDBEAFE) : const Color(0xFF1F2B44),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: const Color(0xFF3B82F6).withOpacity(0.4)),
                                ),
                                child: Text('居中', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: pal.isLight ? const Color(0xFF1D4ED8) : const Color(0xFF93C5FD))),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      SizedBox(
                        height: 256,
                        child: ListView(
                          controller: _splitScrollCtrl,
                          padding: const EdgeInsets.only(top: 4),
                          children: [
                            for (final k in sellKeys) buildDepthRow(k, true),
                            InkWell(
                              onTap: () => setState(() => _selectedPx = _roundTick(quote.lastPrice, tick)),
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 3),
                                padding: const EdgeInsets.symmetric(vertical: 5),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFF3B2108),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: const Color(0xFFFBBF24)),
                                ),
                                child: Text(
                                  '● 现价 ${_fmtPx(quote.lastPrice, tick)}',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                                ),
                              ),
                            ),
                            for (final k in buyKeys) buildDepthRow(k, false),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: pal.cardBg2,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: pal.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: positions.isEmpty
                      ? Text('当前合约暂无持仓', style: TextStyle(fontSize: 11, color: pal.textSecondary))
                      : Wrap(
                          spacing: 8,
                          children: [
                            for (final p in positions)
                              Text(
                                '${p.direction == 'Long' ? '多' : '空'}${p.volume}手 @ ${p.avgPrice.toStringAsFixed(0)} (${p.unrealizedPnl >= 0 ? '+' : ''}${p.unrealizedPnl.toStringAsFixed(0)})',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: p.direction == 'Long' ? const Color(0xFFFCA5A5) : const Color(0xFF6EE7B7),
                                ),
                              ),
                          ],
                        ),
                ),
                Text('点右侧盘口仅填价不发单', style: TextStyle(fontSize: 10, color: pal.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepBtn(IconData icon, VoidCallback onTap, dynamic pal) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: pal.cardBg2,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: pal.border),
        ),
        child: Icon(icon, size: 14, color: pal.textPrimary),
      ),
    );
  }
}
