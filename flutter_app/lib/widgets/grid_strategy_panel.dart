import 'dart:math';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/trading_bridge.dart';

class GridStrategyPanel extends StatefulWidget {
  final TradingController controller;
  final bool nightAuctionOnly;

  const GridStrategyPanel({
    super.key,
    required this.controller,
    this.nightAuctionOnly = false,
  });

  @override
  State<GridStrategyPanel> createState() => _GridStrategyPanelState();
}

const String _nightAuctionEditId = '__NIGHT_AUCTION__';

class _GridStrategyPanelState extends State<GridStrategyPanel> {
  String? _editingId; // null = Strategy List view; non-null = click-to-edit detail view
  String? _expandedAuctionSymbol;
  final Set<String> _collapsedPairKeys = <String>{};
  Map<String, dynamic>? _lastBacktest;

  NightAuctionState? _auctionDraft;
  bool _auctionDirty = false;
  bool _auctionCfgExpanded = false;
  String _auctionSession = DateTime.now().hour < 9 ? 'morning' : 'night';
  bool _auctionSessionManual = false;
  final TextEditingController _naPlaceCtrl = TextEditingController();
  final TextEditingController _naOpenCtrl = TextEditingController();
  final TextEditingController _naDeadCtrl = TextEditingController();
  final TextEditingController _naStepCtrl = TextEditingController();
  final TextEditingController _naLevelsCtrl = TextEditingController();
  final TextEditingController _naExitsCtrl = TextEditingController();
  final TextEditingController _naSplitCtrl = TextEditingController();
  final TextEditingController _naNewSymCtrl = TextEditingController();
  final TextEditingController _floorCtrl = TextEditingController();
  final TextEditingController _ceilCtrl = TextEditingController();
  String? _lastBandStratId;

  @override
  void dispose() {
    _naPlaceCtrl.dispose();
    _naOpenCtrl.dispose();
    _naDeadCtrl.dispose();
    _naStepCtrl.dispose();
    _naLevelsCtrl.dispose();
    _naExitsCtrl.dispose();
    _naSplitCtrl.dispose();
    _naNewSymCtrl.dispose();
    _floorCtrl.dispose();
    _ceilCtrl.dispose();
    super.dispose();
  }

  void _setCtrlIfDiff(TextEditingController c, String val) {
    if (c.text != val) {
      c.text = val;
    }
  }

