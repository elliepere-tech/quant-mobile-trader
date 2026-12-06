import 'package:flutter/material.dart';

import '../services/trading_bridge.dart';

class QuickOrderPanel extends StatefulWidget {
  final TradingController controller;

  const QuickOrderPanel({super.key, required this.controller});

  @override
  State<QuickOrderPanel> createState() => _QuickOrderPanelState();
}

class _QuickOrderPanelState extends State<QuickOrderPanel> {
  String _priceMode = 'Counterparty'; // Counterparty | Queue | Limit
  int _volume = 1;
  final TextEditingController _priceCtrl = TextEditingController();

  @override
  void didUpdateWidget(covariant QuickOrderPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final picked = widget.controller.selectedLimitPrice;
    if (picked != null) {
      _priceCtrl.text = picked.toStringAsFixed(picked >= 1000 ? 1 : 2);
      _priceMode = 'Limit';
    }
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  void _stepPrice(double delta) {
    final inst = widget.controller.currentInstrument;
    final current = double.tryParse(_priceCtrl.text) ?? widget.controller.currentQuote.lastPrice;
    final next = (current + delta * inst.tickSize).clamp(inst.tickSize, 1e9);
    setState(() {
      _priceMode = 'Limit';
      _priceCtrl.text = next.toStringAsFixed(next >= 1000 ? 1 : 2);
    });
  }

  void _stepVolume(int delta) {
    setState(() {
      _volume = (_volume + delta).clamp(1, 500);
    });
  }

  void _fireOrder(String side, String offset) {
    final quote = widget.controller.currentQuote;
    final effectiveMode = _priceMode == 'Last' ? 'Limit' : _priceMode;
    final limitPrice = _priceMode == 'Limit'
        ? (double.tryParse(_priceCtrl.text) ?? quote.lastPrice)
        : (_priceMode == 'Last' ? quote.lastPrice : null);
    final err = widget.controller.submitOrder(
      side: side,
      offset: offset,
      priceMode: effectiveMode,
      limitPrice: limitPrice,
      volume: _volume,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1400),
        backgroundColor: err == null ? const Color(0xFF1F2B3D) : const Color(0xFFB71C1C),
        content: Text(
          err ?? '已委托: ${side == 'Buy' ? '买' : '卖'}${offset == 'Open' ? '开' : '平'} $_volume 手',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final quote = widget.controller.currentQuote;
    final ask1 = quote.asks.isNotEmpty ? quote.asks.first.price : quote.lastPrice;
    final bid1 = quote.bids.isNotEmpty ? quote.bids.first.price : quote.lastPrice;

    final pal = widget.controller.palette;
    return Container(
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 无限易价格模式：对手 / 排队 / 最新 / 限价
          Row(
            children: [
              for (final m in [
                ('Counterparty', '对手'),
                ('Queue', '排队'),
                ('Last', '最新'),
                ('Limit', '限价'),
              ])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: InkWell(
                      onTap: () => setState(() {
                        _priceMode = m.$1;
                        if (_priceMode == 'Limit' && _priceCtrl.text.isEmpty) {
                          _priceCtrl.text = quote.lastPrice.toStringAsFixed(quote.lastPrice >= 1000 ? 1 : 2);
                        }
                      }),
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _priceMode == m.$1 ? const Color(0xFF2962FF) : pal.cardBg2,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: _priceMode == m.$1 ? const Color(0xFF2962FF) : pal.border,
                          ),
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            m.$2,
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: _priceMode == m.$1 ? Colors.white : pal.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),

          // Limit price stepper
          Row(
            children: [
              _miniIconBtn(Icons.remove, () => _stepPrice(-1)),
              const SizedBox(width: 4),
              Expanded(
                child: TextField(
                  controller: _priceCtrl,
                  enabled: _priceMode == 'Limit',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: pal.textPrimary),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
                    hintText: _priceMode == 'Counterparty'
                        ? '对手价'
                        : (_priceMode == 'Queue' ? '排队价' : '最新价 ${quote.lastPrice.toStringAsFixed(quote.lastPrice >= 1000 ? 1 : 2)}'),
                    filled: true,
                    fillColor: pal.cardBg2,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _miniIconBtn(Icons.add, () => _stepPrice(1)),
            ],
          ),
          const SizedBox(height: 6),

          // Volume stepper + quick presets
          Row(
            children: [
              _miniIconBtn(Icons.remove, () => _stepVolume(-1)),
              Expanded(
                child: Text(
                  '$_volume 手',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                ),
              ),
              _miniIconBtn(Icons.add, () => _stepVolume(1)),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              for (final preset in [1, 2, 5, 10, 20])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: InkWell(
                      onTap: () => setState(() => _volume = preset),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _volume == preset
                              ? const Color(0xFF2962FF)
                              : pal.cardBg2,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '$preset',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _volume == preset ? Colors.white : pal.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // InfiniTrader-style quick 4-key order buttons
          Row(
            children: [
              Expanded(
                child: _orderActionButton(
                  title: '买多',
                  subtitle: ask1.toStringAsFixed(ask1 >= 1000 ? 1 : 2),
                  color: const Color(0xFFD32F2F),
                  onTap: () => _fireOrder('Buy', 'Open'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _orderActionButton(
                  title: '卖空',
                  subtitle: bid1.toStringAsFixed(bid1 >= 1000 ? 1 : 2),
                  color: const Color(0xFF00897B),
                  onTap: () => _fireOrder('Sell', 'Open'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _orderActionButton(
                  title: '平多',
                  subtitle: '卖平 ${bid1.toStringAsFixed(bid1 >= 1000 ? 1 : 2)}',
                  color: const Color(0xFF5D4037),
                  onTap: () => _fireOrder('Sell', 'Close'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _orderActionButton(
                  title: '平空',
                  subtitle: '买平 ${ask1.toStringAsFixed(ask1 >= 1000 ? 1 : 2)}',
                  color: const Color(0xFF37474F),
                  onTap: () => _fireOrder('Buy', 'Close'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    final sym = widget.controller.selectedSymbol;
                    final working = widget.controller.snapshot.orders
                        .where((o) => o.symbol == sym && o.status == 'Working')
                        .toList();
                    for (final o in working) {
                      widget.controller.cancelOrder(o.id);
                    }
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        duration: const Duration(milliseconds: 1100),
                        content: Text(working.isEmpty ? '当前合约无挂单' : '已撤 ${working.length} 笔挂单'),
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF93C5FD),
                    side: BorderSide(color: pal.border),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('全撤', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: () => widget.controller.closeAll(symbol: widget.controller.selectedSymbol),
                  icon: const Icon(Icons.flash_on, size: 13),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('一键全平', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11)),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFFB74D),
                    side: const BorderSide(color: Color(0xFF423A27)),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniIconBtn(IconData icon, VoidCallback onTap) {
    final pal = widget.controller.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: pal.cardBg2,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(icon, size: 16, color: pal.textPrimary),
      ),
    );
  }

  Widget _orderActionButton({
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(title, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(subtitle, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 10, color: Colors.white70)),
          ),
        ],
      ),
    );
  }
}
