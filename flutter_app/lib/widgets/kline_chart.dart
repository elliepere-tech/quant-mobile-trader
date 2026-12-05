import 'dart:math';

import 'package:flutter/material.dart';

import '../models/app_theme.dart';
import '../models/trading_models.dart';

class KlineChart extends StatelessWidget {
  final List<KlineBar> bars;
  final List<GridStrategy> activeGrids;
  final List<AdvancedGridStrategy> activeAdvancedGrids;
  final double lastPrice;
  final AppPalette palette;

  const KlineChart({
    super.key,
    required this.bars,
    required this.activeGrids,
    this.activeAdvancedGrids = const [],
    required this.lastPrice,
    this.palette = AppPalette.midnightGray,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 210,
      decoration: BoxDecoration(
        color: palette.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      padding: const EdgeInsets.fromLTRB(8, 10, 56, 10),
      child: CustomPaint(
        size: Size.infinite,
        painter: _KlinePainter(
          bars: bars,
          activeGrids: activeGrids,
          activeAdvancedGrids: activeAdvancedGrids,
          lastPrice: lastPrice,
          palette: palette,
        ),
      ),
    );
  }
}

class _KlinePainter extends CustomPainter {
  final List<KlineBar> bars;
  final List<GridStrategy> activeGrids;
  final List<AdvancedGridStrategy> activeAdvancedGrids;
  final double lastPrice;
  final AppPalette palette;

  _KlinePainter({
    required this.bars,
    required this.activeGrids,
    required this.activeAdvancedGrids,
    required this.lastPrice,
    required this.palette,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;

    final visible = bars.length > 48 ? bars.sublist(bars.length - 48) : bars;
    var minP = visible.map((b) => b.low).reduce(min);
    var maxP = visible.map((b) => b.high).reduce(max);

    for (final g in activeGrids.where((g) => g.active)) {
      minP = min(minP, g.lowerPrice);
      maxP = max(maxP, g.upperPrice);
    }

    final pad = max((maxP - minP) * 0.08, 1.0);
    minP -= pad;
    maxP += pad;
    final range = max(maxP - minP, 0.0001);

    double yOf(double price) => size.height - ((price - minP) / range) * size.height;

    // Background horizontal grid lines & price labels
    final bgLinePaint = Paint()
      ..color = palette.chartGrid
      ..strokeWidth = 0.8;

    for (var i = 0; i <= 4; i++) {
      final y = size.height * (i / 4);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), bgLinePaint);
      final p = maxP - range * (i / 4);
      final tp = TextPainter(
        text: TextSpan(
          text: p.toStringAsFixed(p >= 1000 ? 1 : 2),
          style: TextStyle(color: palette.textSecondary, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width + 6, y - 6));
    }

    // Active grid strategy overlay lines
    for (final g in activeGrids.where((g) => g.active)) {
      for (final lv in g.levels) {
        final y = yOf(lv.price);
        if (y < 0 || y > size.height) continue;
        final paint = Paint()
          ..color = lv.hasPosition
              ? const Color(0xFFFFB74D).withOpacity(0.85)
              : const Color(0xFF4FC3F7).withOpacity(0.35)
          ..strokeWidth = lv.hasPosition ? 1.3 : 0.8;
        _drawDashedLine(canvas, Offset(0, y), Offset(size.width, y), paint);
      }
    }

    // Active advanced dynamic grid overlay lines (next open & pending target closes)
    for (final g in activeAdvancedGrids.where((g) => g.active)) {
      final openY = yOf(g.nextOpenPrice);
      if (openY >= 0 && openY <= size.height) {
        final openPaint = Paint()
          ..color = const Color(0xFF4FC3F7).withOpacity(0.75)
          ..strokeWidth = 1.1;
        _drawDashedLine(canvas, Offset(0, openY), Offset(size.width, openY), openPaint);
      }
      for (final e in g.entries) {
        final closeY = yOf(e.targetClosePrice);
        if (closeY >= 0 && closeY <= size.height) {
          final closePaint = Paint()
            ..color = const Color(0xFFFFB74D).withOpacity(0.9)
            ..strokeWidth = 1.2;
          _drawDashedLine(canvas, Offset(0, closeY), Offset(size.width, closeY), closePaint);
        }
      }
    }

    // Candlesticks (China futures convention: Red = Up, Green = Down)
    final stepX = size.width / visible.length;
    final bodyW = max(stepX * 0.62, 2.0);
    const upColor = Color(0xFFEF5350);
    const downColor = Color(0xFF26A69A);

    for (var i = 0; i < visible.length; i++) {
      final b = visible[i];
      final cx = i * stepX + stepX / 2;
      final isUp = b.close >= b.open;
      final color = isUp ? upColor : downColor;
      final paint = Paint()
        ..color = color
        ..strokeWidth = 1.2;

      canvas.drawLine(Offset(cx, yOf(b.high)), Offset(cx, yOf(b.low)), paint);

      final top = yOf(max(b.open, b.close));
      final bottom = yOf(min(b.open, b.close));
      final rect = Rect.fromLTRB(
        cx - bodyW / 2,
        top,
        cx + bodyW / 2,
        max(bottom, top + 1.2),
      );
      canvas.drawRect(rect, paint);
    }

    // Current last price marker line
    final lastY = yOf(lastPrice).clamp(0.0, size.height);
    final lastPaint = Paint()
      ..color = const Color(0xFFFFCA28)
      ..strokeWidth = 1.0;
    _drawDashedLine(canvas, Offset(0, lastY), Offset(size.width, lastY), lastPaint);
  }

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    const dashW = 4.0;
    const gapW = 3.0;
    var x = start.dx;
    while (x < end.dx) {
      canvas.drawLine(
        Offset(x, start.dy),
        Offset(min(x + dashW, end.dx), end.dy),
        paint,
      );
      x += dashW + gapW;
    }
  }

  @override
  bool shouldRepaint(covariant _KlinePainter oldDelegate) => true;
}
