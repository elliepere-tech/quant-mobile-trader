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

  void _fireOrder(String side, String offset) {
    final limitPrice = _priceMode == 'Limit'
        ? (double.tryParse(_priceCtrl.text) ?? widget.controller.currentQuote.lastPrice)
        : null;
    final err = widget.controller.submitOrder(
      side: side,
      offset: offset,
      priceMode: _priceMode,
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
          // Price mode selector
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'Counterparty',
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('对手价', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 10.5)),
                ),
              ),
              ButtonSegment(
                value: 'Queue',
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('排队价', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 10.5)),
                ),
              ),
              ButtonSegment(
                value: 'Limit',
                label: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('限价', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 10.5)),
                ),
              ),
            ],
            selected: {_priceMode},
            onSelectionChanged: (s) => setState(() {
              _priceMode = s.first;
              if (_priceMode == 'Limit' && _priceCtrl.text.isEmpty) {
                _priceCtrl.text = quote.lastPrice.toStringAsFixed(quote.lastPrice >= 1000 ? 1 : 2);
              }
            }),
            showSelectedIcon: false,
            style: ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 2, vertical: 4)),
            ),
          ),
          const SizedBox(height: 8),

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
                    contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                    hintText: _priceMode == 'Counterparty' ? '对手价' : '排队价',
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
          const SizedBox(height: 8),

          // Volume selector
          Row(
            children: [
              Text('手数', style: TextStyle(fontSize: 12, color: pal.textSecondary)),
              const SizedBox(width: 6),
              for (final preset in [1, 2, 5, 10])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: InkWell(
                      onTap: () => setState(() => _volume = preset),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _volume == preset
                              ? const Color(0xFF2962FF)
                              : pal.cardBg2,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '$preset',
                          style: TextStyle(
                            fontSize: 12,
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
          const SizedBox(height: 10),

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
                  subtitle: '卖平',
                  color: const Color(0xFF5D4037),
                  onTap: () => _fireOrder('Sell', 'Close'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _orderActionButton(
                  title: '平空',
                  subtitle: '买平',
                  color: const Color(0xFF37474F),
                  onTap: () => _fireOrder('Buy', 'Close'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => widget.controller.closeAll(symbol: widget.controller.selectedSymbol),
            icon: const Icon(Icons.flash_on, size: 14),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('当前合约一键全平', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11)),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFFFB74D),
              side: const BorderSide(color: Color(0xFF423A27)),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              visualDensity: VisualDensity.compact,
            ),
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
