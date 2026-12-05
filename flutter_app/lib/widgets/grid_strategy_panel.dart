import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/trading_bridge.dart';

class GridStrategyPanel extends StatefulWidget {
  final TradingController controller;

  const GridStrategyPanel({super.key, required this.controller});

  @override
  State<GridStrategyPanel> createState() => _GridStrategyPanelState();
}

class _GridStrategyPanelState extends State<GridStrategyPanel> {
  String? _editingId; // null = Strategy List view; non-null = click-to-edit detail view
  Map<String, dynamic>? _lastBacktest;

  @override
  Widget build(BuildContext context) {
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
        for (final g in advGrids) _buildStrategyListCard(g),
        for (final g in basicGrids) _buildBasicListCard(g),
      ],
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
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    g.name,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: pal.textPrimary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Text('改参 ›', style: TextStyle(fontSize: 12, color: Color(0xFF0284C7))),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${g.symbol} · 计划 ${g.heldLots}/${g.planLots}手 · 间距 ${g.effectiveStepTicks}点 · 档位 ${g.gearLabel} · 轮次 ${g.pairCount}',
              style: TextStyle(fontSize: 11, color: pal.textSecondary),
            ),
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
    final instruments = widget.controller.snapshot.instruments;
    final gearPreview = g.direction == 'Long'
        ? '7/6 → 7/7 → 6/7 → 5/7 → 5/8'
        : '6/7 → 7/7 → 7/6 → 7/5 → 8/5';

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
                  onPressed: () => widget.controller.toggleAdvancedGrid(g.id),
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
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'Long',
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('做多 (低吸高抛)', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                    ),
                  ),
                  ButtonSegment(
                    value: 'Short',
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('做空 (高抛低吸)', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 12)),
                    ),
                  ),
                ],
                selected: {g.direction},
                onSelectionChanged: (s) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(direction: s.first),
                ),
                showSelectedIcon: false,
              ),
              const SizedBox(height: 10),
              _sliderRow(
                label: '计划持仓 (plan_lots)',
                valueText: '${g.planLots} 手 (已持 ${g.heldLots}手)',
                value: g.planLots.toDouble().clamp(1, 200),
                min: 1,
                max: 200,
                divisions: 199,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(planLots: v.round()),
                ),
              ),
              _sliderRow(
                label: '每笔手数 (lots_per_order)',
                valueText: '${g.lotsPerOrder} 手',
                value: g.lotsPerOrder.toDouble().clamp(1, 10),
                min: 1,
                max: 10,
                divisions: 9,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(lotsPerOrder: v.round()),
                ),
              ),
              _sliderRow(
                label: '初始间距 (grid_step_points)',
                valueText: '${g.gridStepPoints} 点',
                value: g.gridStepPoints.toDouble().clamp(1, 20),
                min: 1,
                max: 20,
                divisions: 19,
                onChanged: (v) => widget.controller.updateAdvancedGrid(
                  g.id,
                  g.copyWith(gridStepPoints: v.round()),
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
              if (!g.gearEnable) ...[
                _sliderRow(
                  label: '多单参数 sell_gap',
                  valueText: '${g.sellGap} tick',
                  value: g.sellGap.toDouble().clamp(1, 20),
                  min: 1,
                  max: 20,
                  divisions: 19,
                  onChanged: (v) => widget.controller.updateAdvancedGrid(
                    g.id,
                    g.copyWith(sellGap: v.round()),
                  ),
                ),
                _sliderRow(
                  label: '空单参数 buy_gap',
                  valueText: '${g.buyGap} tick',
                  value: g.buyGap.toDouble().clamp(1, 20),
                  min: 1,
                  max: 20,
                  divisions: 19,
                  onChanged: (v) => widget.controller.updateAdvancedGrid(
                    g.id,
                    g.copyWith(buyGap: v.round()),
                  ),
                ),
              ],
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
                _sliderRow(
                  label: '盈利池门槛比例 (0%=免盈利直接搬)',
                  valueText: '${g.rollPoolPct}%',
                  value: g.rollPoolPct.toDouble().clamp(0, 100),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  onChanged: (v) => widget.controller.updateAdvancedGrid(
                    g.id,
                    g.copyWith(rollPoolPct: v.round()),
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
                      '1. 链式挂单：每价位最多1笔，开仓成交按方向参数挂止盈平仓，平仓后再链式回补。\n'
                      '2. 自动调档(${g.gearEnable ? "开" : "关"})：做多 7/6→7/7→6/7→5/7→5/8，做空镜像 6/7→8/5。\n'
                      '3. 步长放大(${g.stepWidenEnable ? "开" : "关"})：持仓50%~90%时开仓步长递增 +1~+5 tick，止盈间距不变。\n'
                      '4. 滚动移单(${g.rollEnable ? "开 · 门槛${g.rollPoolPct}%" : "关"})：低仓<10%进/≥15%退，满仓≥90%（含100%满仓）进/≤85%退；盈利池攒够最浅套单套牢点数的${g.rollPoolPct}%（0%=无需盈利）即直接改挂贴价排队。\n'
                      '5. 全仓位真空重排(${g.rearrangeEnable ? "开" : "关"})：只要未满仓且满${g.noFillRearrangeSec}秒无成交、上下8tick真空，把远端开仓单拉至对手价成交接上链条（保证任何时间不断链、不割肉套单），60秒冷却；90%满套由「滚动移单」负责。',
                      style: TextStyle(fontSize: 10.5, height: 1.45, color: widget.controller.palette.textSecondary),
                    ),
                  ],
                ),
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

  Widget _sliderRow({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 12)),
            Text(valueText, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF4FC3F7))),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
