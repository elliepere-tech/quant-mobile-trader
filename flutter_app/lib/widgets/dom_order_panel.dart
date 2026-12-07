import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/trading_bridge.dart';

/// 无限易「无限下单」DOM 价格阶梯点价下单板
class DomOrderPanel extends StatefulWidget {
  final TradingController controller;

  const DomOrderPanel({super.key, required this.controller});

  @override
  State<DomOrderPanel> createState() => _DomOrderPanelState();
}

class _DomOrderPanelState extends State<DomOrderPanel> {
  String _offsetMode = 'Auto'; // Auto(平今优先) | Open | Close
  int _volume = 1;
  double? _centerPrice;
  String? _lastSymbol;

  void _ensureCenter(QuoteTick quote, double tick) {
    if (_lastSymbol != quote.symbol || _centerPrice == null) {
      _lastSymbol = quote.symbol;
      _centerPrice = _roundTick(quote.lastPrice, tick);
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
      _centerPrice = _roundTick(q.lastPrice, tick);
    });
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

    final askMap = <int, int>{};
    for (final a in quote.asks) {
      askMap[(a.price / tick).round()] = a.volume;
    }
    final bidMap = <int, int>{};
    for (final b in quote.bids) {
      bidMap[(b.price / tick).round()] = b.volume;
    }
    final orderMap = <int, List<OrderRecord>>{};
    for (final o in workingOrders) {
      final k = (o.price / tick).round();
      orderMap.putIfAbsent(k, () => []).add(o);
    }

    // 未排队的隐藏单（条件/预埋/网格待触发/竞价待挂，到该价位附近才挂，且可能躲单调整）
    final hiddenBuyMap = <int, int>{};
    final hiddenSellMap = <int, int>{};
    bool hasWorkingSideAt(int k, String side) {
      final list = orderMap[k];
      if (list == null) return false;
      return list.any((o) => o.side == side);
    }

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
      if (!g.active) continue;
      final isLong = g.direction == 'Long';
      final openSide = isLong ? 'Buy' : 'Sell';
      final closeSide = isLong ? 'Sell' : 'Buy';
      final held = g.entries.fold<int>(0, (s, e) => s + e.volume);
      if (g.nextOpenPrice > 0 && held + g.lotsPerOrder <= g.planLots) {
        final inBand = (g.pxFloor == null || g.nextOpenPrice >= g.pxFloor!) &&
            (g.pxCeil == null || g.nextOpenPrice <= g.pxCeil!);
        if (inBand) {
          final k = (g.nextOpenPrice / tick).round();
          if (!hasWorkingSideAt(k, openSide)) {
            if (openSide == 'Buy') {
              hiddenBuyMap[k] = (hiddenBuyMap[k] ?? 0) + g.lotsPerOrder;
            } else {
              hiddenSellMap[k] = (hiddenSellMap[k] ?? 0) + g.lotsPerOrder;
            }
          }
        }
      }
      for (final e in g.entries) {
        if (e.targetClosePrice > 0 && e.volume > 0) {
          final k = (e.targetClosePrice / tick).round();
          if (!hasWorkingSideAt(k, closeSide)) {
            if (closeSide == 'Buy') {
              hiddenBuyMap[k] = (hiddenBuyMap[k] ?? 0) + e.volume;
            } else {
              hiddenSellMap[k] = (hiddenSellMap[k] ?? 0) + e.volume;
            }
          }
        }
      }
    }
    final na = ctrl.nightAuction;
    if (na.running) {
      final shortSym = sym.contains('.') ? sym.split('.').last : sym;
      for (final item in na.items) {
        final itemShort = item.symbol.contains('.') ? item.symbol.split('.').last : item.symbol;
        if (itemShort != shortSym || !item.enabled || item.finished) continue;
        for (final l in item.effectiveLadders(na.levels, na.step)) {
          if (l.price == null || l.lots <= 0 || l.status != '待挂') continue;
          final k = (l.price! / tick).round();
          if (l.side.toUpperCase() == 'BUY') {
            hiddenBuyMap[k] = (hiddenBuyMap[k] ?? 0) + l.lots;
          } else {
            hiddenSellMap[k] = (hiddenSellMap[k] ?? 0) + l.lots;
          }
        }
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
                    // 价格阶梯行
                    for (final px in rows)
                      Builder(
                        builder: (context) {
                          final key = (px / tick).round();
                          final isLast = key == lastKey;
                          final isAskSide = px > quote.lastPrice + tick * 0.1;
                          final isBidSide = px <= quote.lastPrice + tick * 0.1;
                          final aVol = askMap[key] ?? 0;
                          final bVol = bidMap[key] ?? 0;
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