  void _syncAuctionControllers(NightAuctionState st) {
    _auctionDraft = st;
    _auctionDirty = false;
    _setCtrlIfDiff(_naPlaceCtrl, st.placeTime);
    _setCtrlIfDiff(_naOpenCtrl, st.openTime);
    _setCtrlIfDiff(_naDeadCtrl, '${st.deadlineSec}');
    _setCtrlIfDiff(_naStepCtrl, '${st.step}');
    _setCtrlIfDiff(_naLevelsCtrl, '${st.levels}');
    _setCtrlIfDiff(
      _naExitsCtrl,
      st.exits.map((e) => e == e.roundToDouble() ? '${e.toInt()}' : '$e').join(','),
    );
    _setCtrlIfDiff(_naSplitCtrl, st.split.join(','));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.nightAuctionOnly) {
      return _buildNightAuctionView(standalone: true);
    }
    if (_editingId == _nightAuctionEditId) {
      return _buildNightAuctionView();
    }
    final activeList = widget.controller.currentSymbolAdvancedGrids;
    if (_editingId != null) {
      final matches = activeList.where((g) => g.id == _editingId);
      if (matches.isNotEmpty) {
        return _buildEditorView(matches.first);
      }
      _editingId = null;
    }
    return _buildStrategyListView();
  }

  Widget _buildStrategyListView() {
    final selectedSym = widget.controller.selectedSymbol;
    final advGrids = widget.controller.currentSymbolAdvancedGrids;
    final basicGrids = widget.controller.currentSymbolGrids;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${selectedSym.contains('.') ? selectedSym.split('.').last : selectedSym} 可用策略 (${advGrids.length + basicGrids.length})',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: widget.controller.palette.textPrimary),
                    ),
                  ),
                  Text(
                    '策略版本 v${widget.controller.strategyVersion} · 单击改参',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: widget.controller.palette.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                messenger.showSnackBar(
                  const SnackBar(duration: Duration(milliseconds: 900), content: Text('正在热更新策略配置...')),
                );
                try {
                  final msg = await widget.controller.hotUpdateStrategies();
                  if (mounted) setState(() {});
                  messenger.showSnackBar(SnackBar(content: Text(msg)));
                } catch (e) {
                  messenger.showSnackBar(SnackBar(content: Text('$e')));
                }
              },
              icon: const Icon(Icons.bolt, size: 14),
              label: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('热更新策略', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11)),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF4FC3F7),
                side: const BorderSide(color: Color(0xFF264170)),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _buildReconciliationCard(),
        if (advGrids.isEmpty && basicGrids.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Center(
              child: Text(
                '当前合约暂无已维护策略',
                style: TextStyle(color: widget.controller.palette.textSecondary, fontSize: 13),
              ),
            ),
          ),
        ..._buildGroupedAdvCards(advGrids),
        for (final g in basicGrids) _buildBasicListCard(g),
      ],
    );
  }

  Widget _buildReconciliationCard() {
    final pal = widget.controller.palette;
    final sym = widget.controller.selectedSymbol;
    final advGrids = widget.controller.currentSymbolAdvancedGrids;
    final stratLong = advGrids
        .where((g) => g.direction == 'Long')
        .fold<int>(0, (s, g) => s + g.heldLots);
    final stratShort = advGrids
        .where((g) => g.direction == 'Short')
        .fold<int>(0, (s, g) => s + g.heldLots);
    var acctLong = 0;
    var acctShort = 0;
    for (final p in widget.controller.snapshot.positions) {
      if (p.symbol == sym) {
        if (p.direction == 'Long') {
          acctLong += p.volume;
        } else {
          acctShort += p.volume;
        }
      }
    }
    final workingOrders = widget.controller.snapshot.orders
        .where((o) => o.symbol == sym && o.status == 'Working')
        .length;
    final matched = stratLong == acctLong && stratShort == acctShort;
    final isCloud = widget.controller.isTqConnected;
    final isLive = widget.controller.isLiveAccount;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isCloud
              ? (matched ? const Color(0xFF22C55E).withOpacity(0.5) : const Color(0xFFF59E0B).withOpacity(0.7))
              : pal.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isCloud ? Icons.sync : Icons.phone_android,
                size: 14,
                color: isCloud ? const Color(0xFF4ADE80) : const Color(0xFF38BDF8),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  isCloud
                      ? '云端同步 · 动态网格'
                      : '手机本地策略引擎（未上云）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: (matched ? const Color(0xFF22C55E) : const Color(0xFFF59E0B)).withOpacity(0.16),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  matched ? '账实一致' : '持仓差异',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: matched ? const Color(0xFF4ADE80) : const Color(0xFFFBBF24),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  decoration: BoxDecoration(
                    color: pal.cardBg2,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '策略 多$stratLong/空$stratShort',
                      maxLines: 1,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  decoration: BoxDecoration(
                    color: pal.cardBg2,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '账户 多$acctLong/空$acctShort',
                      maxLines: 1,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: pal.textPrimary),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: pal.cardBg2,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '在途$workingOrders笔',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isLive ? const Color(0xFFEF4444) : const Color(0xFF0EA5E9),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _pairBaseKey(AdvancedGridStrategy g) {
    if (g.id.endsWith('_LONG')) return g.id.substring(0, g.id.length - 5);
    if (g.id.endsWith('_SHORT')) return g.id.substring(0, g.id.length - 6);
    return '${g.symbol}__${g.planLots}';
  }

  List<Widget> _buildGroupedAdvCards(List<AdvancedGridStrategy> advGrids) {
    final Map<String, List<AdvancedGridStrategy>> buckets = {};
    final List<String> order = [];
    for (final g in advGrids) {
      final k = _pairBaseKey(g);
      if (!buckets.containsKey(k)) {
        buckets[k] = [];
        order.add(k);
      }
      buckets[k]!.add(g);
    }
    final List<Widget> widgets = [];
    for (final k in order) {
      final list = buckets[k]!;
      AdvancedGridStrategy? longG;
      AdvancedGridStrategy? shortG;
      for (final g in list) {
        if (g.direction == 'Long') {
          longG ??= g;
        } else if (g.direction == 'Short') {
          shortG ??= g;
        }
      }
      if (list.length == 2 && longG != null && shortG != null) {
        widgets.add(_buildBidirectionalPairCard(k, longG, shortG));
      } else {
        for (final g in list) {
          widgets.add(_buildStrategyListCard(g));
        }
      }
    }
    return widgets;
  }

  Widget _buildBidirectionalPairCard(
    String pairKey,
    AdvancedGridStrategy longG,
    AdvancedGridStrategy shortG,
  ) {
    final pal = widget.controller.palette;
    final collapsed = _collapsedPairKeys.contains(pairKey);
    final anyActive = longG.active || shortG.active;
    final bothActive = longG.active && shortG.active;
    final shortSym = longG.symbol.contains('.') ? longG.symbol.split('.').last : longG.symbol;
    final qMatch = widget.controller.snapshot.quotes.where((q) => q.symbol == longG.symbol);
    final q = qMatch.isNotEmpty ? qMatch.first : null;
    final lastStr = q != null ? q.lastPrice.toStringAsFixed(0) : '--';
    final bidStr = (q != null && q.bids.isNotEmpty) ? q.bids.first.price.toStringAsFixed(0) : '--';
    final askStr = (q != null && q.asks.isNotEmpty) ? q.asks.first.price.toStringAsFixed(0) : '--';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: anyActive ? const Color(0xFF2563EB).withOpacity(0.65) : pal.border,
          width: anyActive ? 1.3 : 1.0,
        ),
        boxShadow: pal.isLight
            ? [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: const Offset(0, 2))]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    shortSym,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 0.2, color: pal.textPrimary),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () {
                  final target = !bothActive;
                  widget.controller.toggleAdvancedGrid(longG.id, active: target);
                  widget.controller.toggleAdvancedGrid(shortG.id, active: target);
                },
                style: ElevatedButton.styleFrom(
                  elevation: 0,
                  backgroundColor: bothActive ? const Color(0xFF475569) : const Color(0xFF2563EB),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: Text(
                  bothActive ? '双向停止' : '双向启动',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 5),
              Builder(builder: (context) {
                final pairAllWeather = bothActive && longG.keepActiveAfterClose && shortG.keepActiveAfterClose;
                return OutlinedButton(
                  onPressed: bothActive
                      ? () {
                          final next = !pairAllWeather;
                          widget.controller.updateAdvancedGrid(longG.id, longG.copyWith(keepActiveAfterClose: next));
                          widget.controller.updateAdvancedGrid(shortG.id, shortG.copyWith(keepActiveAfterClose: next));
                        }
                      : null,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: pairAllWeather ? const Color(0xFF0284C7) : pal.cardBg2,
                    disabledBackgroundColor: pal.cardBg2,
                    foregroundColor: pairAllWeather ? Colors.white : pal.textPrimary,
                    disabledForegroundColor: pal.textSecondary.withOpacity(0.65),
                    side: BorderSide(color: pairAllWeather ? const Color(0xFF38BDF8) : pal.border),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(
                    pairAllWeather ? '⚡全天候 ✓' : '⚡全天候',
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                );
              }),
              const SizedBox(width: 5),
              OutlinedButton(
                onPressed: () => setState(() {
                  if (collapsed) {
                    _collapsedPairKeys.remove(pairKey);
                  } else {
                    _collapsedPairKeys.add(pairKey);
                  }
                }),
                style: OutlinedButton.styleFrom(
                  backgroundColor: pal.cardBg2,
                  foregroundColor: pal.textSecondary,
                  side: BorderSide(color: pal.border),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  minimumSize: const Size(28, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: Icon(collapsed ? Icons.expand_more : Icons.expand_less, size: 16),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: pal.cardBg2.withOpacity(0.75),
              borderRadius: BorderRadius.circular(7),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Builder(
                builder: (ctx) {
                  final mult = widget.controller.snapshot.instruments
                      .where((i) => i.symbol == longG.symbol)
                      .map((i) => i.multiplier)
                      .fold<double>(1.0, (_, m) => m);
                  final pxNow = q?.lastPrice ?? 0.0;
                  final realCny = ((longG.realizedPoints + shortG.realizedPoints) * mult).round();
                  final unrPtsL = pxNow > 0
                      ? longG.entries.fold<double>(0.0, (a, e) => a + (pxNow - e.entryPrice) * e.volume)
                      : 0.0;
                  final unrPtsS = pxNow > 0
                      ? shortG.entries.fold<double>(0.0, (a, e) => a + (e.entryPrice - pxNow) * e.volume)
                      : 0.0;
                  final unrCny = ((unrPtsL + unrPtsS) * mult).round();
                  final totCny = realCny + unrCny;
                  String fmt(int v) => v >= 0 ? '+¥$v' : '-¥${v.abs()}';
                  Color clr(int v) => v >= 0 ? const Color(0xFF4ADE80) : const Color(0xFFF87171);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '现价 $lastStr ($bidStr/$askStr) · 持仓 多${longG.heldLots}/空${shortG.heldLots}手',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: pal.textSecondary),
                      ),
                      const SizedBox(height: 2),
                      RichText(
                        maxLines: 1,
                        text: TextSpan(
                          style: TextStyle(fontSize: 11, color: pal.textSecondary),
                          children: [
                            const TextSpan(text: '平仓 '),
                            TextSpan(text: fmt(realCny), style: TextStyle(color: clr(realCny), fontWeight: FontWeight.bold)),
                            const TextSpan(text: ' · 持仓 '),
                            TextSpan(text: fmt(unrCny), style: TextStyle(color: clr(unrCny), fontWeight: FontWeight.bold)),
                            const TextSpan(text: ' · 总收益 '),
                            TextSpan(text: fmt(totCny), style: TextStyle(color: clr(totCny), fontWeight: FontWeight.bold)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (!collapsed) ...[
            const SizedBox(height: 10),
            _buildPairLegTile(longG, shortSym, true),
            const SizedBox(height: 8),
            _buildPairLegTile(shortG, shortSym, false),
          ],
        ],
      ),
    );
  }

  Widget _buildPairLegTile(AdvancedGridStrategy g, String shortSym, bool isLong) {
    final pal = widget.controller.palette;
    return InkWell(
      onTap: () => setState(() {
        _editingId = g.id;
        _lastBacktest = null;
      }),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: pal.isLight ? const Color(0xFFF8FAFC) : pal.scaffoldBg.withOpacity(0.6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: g.active ? const Color(0xFF38BDF8).withOpacity(0.65) : pal.border.withOpacity(0.75),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: isLong ? const Color(0xFFDC2626) : const Color(0xFF10B981),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    isLong ? '做多' : '做空',
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => widget.controller.toggleAdvancedGrid(g.id, active: !g.active),
                  borderRadius: BorderRadius.circular(5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: g.active ? const Color(0xFF14532D) : const Color(0xFF334155),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      g.active ? '■ 停止' : '▶ 启动',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$shortSym ${isLong ? '多' : '空'}',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: pal.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (g.active && (g.flowHoldRemSec != null ? g.flowHoldRemSec! > 0 : (g.lastEvent.contains('躲避') || g.lastEvent.contains('躲单')))) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withOpacity(0.18),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFFF59E0B).withOpacity(0.65)),
                    ),
                    child: Text(
                      '🛡 躲单中${(g.flowHoldRemSec ?? 0) > 0 ? ' ${g.flowHoldRemSec}s' : ''}',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24)),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                const Text(
                  '改参 ›',
                  style: TextStyle(fontSize: 12, color: Color(0xFF38BDF8), fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Builder(
                builder: (ctx) {
                  final mult = widget.controller.snapshot.instruments
                      .where((i) => i.symbol == g.symbol)
                      .map((i) => i.multiplier)
                      .fold<double>(1.0, (_, m) => m);
                  final poolStr = g.rollNeedPts > 0
                      ? '${g.rollAccPts.toStringAsFixed(0)}/${g.rollNeedPts.toStringAsFixed(0)}点'
                      : '${g.rollAccPts.toStringAsFixed(0)}点';
                  return RichText(
                    maxLines: 1,
                    text: TextSpan(
                      style: TextStyle(fontSize: 11, color: pal.textSecondary),
                      children: [
                        TextSpan(text: '${g.heldLots}/${g.planLots}手 · 格距${g.effectiveStepTicks} · 止盈${g.activeSellGap}/${g.activeBuyGap} · 轮次${g.pairCount} · '),
                        TextSpan(
                          text: '移单池 $poolStr',
                          style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 4),
            if (g.optLots > 0 || g.optSymbol.isNotEmpty) ...[
              Text(
                '配套期权: ${g.optSymbol.isEmpty ? '未指定' : g.optSymbol.split('.').last} · ${g.optLots}手',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFFBBF24)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 3),
            ],
            _buildPendingLine(g),
          ],
        ),
      ),
    );
  }

  Widget _buildPendingLine(AdvancedGridStrategy g) {
    final pal = widget.controller.palette;
    final isLong = g.direction == 'Long';
    final tick = widget.controller.snapshot.instruments
        .where((i) => i.symbol == g.symbol)
        .map((i) => i.tickSize)
        .fold<double>(1.0, (_, t) => t);
    final dec = tick < 1.0 ? 1 : 0;
    final openStr = g.nextOpenPrice > 0 ? g.nextOpenPrice.toStringAsFixed(dec) : '--';
    final tps = g.entries.map((e) => e.targetClosePrice).toList()
      ..sort((a, b) => isLong ? a.compareTo(b) : b.compareTo(a));
    final tpText = tps.isEmpty ? '无' : tps.take(3).map((p) => p.toStringAsFixed(dec)).join(' / ');
    final tpColor = isLong ? const Color(0xFF26A69A) : const Color(0xFFEF5350);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: RichText(
        maxLines: 1,
        text: TextSpan(
          style: TextStyle(fontSize: 11, color: pal.textSecondary),
          children: [
            const TextSpan(text: '待开: '),
            TextSpan(
              text: openStr,
              style: TextStyle(color: pal.textPrimary, fontWeight: FontWeight.w600),
            ),
            TextSpan(text: ' · 待平(${g.entries.length}手): '),
            TextSpan(
              text: tpText,
              style: TextStyle(color: tps.isEmpty ? pal.textSecondary : tpColor, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStrategyListCard(AdvancedGridStrategy g) {
    final pal = widget.controller.palette;
    final isLong = g.direction == 'Long';
    final pnlColor = g.realizedPoints >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);

    return InkWell(
      onTap: () => setState(() {
        _editingId = g.id;
        _lastBacktest = null;
      }),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: pal.cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: g.active ? const Color(0xFF4FC3F7).withOpacity(0.6) : pal.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isLong ? const Color(0xFF7F1D1D) : const Color(0xFF064E3B),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(isLong ? '动态做多' : '动态做空', style: const TextStyle(fontSize: 10, color: Colors.white)),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: g.active ? const Color(0xFF14532D) : const Color(0xFF3F3F46),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(g.active ? '运行中' : '已停止', style: const TextStyle(fontSize: 10, color: Colors.white)),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => widget.controller.updateAdvancedGrid(
                    g.id,
                    g.copyWith(keepActiveAfterClose: !g.keepActiveAfterClose),
                  ),
                  borderRadius: BorderRadius.circular(5),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: g.keepActiveAfterClose ? const Color(0xFF1D4ED8) : const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: g.keepActiveAfterClose ? const Color(0xFF60A5FA) : const Color(0xFF475569),
                      ),
                    ),
                    child: Text(
                      g.keepActiveAfterClose ? '全天候' : '常规',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: g.keepActiveAfterClose ? Colors.white : pal.textSecondary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    g.name,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: pal.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                SizedBox(
                  height: 24,
                  child: Transform.scale(
                    scale: 0.72,
                    child: Switch(
                      value: g.active,
                      activeColor: const Color(0xFF4ADE80),
                      onChanged: (val) => widget.controller.toggleAdvancedGrid(g.id, active: val),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const Text('改参 ›', style: TextStyle(fontSize: 12, color: Color(0xFF0284C7))),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '${g.symbol} · 计划 ${g.heldLots}/${g.planLots}手 · 间距 ${g.effectiveStepTicks}点 · 档位 ${g.gearLabel} · 移单池 ${g.rollAccPts.toStringAsFixed(0)}点 · 轮次 ${g.pairCount}',
                maxLines: 1,
                style: TextStyle(fontSize: 11, color: pal.textSecondary),
              ),
            ),
            const SizedBox(height: 4),
            if (g.optLots > 0 || g.optSymbol.isNotEmpty) ...[
              Text(
                '配套期权: ${g.optSymbol.isEmpty ? '未指定' : g.optSymbol.split('.').last} · ${g.optLots}手',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFFFBBF24)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 3),
            ],
            _buildPendingLine(g),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    g.lastEvent,
                    style: const TextStyle(fontSize: 11, color: Color(0xFFFFCA28)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${g.realizedPoints >= 0 ? '+' : ''}${g.realizedPoints.toStringAsFixed(1)}点',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: pnlColor),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasicListCard(GridStrategy g) {
    final pal = widget.controller.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${g.name} (${g.symbol})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: pal.textPrimary)),
                Text(
                  '区间 ${g.lowerPrice.toStringAsFixed(1)}~${g.upperPrice.toStringAsFixed(1)} · ${g.gridCount}格',
                  style: TextStyle(fontSize: 11, color: pal.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(g.active ? Icons.pause_circle_outline : Icons.play_circle_outline, color: pal.textPrimary),
            onPressed: () => widget.controller.toggleGrid(g.id),
          ),
          IconButton(
            icon: Icon(Icons.delete_outline, color: pal.textSecondary),
            onPressed: () => widget.controller.deleteGrid(g.id),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorView(AdvancedGridStrategy g) {
    final pal = widget.controller.palette;
    final instruments = widget.controller.snapshot.instruments;
    final bs = max(1, g.sellGap);
    final bb = max(1, g.buyGap);
    final gearPreview = g.direction == 'Long'
        ? '$bs/$bb → $bs/${bb + 1} → ${max(1, bs - 1)}/${bb + 1} → ${max(1, bs - 2)}/${bb + 1} → ${max(1, bs - 2)}/${bb + 2}'
        : '$bs/$bb → ${bs + 1}/$bb → ${bs + 1}/${max(1, bb - 1)} → ${bs + 1}/${max(1, bb - 2)} → ${bs + 2}/${max(1, bb - 2)}';
    if (_lastBandStratId != g.id) {
      _lastBandStratId = g.id;
      _floorCtrl.text = g.pxFloor != null ? g.pxFloor!.toStringAsFixed(0) : '';
      _ceilCtrl.text = g.pxCeil != null ? g.pxCeil!.toStringAsFixed(0) : '';
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton.icon(
              onPressed: () => setState(() {
                _editingId = null;
                _lastBacktest = null;
              }),
              icon: const Icon(Icons.chevron_left, size: 18),
              label: const Text('返回策略列表', style: TextStyle(fontSize: 13)),
            ),
            Row(
              children: [
                ElevatedButton(
                  onPressed: () => widget.controller.toggleAdvancedGrid(g.id, active: !g.active),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: g.active ? const Color(0xFF37474F) : const Color(0xFF15803D),
                    foregroundColor: Colors.white,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(g.active ? '暂停' : '启动', style: const TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Color(0xFFEF5350)),
                  onPressed: () {
                    widget.controller.deleteAdvancedGrid(g.id);
                    setState(() => _editingId = null);
                  },
                ),
              ],
            ),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: widget.controller.palette.cardBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: widget.controller.palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Contract selector
              DropdownButtonFormField<String>(
                value: instruments.any((i) => i.symbol == g.symbol)
                    ? g.symbol
                    : instruments.first.symbol,
                dropdownColor: widget.controller.palette.cardBg2,
                decoration: const InputDecoration(
                  labelText: '交易合约',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: instruments
                    .map((i) => DropdownMenuItem(
                          value: i.symbol,
                          child: Text('${i.symbol} (${i.name})', style: const TextStyle(fontSize: 13)),
                        ))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    widget.controller.updateAdvancedGrid(g.id, g.copyWith(symbol: val));
                  }
                },
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: (g.direction == 'Long' ? const Color(0xFFEF4444) : const Color(0xFF10B981)).withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: (g.direction == 'Long' ? const Color(0xFFEF4444) : const Color(0xFF10B981)).withOpacity(0.45),
                  ),
                ),
                child: Text(
                  g.direction == 'Long' ? '策略方向：做多 (低吸高抛 · 固定)' : '策略方向：做空 (高抛低吸 · 固定)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: g.direction == 'Long' ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('计划持仓 (plan_lots)', style: TextStyle(fontSize: 12, color: pal.textSecondary)),
                        Text(
                          '${g.planLots} 手 (已持 ${g.heldLots}手)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: pal.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        for (final delta in const [-5, -1, 1, 5])
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(right: delta == 5 ? 0 : 6),
                              child: OutlinedButton(
                                onPressed: () {
                                  final nextPlan = (g.planLots + delta).clamp(1, 200).toInt();
                                  widget.controller.updateAdvancedGrid(
                                    g.id,
                                    g.copyWith(planLots: nextPlan),
                                    commit: true,
                                  );
                                },
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: pal.cardBg2,
                                  foregroundColor: delta < 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                                  side: BorderSide(color: pal.border),
                                  padding: const EdgeInsets.symmetric(vertical: 7),
                                  minimumSize: const Size(0, 32),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                ),
                                child: Text(
                                  delta > 0 ? '+$delta' : '$delta',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              _stepperRow(
                label: '每笔手数 (lots_per_order)',
                valueText: '${g.lotsPerOrder} 手',
                value: g.lotsPerOrder.clamp(1, 10).toInt(),
                min: 1,
                max: 10,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(lotsPerOrder: v),
                  commit: true,
                ),
              ),
              _stepperRow(
                label: '初始间距 (grid_step_points)',
                valueText: '${g.gridStepPoints} 点',
                value: g.gridStepPoints.clamp(1, 50).toInt(),
                min: 1,
                max: 50,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(gridStepPoints: v),
                  commit: true,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('随持仓自动调档 (gear_enable)', style: TextStyle(fontSize: 12)),
                subtitle: Text(gearPreview, style: const TextStyle(fontSize: 10, color: Color(0xFF8C96AD))),
                value: g.gearEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(gearEnable: v),
                ),
              ),
              _stepperRow(
                label: g.gearEnable ? '起始多单距 sell_gap' : '多单参数 sell_gap',
                valueText: '${g.sellGap} tick',
                value: g.sellGap.clamp(1, 60).toInt(),
                min: 1,
                max: 60,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(sellGap: v),
                  commit: true,
                ),
              ),
              _stepperRow(
                label: g.gearEnable ? '起始空单距 buy_gap' : '空单参数 buy_gap',
                valueText: '${g.buyGap} tick',
                value: g.buyGap.clamp(1, 60).toInt(),
                min: 1,
                max: 60,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(buyGap: v),
                  commit: true,
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('被套步长放大 (+1~+5 tick)', style: TextStyle(fontSize: 12)),
                subtitle: const Text(
                  '持仓 50/60/70/80/90% 逐步加宽开仓步长',
                  style: TextStyle(fontSize: 10, color: Color(0xFF8C96AD)),
                ),
                value: g.stepWidenEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(stepWidenEnable: v),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('满套/低仓滚动移单 (盈利池驱动)', style: TextStyle(fontSize: 12)),
                subtitle: Text(
                  '低仓<10% / 满仓≥90% 达标直接搬最浅套单（已移 ${g.rollCount}次 · 池 ${g.rollAccPts.toStringAsFixed(0)}/${g.rollNeedPts.toStringAsFixed(0)}点）',
                  style: const TextStyle(fontSize: 10, color: Color(0xFF8C96AD)),
                ),
                value: g.rollEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(rollEnable: v),
                ),
              ),
              if (g.rollEnable)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('盈利入池比例 (只拿多少%进移单池)', style: TextStyle(fontSize: 12, color: pal.textSecondary)),
                          Text(
                            '${g.rollDepositPct}%',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: pal.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          for (final pct in const [0, 25, 50, 75, 100])
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: pct == 100 ? 0 : 5),
                                child: OutlinedButton(
                                  onPressed: () => widget.controller.updateAdvancedGrid(
                                    g.id,
                                    g.copyWith(rollDepositPct: pct),
                                    commit: true,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: g.rollDepositPct == pct ? const Color(0xFF0284C7) : null,
                                    foregroundColor: g.rollDepositPct == pct ? Colors.white : pal.textPrimary,
                                    side: BorderSide(color: g.rollDepositPct == pct ? const Color(0xFF38BDF8) : pal.border),
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                  ),
                                  child: Text('$pct%', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('移单门槛比例 (0%=免池直接移单)', style: TextStyle(fontSize: 12, color: pal.textSecondary)),
                          Text(
                            '${g.rollPoolPct}%',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: pal.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          for (final pct in const [0, 25, 50, 75, 100])
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(right: pct == 100 ? 0 : 5),
                                child: OutlinedButton(
                                  onPressed: () => widget.controller.updateAdvancedGrid(
                                    g.id,
                                    g.copyWith(rollPoolPct: pct),
                                    commit: true,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: g.rollPoolPct == pct ? const Color(0xFF2563EB) : pal.cardBg2,
                                    foregroundColor: g.rollPoolPct == pct ? Colors.white : pal.textPrimary,
                                    side: BorderSide(
                                      color: g.rollPoolPct == pct ? const Color(0xFF3B82F6) : pal.border,
                                    ),
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    minimumSize: const Size(0, 30),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                  ),
                                  child: Text(
                                    '$pct%',
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('按交易时段自动停开 (日/夜盘)', style: TextStyle(fontSize: 12)),
                subtitle: Text(
                  '09:00-14:59 / 21:00-22:59(白银至02:29)，收盘前1分钟自动撤单待机并重置真空计时',
                  style: TextStyle(fontSize: 10, color: widget.controller.palette.textSecondary),
                ),
                value: g.autoSessionEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(autoSessionEnable: v),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('全天候收盘不停机 (次节自动接续)', style: TextStyle(fontSize: 12)),
                subtitle: Text(
                  '开启后收盘仅撤单待机、保留启动状态，下一交易节(21:01/09:01)自动恢复挂单',
                  style: TextStyle(fontSize: 10, color: widget.controller.palette.textSecondary),
                ),
                value: g.keepActiveAfterClose,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(keepActiveAfterClose: v),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('全仓位真空重排 (60s无成交 + 上下8t真空)', style: TextStyle(fontSize: 12)),
                subtitle: Text(
                  '只要未满仓(含40%~60%中仓)且上下8tick无单，拉远端开仓单至对手价成交接链；不动套单（已重排 ${g.rearrangeCount}次）',
                  style: TextStyle(fontSize: 10, color: widget.controller.palette.textSecondary),
                ),
                value: g.rearrangeEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(rearrangeEnable: v),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  '短线超买防追高 (15m RSI6≥78)${g.overboughtPaused ? " · 冻结追高" : ""}',
                  style: TextStyle(
                    fontSize: 12,
                    color: g.overboughtPaused ? const Color(0xFFF59E0B) : null,
                  ),
                ),
                subtitle: Text(
                  '15分钟RSI6≥78(做空≤22)时冻结真空重排与低仓追单，回落≤65恢复；不影响止盈与90%满仓移单',
                  style: TextStyle(fontSize: 10, color: widget.controller.palette.textSecondary),
                ),
                value: g.overboughtGuardEnable,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(overboughtGuardEnable: v),
                ),
              ),
              // 策略逻辑注释卡片
              Container(
                margin: const EdgeInsets.only(top: 6, bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: widget.controller.palette.cardBg2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: widget.controller.palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '📋 策略核心规则注释',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: widget.controller.palette.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '1. 链式挂单：开仓优先跳3格+单价硬上限<=2笔，止盈同价合并排队<=3笔（满3笔外推1t），平仓后再链式回补。\n'
                      '2. 自动调档(${g.gearEnable ? "开" : "关"})：做多 7/6→7/7→6/7→5/7→5/8，做空镜像 6/7→8/5。\n'
                      '3. 步长放大(${g.stepWidenEnable ? "开" : "关"})：持仓50%~90%时开仓步长递增 +1~+5 tick，止盈间距不变。\n'
                      '4. 滚动移单(${g.rollEnable ? "开 · 门槛${g.rollPoolPct}%" : "关"})：低仓<10%进/≥15%退，满仓≥90%（含100%满仓）进/≤85%退；盈利池攒够最浅套单套牢点数的${g.rollPoolPct}%（0%=无需盈利）即直接改挂贴价排队。\n'
                      '5. 全仓位真空重排(${g.rearrangeEnable ? "开" : "关"})：只要未满仓且满${g.noFillRearrangeSec}秒无成交、上下8tick真空，把远端开仓单拉至对手价成交接上链条（保证任何时间不断链、不割肉套单），60秒冷却；90%满套由「滚动移单」负责。\n'
                      '6. 收盘前撤单(${g.autoSessionEnable ? "1分钟自动撤单" : "关"})：日/夜盘收盘前1分钟(10:14/11:29/14:59/22:59, 贵金属02:29)自动撤单并重置真空计时，次节自动恢复。',
                      style: TextStyle(fontSize: 10.5, height: 1.45, color: widget.controller.palette.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _floorCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: '价格下限(可选)',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: _ceilCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        labelText: '价格上限(可选)',
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () {
                      final fVal = double.tryParse(_floorCtrl.text.trim());
                      final cVal = double.tryParse(_ceilCtrl.text.trim());
                      widget.controller.updateAdvancedGrid(
                        g.id,
                        g.copyWith(
                          pxFloor: fVal,
                          pxCeil: cVal,
                          clearFloor: fVal == null,
                          clearCeil: cVal == null,
                        ),
                      );
                      FocusScope.of(context).unfocus();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          duration: const Duration(milliseconds: 1200),
                          content: Text('已应用价格区间: ${fVal?.toStringAsFixed(0) ?? "无"} ~ ${cVal?.toStringAsFixed(0) ?? "无"}'),
                        ),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      minimumSize: Size.zero,
                    ),
                    child: const Text('应用', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Hot plan adjustment
              Row(
                children: [
                  const Text('计划热调:', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
                  const SizedBox(width: 6),
                  for (final d in [-10, -1, 1, 10])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ElevatedButton(
                          onPressed: () => widget.controller.adjustAdvancedGridPlan(g.id, d),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: d < 0 ? const Color(0xFF5D2A2A) : const Color(0xFF1E3A8A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(d > 0 ? '+$d' : '$d', maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 11)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => setState(() {
                  _lastBacktest = widget.controller.quickBacktestAdvancedGrid(g.id);
                }),
                icon: const Icon(Icons.bolt, size: 16),
                label: const Text('500 Tick 快速参数测试'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFFFCA28),
                  side: const BorderSide(color: Color(0xFF6B5D38)),
                ),
              ),
              if (_lastBacktest != null) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: widget.controller.palette.cardBg2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: widget.controller.palette.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('⚡ 500 Tick 快速测试结果', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: widget.controller.palette.textPrimary)),
                      const SizedBox(height: 4),
                      Text(
                        '套利轮次: ${_lastBacktest!['pairs']}次 ｜ 最高持仓: ${_lastBacktest!['maxHeld']}/${g.planLots}手',
                        style: TextStyle(fontSize: 11, color: widget.controller.palette.textPrimary),
                      ),
                      Text(
                        '已实现: ${(_lastBacktest!['pts'] as double).toStringAsFixed(1)}点 ｜ 浮盈: ${(_lastBacktest!['floatPts'] as double).toStringAsFixed(1)}点',
                        style: TextStyle(fontSize: 11, color: widget.controller.palette.textPrimary),
                      ),
                      Text(
                        '经历档位: ${_lastBacktest!['gears']}',
                        style: TextStyle(fontSize: 11, color: widget.controller.palette.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7)),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _stepperRow({
    required String label,
    required String valueText,
    required int value,
    required int min,
    required int max,
    int step = 1,
    required ValueChanged<int> onChanged,
  }) {
    final pal = widget.controller.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: 12, color: pal.textSecondary)),
          ),
          OutlinedButton(
            onPressed: value > min ? () => onChanged((value - step).clamp(min, max).toInt()) : null,
            style: OutlinedButton.styleFrom(
              backgroundColor: pal.cardBg2,
              foregroundColor: pal.textPrimary,
              side: BorderSide(color: pal.border),
              padding: EdgeInsets.zero,
              minimumSize: const Size(34, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
            ),
            child: const Text('-', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          ),
          SizedBox(
            width: 66,
            child: Text(
              valueText,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                color: pal.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          OutlinedButton(
            onPressed: value < max ? () => onChanged((value + step).clamp(min, max).toInt()) : null,
            style: OutlinedButton.styleFrom(
              backgroundColor: pal.cardBg2,
              foregroundColor: pal.textPrimary,
              side: BorderSide(color: pal.border),
              padding: EdgeInsets.zero,
              minimumSize: const Size(34, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
            ),
            child: const Text('+', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _showManualPreCloseDialog(NightAuctionItem it) async {
    final lbl = _auctionSession == 'morning' ? '昨夜收' : '昨收';
    final cur = it.manualPreClose ?? it.placedPc ?? it.preClose;
    final ctrl = TextEditingController(text: cur != null ? cur.toStringAsFixed(0) : '');
    final pal = widget.controller.palette;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: pal.cardBg,
        title: Text('手工设置 ${it.symbol} $lbl', style: TextStyle(fontSize: 15, color: pal.textPrimary)),
        content: TextField(
          controller: ctrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          autofocus: true,
          style: TextStyle(color: pal.textPrimary),
          decoration: InputDecoration(
            labelText: '$lbl基准价（实盘异常时可手工覆盖）',
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          if (it.manualPreClose != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'clear'),
              child: const Text('恢复实盘行情', style: TextStyle(color: Color(0xFF4FC3F7))),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (action == 'clear') {
      await widget.controller.setAuctionManualPreClose(it.symbol, null, session: _auctionSession);
    } else if (action == 'save') {
      final px = double.tryParse(ctrl.text.trim());
      if (px != null && px > 0) {
        await widget.controller.setAuctionManualPreClose(it.symbol, px, session: _auctionSession);
      }
    }
  }

  Future<void> _handleToggleNightAuction(NightAuctionState na, {String session = 'night'}) async {
    if (na.running) {
      await widget.controller.stopNightAuction(session: session);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已发送${session == 'morning' ? '早盘' : '夜盘'}竞价撤单停止指令')),
        );
      }
      return;
    }
    if (widget.controller.isTqConnected) {
      final enabledList = na.items
          .where((e) => e.enabled)
          .map((e) => '${e.symbol}(${e.lots}手×${na.levels}档)')
          .join('、');
      final sessLabel = session == 'morning' ? '早盘竞价 (08:55)' : '夜盘竞价 (20:55)';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('确认启动$sessLabel', style: const TextStyle(fontSize: 15)),
          content: Text(
            '将在网关侧开启「$sessLabel · 开盘捡钱包」：\n'
            '• 挂单时刻：${na.placeTime} ｜ 开盘清仓：${na.openTime} (+${na.deadlineSec}s)\n'
            '• 启用合约：${enabledList.isEmpty ? "无" : enabledList}\n'
            '• 开盘前后将自动阻断常规网格抢跑，清仓结束后自动让位恢复网格。',
            style: const TextStyle(fontSize: 12.5, height: 1.45),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B), foregroundColor: Colors.black),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认启动'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await widget.controller.startNightAuction(session: session);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(widget.controller.isTqConnected ? '已触发云端${session == 'morning' ? '早盘' : '夜盘'}竞价启动' : '已在本地模拟盘备战竞价策略')),
      );
    }
  }

  Widget _buildNightAuctionCard(NightAuctionState na) {
    final pal = widget.controller.palette;
    final enabledCount = na.items.where((e) => e.enabled).length;
    final accent = na.running
        ? const Color(0xFFF59E0B)
        : (na.phase == 'done' ? const Color(0xFF00C853) : const Color(0xFF38BDF8));
    final phaseLabel = na.running
        ? '运行中 · ${na.phase}'
        : (na.phase == 'done' ? '本轮完成' : '待命中');

    return InkWell(
      onTap: () => setState(() {
        _syncAuctionControllers(na);
        _editingId = _nightAuctionEditId;
      }),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: pal.cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: na.running ? accent.withOpacity(0.75) : pal.border,
            width: na.running ? 1.4 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.16),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    phaseLabel,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: accent),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '💰 竞价策略 · 早盘08:55 / 夜盘20:55',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                  ),
                ),
                if (na.pnlPoints != 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '${na.pnlPoints >= 0 ? "+" : ""}${na.pnlPoints.toStringAsFixed(1)}点',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: na.pnlPoints >= 0 ? const Color(0xFFE53935) : const Color(0xFF00C853),
                      ),
                    ),
                  ),
                SizedBox(
                  height: 26,
                  child: OutlinedButton(
                    onPressed: () => _handleToggleNightAuction(na),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: na.running ? const Color(0xFFEF5350) : const Color(0xFFF59E0B),
                      side: BorderSide(color: na.running ? const Color(0xFFEF5350) : const Color(0xFFF59E0B)),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(na.running ? '停止' : '启动', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '$enabledCount个品种启用 ｜ 挂单 ${na.placeTime} ｜ 开盘 ${na.openTime} (+${na.deadlineSec}s清仓) ｜ 止盈 +${na.exits.map((e) => e == e.roundToDouble() ? "${e.toInt()}" : "$e").join("/")}',
              style: TextStyle(fontSize: 11, color: pal.textSecondary),
            ),
            if (na.msg.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      na.msg,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: na.err.isNotEmpty ? const Color(0xFFEF5350) : const Color(0xFF38BDF8),
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 16, color: Color(0xFF6B7894)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNightAuctionView({bool standalone = false}) {
    final pal = widget.controller.palette;
    final rootLive = widget.controller.nightAuction;
    if (!_auctionSessionManual) {
      _auctionSession = DateTime.now().hour < 9 ? 'morning' : 'night';
    }
    final morningLive = rootLive.morning ??
        rootLive.copyWith(
          session: 'morning',
          placeTime: '08:55:01',
          openTime: '09:00:00',
        );
    final nightLive = rootLive.night ?? rootLive.copyWith(session: 'night');
    final live = _auctionSession == 'morning' ? morningLive : nightLive;
    if (_auctionDraft == null || !_auctionDirty) {
      _syncAuctionControllers(live);
    }
    final draft = _auctionDraft ?? live;

    Future<void> editItemOffsets(int index) async {
      final it = draft.items[index];
      int curStep = (it.step ?? draft.step).clamp(1, 50);
      int curLevels = (it.levels ?? draft.levels).clamp(1, 20);
      int curLots = it.lots.clamp(1, 100);
      final stepCtrl = FixedExtentScrollController(initialItem: curStep - 1);
      final lvCtrl = FixedExtentScrollController(initialItem: curLevels - 1);
      final lotsCtrl = FixedExtentScrollController(initialItem: curLots - 1);
      final pal = widget.controller.palette;
      Widget wheelCol(String label, FixedExtentScrollController ctrl, int maxVal, int selVal, ValueChanged<int> onPick) {
        return Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: pal.textSecondary)),
              const SizedBox(height: 4),
              Container(
                height: 132,
                decoration: BoxDecoration(
                  color: pal.cardBg2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.border),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      height: 36,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F2B44),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF3B82F6).withOpacity(0.6)),
                      ),
                    ),
                    ListWheelScrollView.useDelegate(
                      controller: ctrl,
                      itemExtent: 36,
                      physics: const FixedExtentScrollPhysics(),
                      perspective: 0.003,
                      onSelectedItemChanged: (idx) => onPick(idx + 1),
                      childDelegate: ListWheelChildBuilderDelegate(
                        childCount: maxVal,
                        builder: (_, idx) {
                          final v = idx + 1;
                          final active = v == selVal;
                          return Center(
                            child: Text(
                              '$v',
                              style: TextStyle(
                                fontSize: active ? 16 : 13,
                                fontWeight: active ? FontWeight.bold : FontWeight.normal,
                                color: active ? const Color(0xFF93C5FD) : pal.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      final updated = await showDialog<NightAuctionItem>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) => AlertDialog(
            backgroundColor: pal.cardBg,
            title: Text('设置 ${it.symbol.contains('.') ? it.symbol.split('.').last : it.symbol} 竞价参数', style: TextStyle(fontSize: 15, color: pal.textPrimary)),
            content: SizedBox(
              width: 280,
              child: Row(
                children: [
                  wheelCol('步长(点)', stepCtrl, 50, curStep, (v) => setDlg(() => curStep = v)),
                  const SizedBox(width: 8),
                  wheelCol('档数', lvCtrl, 20, curLevels, (v) => setDlg(() => curLevels = v)),
                  const SizedBox(width: 8),
                  wheelCol('每档手数', lotsCtrl, 100, curLots, (v) => setDlg(() => curLots = v)),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, it.copyWith(step: curStep, levels: curLevels, lots: curLots)),
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      );
      stepCtrl.dispose();
      lvCtrl.dispose();
      lotsCtrl.dispose();
      if (updated != null && mounted) {
        final nextItems = List<NightAuctionItem>.from(draft.items);
        nextItems[index] = updated;
        setState(() {
          _auctionDirty = true;
          _auctionDraft = draft.copyWith(items: nextItems);
        });
      }
    }

    Future<void> saveDraftConfig() async {
      final exits = _naExitsCtrl.text
          .split(',')
          .map((s) => double.tryParse(s.trim()))
          .whereType<double>()
          .where((v) => v > 0)
          .toList();
      final split = _naSplitCtrl.text
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .where((v) => v > 0)
          .toList();
      if (exits.isEmpty || exits.length != split.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('止盈偏移与手数分配数量需一致（例如 7,10,13 与 2,2,1）')),
        );
        return;
      }
      final next = draft.copyWith(
        placeTime: _naPlaceCtrl.text.trim().isEmpty
            ? (_auctionSession == 'morning' ? '08:55:01' : '20:55:01')
            : _naPlaceCtrl.text.trim(),
        openTime: _naOpenCtrl.text.trim().isEmpty
            ? (_auctionSession == 'morning' ? '09:00:00' : '21:00:00')
            : _naOpenCtrl.text.trim(),
        deadlineSec: (int.tryParse(_naDeadCtrl.text.trim()) ?? draft.deadlineSec).clamp(5, 600),
        step: (int.tryParse(_naStepCtrl.text.trim()) ?? draft.step).clamp(1, 50),
        levels: (int.tryParse(_naLevelsCtrl.text.trim()) ?? draft.levels).clamp(1, 20),
        exits: exits,
        split: split,
      );
      _auctionDirty = false;
      await widget.controller.saveNightAuctionConfig(next, session: _auctionSession);
      if (mounted) {
        final refreshedRoot = widget.controller.nightAuction;
        final refreshed = _auctionSession == 'morning'
            ? (refreshedRoot.morning ?? next)
            : (refreshedRoot.night ?? next);
        setState(() {
          _auctionCfgExpanded = false;
          _syncAuctionControllers(refreshed);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(widget.controller.isTqConnected ? '${_auctionSession == 'morning' ? '早盘' : '夜盘'}竞价配置已同步保存至云端网关' : '竞价策略配置已保存本地')),
        );
      }
    }

    const phaseSteps = [
      ('idle', '待命'),
      ('placed', '挂单'),
      ('opened', '21:00'),
      ('done', '60s结'),
    ];

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: pal.cardBg,
            border: Border(bottom: BorderSide(color: pal.border)),
          ),
          child: Row(
            children: [
              if (!standalone) ...[
                InkWell(
                  onTap: () => setState(() {
                    _auctionDirty = false;
                    _editingId = null;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      children: [
                        const Icon(Icons.arrow_back_ios_new, size: 15, color: Color(0xFF4FC3F7)),
                        const SizedBox(width: 2),
                        Text('策略列表', style: TextStyle(fontSize: 12, color: pal.isLight ? const Color(0xFF0284C7) : const Color(0xFF4FC3F7))),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  standalone ? '💰 竞价策略 · 早盘08:55 / 夜盘20:55（独立看板）' : '💰 竞价策略 · 早盘08:55 / 夜盘20:55',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                ),
              ),
              if (live.mode.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F2B44),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${live.mode.toUpperCase()}${live.account.isNotEmpty ? " · ${live.account}" : ""}',
                    style: const TextStyle(fontSize: 10, color: Color(0xFF93C5FD)),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(10),
            children: [
              // 早盘 / 夜盘双套折叠切换栏（9点前默认展开早盘，晚间默认展开夜盘，可手动点击切换）
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() {
                        _auctionSessionManual = true;
                        _auctionSession = 'morning';
                        _auctionDirty = false;
                        _syncAuctionControllers(morningLive);
                      }),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: _auctionSession == 'morning' ? const Color(0xFF1E3A5F) : pal.cardBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _auctionSession == 'morning' ? const Color(0xFF38BDF8) : pal.border,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '🌅 早盘 08:55 (${morningLive.running ? "运行" : "待命"})',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: _auctionSession == 'morning' ? const Color(0xFF7DD3FC) : pal.textSecondary,
                                ),
                              ),
                            ),
                            Icon(
                              _auctionSession == 'morning' ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: pal.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() {
                        _auctionSessionManual = true;
                        _auctionSession = 'night';
                        _auctionDirty = false;
                        _syncAuctionControllers(nightLive);
                      }),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: _auctionSession == 'night' ? const Color(0xFF3B2A14) : pal.cardBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _auctionSession == 'night' ? const Color(0xFFF59E0B) : pal.border,
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '🌙 夜盘 20:55 (${nightLive.running ? "运行" : "待命"})',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold,
                                  color: _auctionSession == 'night' ? const Color(0xFFFCD34D) : pal.textSecondary,
                                ),
                              ),
                            ),
                            Icon(
                              _auctionSession == 'night' ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: pal.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Action Row
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _handleToggleNightAuction(live, session: _auctionSession),
                      icon: Icon(live.running ? Icons.stop : Icons.play_arrow, size: 16),
                      label: Text(
                        live.running ? '停止' : '启动',
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: live.running ? const Color(0xFFC62828) : const Color(0xFFF59E0B),
                        foregroundColor: live.running ? Colors.white : Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: live.running
                        ? null
                        : () {
                            widget.controller.simulateNightAuctionRound();
                            setState(() => _auctionDirty = false);
                          },
                    icon: const Icon(Icons.bolt, size: 15),
                    label: const Text('模拟演练', style: TextStyle(fontSize: 11.5)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFFCA28),
                      side: const BorderSide(color: Color(0xFF6B5D38)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await widget.controller.refreshNightAuctionQuotes();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(duration: const Duration(milliseconds: 900), content: Text('已刷新${_auctionSession == 'morning' ? '昨夜收' : '昨收'}与最新价')),
                        );
                      }
                    },
                    icon: const Icon(Icons.refresh, size: 15),
                    label: Text(_auctionSession == 'morning' ? '刷昨夜收' : '刷昨收', style: const TextStyle(fontSize: 11.5)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF38BDF8),
                      side: const BorderSide(color: Color(0xFF264170)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Phase & Status Banner
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: pal.cardBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(
                        children: [
                          for (var idx = 0; idx < phaseSteps.length; idx++) ...[
                            if (idx > 0) const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: live.phase == phaseSteps[idx].$1
                                    ? const Color(0xFFF59E0B).withOpacity(0.22)
                                    : pal.cardBg2,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: live.phase == phaseSteps[idx].$1 ? const Color(0xFFF59E0B) : pal.border,
                                ),
                              ),
                              child: Text(
                                phaseSteps[idx].$2,
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: live.phase == phaseSteps[idx].$1 ? FontWeight.bold : FontWeight.normal,
                                  color: live.phase == phaseSteps[idx].$1
                                      ? (pal.isLight ? const Color(0xFFB45309) : const Color(0xFFF59E0B))
                                      : pal.textSecondary,
                                ),
                              ),
                            ),
                          ],
                          if (live.countdown != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: const Color(0xFF7F1D1D).withOpacity(0.35),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '清仓倒计时 ${live.countdown!.toStringAsFixed(1)}s',
                                maxLines: 1,
                                softWrap: false,
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: Color(0xFFFCA5A5)),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            live.msg.isEmpty ? '待命' : live.msg,
                            style: TextStyle(fontSize: 11.5, color: pal.textPrimary),
                          ),
                        ),
                        Text(
                          '盈亏 ${live.pnlPoints >= 0 ? "+" : ""}${live.pnlPoints.toStringAsFixed(1)} 点×手',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: live.pnlPoints >= 0 ? const Color(0xFFE53935) : const Color(0xFF00C853),
                          ),
                        ),
                      ],
                    ),
                    if (live.err.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '⚠ 错误：${live.err}',
                        style: const TextStyle(fontSize: 11, color: Color(0xFFEF5350)),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Verification Table
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: pal.cardBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '实盘验单表（单击合约如 p2701 自动展开上下挂单）',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        showCheckboxColumn: false,
                        columnSpacing: 12,
                        horizontalMargin: 4,
                        headingRowHeight: 28,
                        dataRowMinHeight: 32,
                        dataRowMaxHeight: 42,
                        columns: [
                          const DataColumn(label: Text('合约', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          DataColumn(label: Text(_auctionSession == 'morning' ? '昨夜收🔒' : '昨收🔒', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('买起挂', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('卖起挂', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('最新', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('在场', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('成交汇总(手@均价)', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                          const DataColumn(label: Text('备注', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold))),
                        ],
                        rows: [
                          for (final it in live.items)
                            DataRow(
                              selected: _expandedAuctionSymbol == it.symbol,
                              onSelectChanged: (_) => setState(() {
                                _expandedAuctionSymbol = _expandedAuctionSymbol == it.symbol ? null : it.symbol;
                              }),
                              cells: [
                                DataCell(Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _expandedAuctionSymbol == it.symbol ? Icons.expand_less : Icons.expand_more,
                                      size: 14,
                                      color: const Color(0xFF4FC3F7),
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      it.symbol,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: _expandedAuctionSymbol == it.symbol
                                            ? const Color(0xFF4FC3F7)
                                            : (it.enabled ? pal.textPrimary : pal.textSecondary),
                                      ),
                                    ),
                                  ],
                                )),
                                DataCell(
                                  onTap: () => _showManualPreCloseDialog(it),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        (it.placedPc ?? it.preClose)?.toStringAsFixed(0) ?? '-',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          color: it.manualPreClose != null ? const Color(0xFFFFCA28) : pal.textSecondary,
                                          fontWeight: it.manualPreClose != null ? FontWeight.bold : FontWeight.normal,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(
                                        Icons.edit,
                                        size: 10,
                                        color: it.manualPreClose != null ? const Color(0xFFFFCA28) : pal.textSecondary.withOpacity(0.5),
                                      ),
                                    ],
                                  ),
                                ),
                                DataCell(Text(
                                  it.buyStart?.toStringAsFixed(0) ?? '-',
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFFE53935)),
                                )),
                                DataCell(Text(
                                  it.sellStart?.toStringAsFixed(0) ?? '-',
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF00C853)),
                                )),
                                DataCell(Text(
                                  it.last?.toStringAsFixed(0) ?? '-',
                                  style: TextStyle(fontSize: 10.5, color: pal.textPrimary),
                                )),
                                DataCell(Text(
                                  '${it.aliveOrders}',
                                  style: TextStyle(fontSize: 10.5, color: pal.textPrimary),
                                )),
                                DataCell(Text(
                                  '买${it.buySummary.filled}@${(it.buySummary.openAvg ?? 0) > 0 ? it.buySummary.openAvg!.toStringAsFixed(0) : "-"} / 卖${it.sellSummary.filled}@${(it.sellSummary.openAvg ?? 0) > 0 ? it.sellSummary.openAvg!.toStringAsFixed(0) : "-"}',
                                  style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
                                )),
                                DataCell(ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 160),
                                  child: Text(
                                    it.msg.isEmpty ? (it.placed ? '已挂单' : (it.enabled ? '待命' : '停用')) : it.msg,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
                                  ),
                                )),
                              ],
                            ),
                        ],
                      ),
                    ),
                    if (_expandedAuctionSymbol != null) ...[
                      for (final expItem in live.items.where((x) => x.symbol == _expandedAuctionSymbol)) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: pal.cardBg2,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF264170)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${expItem.symbol} 上下挂单梯子（${_auctionSession == 'morning' ? '昨夜收' : '昨收'} ${(expItem.placedPc ?? expItem.preClose)?.toStringAsFixed(0) ?? "-"} · ${live.levels}档×${expItem.lots}手）',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF4FC3F7)),
                                  ),
                                  InkWell(
                                    onTap: () => setState(() => _expandedAuctionSymbol = null),
                                    child: const Icon(Icons.close, size: 15, color: Color(0xFF8C96AD)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              for (final l in expItem.effectiveLadders(live.levels, live.step))
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 46,
                                        child: Text(
                                          l.label.isNotEmpty ? l.label : (l.side == 'SELL' ? '卖${l.level}' : '买${l.level}'),
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: l.side == 'SELL' ? const Color(0xFF00C853) : const Color(0xFFE53935),
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 72,
                                        child: Text(
                                          l.price?.toStringAsFixed(0) ?? '-',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: pal.textPrimary),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 44,
                                        child: Text('${l.lots}手', style: TextStyle(fontSize: 10.5, color: pal.textSecondary)),
                                      ),
                                      Expanded(
                                        child: Text(
                                          l.status,
                                          textAlign: TextAlign.right,
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            color: l.status.contains('已成')
                                                ? const Color(0xFFFFCA28)
                                                : (l.status.contains('挂单中') ? const Color(0xFF38BDF8) : pal.textSecondary),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Config Editor Card
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: pal.cardBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: () => setState(() => _auctionCfgExpanded = !_auctionCfgExpanded),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '时间与止盈配置（点击${_auctionCfgExpanded ? "收起" : "展开修改"}）',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: pal.textPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '挂单 ${_naPlaceCtrl.text} · 开盘 ${_naOpenCtrl.text} · ${_naDeadCtrl.text}s清仓 · 止盈+${_naExitsCtrl.text} (拆${_naSplitCtrl.text})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          if (_auctionDirty)
                            TextButton(
                              onPressed: () => setState(() => _syncAuctionControllers(live)),
                              child: const Text('撤销', style: TextStyle(fontSize: 11)),
                            ),
                          Icon(
                            _auctionCfgExpanded ? Icons.expand_less : Icons.expand_more,
                            size: 18,
                            color: pal.textSecondary,
                          ),
                        ],
                      ),
                    ),
                    if (_auctionCfgExpanded) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _naPlaceCtrl,
                              onChanged: (_) => _auctionDirty = true,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(labelText: '挂单时刻', isDense: true, border: OutlineInputBorder()),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _naOpenCtrl,
                              onChanged: (_) => _auctionDirty = true,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(labelText: '开盘时刻', isDense: true, border: OutlineInputBorder()),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _naDeadCtrl,
                              onChanged: (_) => _auctionDirty = true,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(labelText: '清仓秒数', isDense: true, border: OutlineInputBorder()),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _naExitsCtrl,
                              onChanged: (_) => _auctionDirty = true,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(labelText: '止盈点差 (如 7,10,13)', isDense: true, border: OutlineInputBorder()),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _naSplitCtrl,
                              onChanged: (_) => _auctionDirty = true,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(labelText: '三批拆分 (如 2,2,1)', isDense: true, border: OutlineInputBorder()),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text('品种清单（红滑块=买起挂 / 绿滑块=卖起挂，正负可调）', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: pal.textPrimary)),
                    const SizedBox(height: 6),
                    for (var i = 0; i < draft.items.length; i++)
                      Builder(
                        builder: (context) {
                          final it = draft.items[i];
                          final pc = it.placedPc ?? it.preClose;
                          final itStep = it.step ?? draft.step;
                          final itLevels = it.levels ?? draft.levels;
                          final buyVal = it.buyOff.clamp(-500.0, 500.0);
                          final sellVal = it.sellOff.clamp(-500.0, 500.0);
                          final buyTxt = '${it.buyOff >= 0 ? "+" : ""}${it.buyOff.toStringAsFixed(0)}';
                          final sellTxt = '${it.sellOff >= 0 ? "+" : ""}${it.sellOff.toStringAsFixed(0)}';
                          final buyPxTxt = pc != null ? ' @ ${(pc + it.buyOff).toStringAsFixed(0)}' : '';
                          final sellPxTxt = pc != null ? ' @ ${(pc + it.sellOff).toStringAsFixed(0)}' : '';

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                              decoration: BoxDecoration(
                                color: pal.isLight ? Colors.white : pal.cardBg2,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: it.enabled ? pal.border : pal.border.withOpacity(0.4)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SizedBox(
                                        width: 24,
                                        height: 24,
                                        child: Checkbox(
                                          value: it.enabled,
                                          onChanged: (v) {
                                            final nextItems = List<NightAuctionItem>.from(draft.items);
                                            nextItems[i] = it.copyWith(enabled: v ?? true);
                                            setState(() {
                                              _auctionDirty = true;
                                              _auctionDraft = draft.copyWith(items: nextItems);
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        it.symbol.contains('.') ? it.symbol.split('.').last : it.symbol,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: pal.textPrimary),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: pal.isLight ? const Color(0xFFFEF3C7) : const Color(0xFF1E293B),
                                          borderRadius: BorderRadius.circular(5),
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              _auctionSession == 'morning' ? '昨夜收' : '昨收',
                                              style: TextStyle(fontSize: 9.5, height: 1.05, fontWeight: FontWeight.w600, color: pal.isLight ? const Color(0xFFB45309) : const Color(0xFFFBBF24)),
                                            ),
                                            Text(
                                              pc?.toStringAsFixed(0) ?? '-',
                                              style: TextStyle(
                                                fontSize: 13.5,
                                                height: 1.1,
                                                fontWeight: FontWeight.bold,
                                                color: pal.isLight ? const Color(0xFFB45309) : const Color(0xFFFBBF24),
                                                fontFeatures: const [FontFeature.tabularFigures()],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Spacer(),
                                      InkWell(
                                        onTap: () => editItemOffsets(i),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: pal.isLight ? const Color(0xFFDBEAFE) : const Color(0xFF1F2B44),
                                            borderRadius: BorderRadius.circular(5),
                                            border: Border.all(color: const Color(0xFF3B82F6).withOpacity(0.4)),
                                          ),
                                          child: Text(
                                            '步$itStep 档$itLevels 手${it.lots}',
                                            maxLines: 1,
                                            softWrap: false,
                                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF93C5FD)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      InkWell(
                                        onTap: () {
                                          final nextItems = List<NightAuctionItem>.from(draft.items)..removeAt(i);
                                          setState(() {
                                            _auctionDirty = true;
                                            _auctionDraft = draft.copyWith(items: nextItems);
                                          });
                                        },
                                        child: const Icon(Icons.close, size: 15, color: Color(0xFFEF5350)),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  // 纵向滚动数字：买起挂（红） & 卖起挂（绿）并排滚轮
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _VerticalOffsetWheel(
                                          label: '买起挂',
                                          value: buyVal.round(),
                                          priceSuffix: buyPxTxt,
                                          accentColor: const Color(0xFFEF5350),
                                          borderColor: pal.border,
                                          bgColor: pal.cardBg,
                                          onChanged: (v) {
                                            final nextItems = List<NightAuctionItem>.from(draft.items);
                                            nextItems[i] = it.copyWith(buyOff: v.toDouble());
                                            setState(() {
                                              _auctionDirty = true;
                                              _auctionDraft = draft.copyWith(items: nextItems);
                                            });
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: _VerticalOffsetWheel(
                                          label: '卖起挂',
                                          value: sellVal.round(),
                                          priceSuffix: sellPxTxt,
                                          accentColor: const Color(0xFF26A69A),
                                          borderColor: pal.border,
                                          bgColor: pal.cardBg,
                                          onChanged: (v) {
                                            final nextItems = List<NightAuctionItem>.from(draft.items);
                                            nextItems[i] = it.copyWith(sellOff: v.toDouble());
                                            setState(() {
                                              _auctionDirty = true;
                                              _auctionDraft = draft.copyWith(items: nextItems);
                                            });
                                          },
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _naNewSymCtrl,
                            style: const TextStyle(fontSize: 12),
                            decoration: const InputDecoration(
                              hintText: '新增品种短码 (如 m2705 或 DCE.m2705)',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () {
                            final raw = _naNewSymCtrl.text.trim();
                            if (raw.isEmpty) return;
                            final sym = raw.contains('.') ? raw.split('.').last : raw;
                            final nextItems = List<NightAuctionItem>.from(draft.items)
                              ..add(NightAuctionItem(symbol: sym, enabled: true, buyOff: -40, sellOff: 20, lots: 5));
                            _naNewSymCtrl.clear();
                            setState(() {
                              _auctionDirty = true;
                              _auctionDraft = draft.copyWith(items: nextItems);
                            });
                          },
                          child: const Text('+ 添加', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: saveDraftConfig,
                        icon: const Icon(Icons.save, size: 16),
                        label: const Text('💾 保存竞价策略配置', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: pal.cardBg2,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: pal.border),
                ),
                child: Text(
                  '📋 规则说明：\n'
                  '1. 集合竞价（早盘 08:55:01 按昨夜盘收盘价 / 夜盘 20:55:01 按15:00收盘价）向跌停/涨停方向阶梯铺开双向挂单，并自动钳位跌停+5t/涨停-5t保护带。\n'
                  '2. 21:00:00 开盘后立即撤未成交开仓单；已成交仓位按 +7/+10/+13 点、2/2/1手拆分挂限价止盈（上期所/能源区分平今平昨）。\n'
                  '3. 开盘满 60 秒后仍未平仓的余单强制平仓清场，并将当日战绩写入交接文件、于 21:01 让位常规动态网格继续接管。',
                  style: TextStyle(fontSize: 10.5, height: 1.45, color: pal.textSecondary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VerticalOffsetWheel extends StatefulWidget {
  final String label;
  final int value;
  final String priceSuffix;
  final Color accentColor;
  final Color borderColor;
  final Color bgColor;
  final ValueChanged<int> onChanged;

  const _VerticalOffsetWheel({
    required this.label,
    required this.value,
    required this.priceSuffix,
    required this.accentColor,
    required this.borderColor,
    required this.bgColor,
    required this.onChanged,
  });

  @override
  State<_VerticalOffsetWheel> createState() => _VerticalOffsetWheelState();
}

class _VerticalOffsetWheelState extends State<_VerticalOffsetWheel> {
  static const int _minVal = -500;
  static const int _maxVal = 500;

  void _step(int delta) {
    final next = (widget.value + delta).clamp(_minVal, _maxVal);
    if (next != widget.value) {
      widget.onChanged(next);
    }
  }

  Widget _stepBtn(String text, int delta) {
    return Expanded(
      child: InkWell(
        onTap: () => _step(delta),
        borderRadius: BorderRadius.circular(5),
        child: Container(
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.accentColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: widget.borderColor, width: 0.7),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: widget.accentColor,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sign = widget.value >= 0 ? '+' : '';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: widget.bgColor,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: widget.borderColor),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(widget.label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: widget.accentColor)),
              Text('$sign${widget.value}${widget.priceSuffix}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: widget.accentColor)),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _stepBtn('-5', -5),
              const SizedBox(width: 4),
              _stepBtn('-1', -1),
              const SizedBox(width: 4),
              _stepBtn('+1', 1),
              const SizedBox(width: 4),
              _stepBtn('+5', 5),
            ],
          ),
        ],
      ),
    );
  }
}
