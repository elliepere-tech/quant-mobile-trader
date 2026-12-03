import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';

class OrderBookPanel extends StatelessWidget {
  final QuoteTick quote;
  final ValueChanged<double> onSelectPrice;

  const OrderBookPanel({
    super.key,
    required this.quote,
    required this.onSelectPrice,
  });

  @override
  Widget build(BuildContext context) {
    final asksDesc = quote.asks.reversed.toList();
    final bids = quote.bids;
    final maxVol = max(
      1,
      [...asksDesc, ...bids].map((e) => e.volume).fold<int>(1, max),
    );

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF23293A)),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('五档盘口(点价)', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
              Text('挂单量', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
            ],
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < asksDesc.length; i++)
            _buildRow(
              label: '卖${asksDesc.length - i}',
              level: asksDesc[i],
              maxVol: maxVol,
              color: const Color(0xFF26A69A),
            ),
          const Divider(height: 10, color: Color(0xFF23293A)),
          for (var i = 0; i < bids.length; i++)
            _buildRow(
              label: '买${i + 1}',
              level: bids[i],
              maxVol: maxVol,
              color: const Color(0xFFEF5350),
            ),
        ],
      ),
    );
  }

  Widget _buildRow({
    required String label,
    required PriceLevel level,
    required int maxVol,
    required Color color,
  }) {
    final ratio = (level.volume / maxVol).clamp(0.05, 1.0);
    return InkWell(
      onTap: () => onSelectPrice(level.price),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2.5),
        child: Stack(
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  height: 18,
                  color: color.withOpacity(0.14),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
                Text(
                  level.price.toStringAsFixed(level.price >= 1000 ? 1 : 2),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  '${level.volume}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.white70,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
