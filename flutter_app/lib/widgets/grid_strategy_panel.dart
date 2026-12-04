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
  // Strategy template selector inside 策略区
  // 'adv_grid' = 高级动态网格（自动档/步长放大版，对应 LongP2705_pure.py）
  // 'basic_grid' = 基础区间网格（等差/等比）
  String _selectedTemplate = 'adv_grid';

  // --- Advanced Dynamic Grid controllers ---
  final _advNameCtrl = TextEditingController();
  final _advPlanCtrl = TextEditingController(text: '10');
  final _advLotCtrl = TextEditingController(text: '1');
  final _advStepCtrl = TextEditingController(text: '2');
  final _advSellGapCtrl = TextEditingController(text: '7');
  final _advBuyGapCtrl = TextEditingController(text: '5');
  final _advFloorCtrl = TextEditingController();
  final _advCeilCtrl = TextEditingController();
  String _advDirection = 'Long'; // Long | Short
  bool _advGearEnable = true;
  bool _advStepWidenEnable = true;

  // --- Basic Range Grid controllers ---
  final _nameCtrl = TextEditingController();
  final _lowerCtrl = TextEditingController();
  final _upperCtrl = TextEditingController();
  final _countCtrl = TextEditingController(text: '8');
  final _lotCtrl = TextEditingController(text: '1');
  final _slCtrl = TextEditingController();
  final _tpCtrl = TextEditingController();
  String _mode = 'Neutral';
  String _spacing = 'Arithmetic';

  String _lastSeededSymbol = '';

  @override
  void initState() {
    super.initState();
    _prefillDefaults();
  }

  @override
  void didUpdateWidget(covariant GridStrategyPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_lastSeededSymbol != widget.controller.selectedSymbol) {
      _prefillDefaults();
    }
  }

  void _prefillDefaults() {
    final inst = widget.controller.currentInstrument;
    final p = widget.controller.currentQuote.lastPrice;
    final span = inst.tickSize * 16;
    _lastSeededSymbol = inst.symbol;
    _advNameCtrl.text = '${inst.name} 动态网格';
    _nameCtrl.text = '${inst.name} 区间网格';
    _lowerCtrl.text = (p - span).toStringAsFixed(p >= 1000 ? 1 : 2);
    _upperCtrl.text = (p + span).toStringAsFixed(p >= 1000 ? 1 : 2);
  }

  @override
  void dispose() {
    _advNameCtrl.dispose();
    _advPlanCtrl.dispose();
    _advLotCtrl.dispose();
    _advStepCtrl.dispose();
    _advSellGapCtrl.dispose();
    _advBuyGapCtrl.dispose();
    _advFloorCtrl.dispose();
    _advCeilCtrl.dispose();
    _nameCtrl.dispose();
    _lowerCtrl.dispose();
    _upperCtrl.dispose();
    _countCtrl.dispose();
    _lotCtrl.dispose();
    _slCtrl.dispose();
    _tpCtrl.dispose();
    super.dispose();
  }

  void _createAdvancedGrid() {
    final plan = int.tryParse(_advPlanCtrl.text);
    final lot = int.tryParse(_advLotCtrl.text);
    final step = int.tryParse(_advStepCtrl.text);
    final sGap = int.tryParse(_advSellGapCtrl.text) ?? 7;
    final bGap = int.tryParse(_advBuyGapCtrl.text) ?? 5;
    final floor = double.tryParse(_advFloorCtrl.text);
    final ceil = double.tryParse(_advCeilCtrl.text);

    if (plan == null || lot == null || step == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写有效的计划手数、每笔手数与初始步长')),
      );
      return;
    }

    final err = widget.controller.createAdvancedGrid(
      name: _advNameCtrl.text.trim(),
      direction: _advDirection,
      planLots: plan,
      lotsPerOrder: lot,
      gridStepPoints: step,
      sellGap: sGap,
      buyGap: bGap,
      gearEnable: _advGearEnable,
      stepWidenEnable: _advStepWidenEnable,
      pxFloor: floor,
      pxCeil: ceil,
    );

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: err == null ? const Color(0xFF1B5E20) : const Color(0xFFB71C1C),
        content: Text(err ?? '高级动态网格已启动，支持热调计划手数'),
      ),
    );
  }

  void _createBasicGrid() {
    final lower = double.tryParse(_lowerCtrl.text);
    final upper = double.tryParse(_upperCtrl.text);
    final count = int.tryParse(_countCtrl.text);
    final lot = int.tryParse(_lotCtrl.text);
    final sl = double.tryParse(_slCtrl.text);
    final tp = double.tryParse(_tpCtrl.text);

    if (lower == null || upper == null || count == null || lot == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写有效的网格数值参数')),
      );
      return;
    }

    final err = widget.controller.createGrid(
      name: _nameCtrl.text.trim(),
      lowerPrice: lower,
      upperPrice: upper,
      gridCount: count,
      lotPerGrid: lot,
      mode: _mode,
      spacing: _spacing,
      stopLossPrice: sl,
      takeProfitPrice: tp,
    );

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: err == null ? const Color(0xFF1B5E20) : const Color(0xFFB71C1C),
        content: Text(err ?? '基础区间网格已启动，将在 K 线图上显示网格线'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final advGrids = widget.controller.advancedGrids;
    final basicGrids = widget.controller.snapshot.grids;
    final totalRunning = advGrids.length + basicGrids.length;
    final quote = widget.controller.currentQuote;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // Strategy template picker header
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF131722),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF23293A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '策略区 · 策略模板 (${quote.symbol})',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const Text(
                    '可扩展多策略',
                    style: TextStyle(fontSize: 11, color: Color(0xFF4FC3F7)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                    value: 'adv_grid',
                    label: Text('动态网格(自动档)', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: 'basic_grid',
                    label: Text('基础区间网格', style: TextStyle(fontSize: 12)),
                  ),
                ],
                selected: {_selectedTemplate},
                onSelectionChanged: (s) => setState(() => _selectedTemplate = s.first),
                showSelectedIcon: false,
              ),
              const SizedBox(height: 10),
              if (_selectedTemplate == 'adv_grid')
                _buildAdvancedGridForm()
              else
                _buildBasicGridForm(),
            ],
          ),
        ),

        const SizedBox(height: 14),
        Text(
          '运行中的策略 ($totalRunning)',
          style: const TextStyle(fontSize: 13, color: Color(0xFF8C96AD)),
        ),
        const SizedBox(height: 8),
        if (totalRunning == 0)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('暂无运行中的策略，可在上方选择策略模板一键启动', style: TextStyle(color: Colors.white38)),
            ),
          )
        else ...[
          for (final g in advGrids) _buildAdvancedGridCard(g),
          for (final g in basicGrids) _buildBasicGridCard(g),
        ],
      ],
    );
  }

  Widget _buildAdvancedGridForm() {
    final gearPreview = _advDirection == 'Long'
        ? '做多自动档: 7/6 → 7/7 → 6/7 → 5/7 → 5/8'
        : '做空镜像档: 6/7 → 7/7 → 7/6 → 7/5 → 8/5';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'Long', label: Text('做多 (低吸高抛)')),
            ButtonSegment(value: 'Short', label: Text('做空 (高抛低吸)')),
          ],
          selected: {_advDirection},
          onSelectionChanged: (s) => setState(() => _advDirection = s.first),
          showSelectedIcon: false,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _numField(_advPlanCtrl, '计划持仓(手)')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_advLotCtrl, '每笔手数')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_advStepCtrl, '初始间距(tick)')),
          ],
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('随持仓自动调档 (gear_enable)', style: TextStyle(fontSize: 12)),
          subtitle: Text(gearPreview, style: const TextStyle(fontSize: 10, color: Color(0xFF8C96AD))),
          value: _advGearEnable,
          onChanged: (v) => setState(() => _advGearEnable = v),
        ),
        if (!_advGearEnable) ...[
          Row(
            children: [
              Expanded(child: _numField(_advSellGapCtrl, '多单参数 sell_gap(tick)')),
              const SizedBox(width: 8),
              Expanded(child: _numField(_advBuyGapCtrl, '空单参数 buy_gap(tick)')),
            ],
          ),
          const SizedBox(height: 6),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: const Text('被套步长放大 (+1~+5 tick)', style: TextStyle(fontSize: 12)),
          subtitle: const Text(
            '持仓占比 50%/60%/70%/80%/90% 逐步加宽开仓步长，止盈间距不变',
            style: TextStyle(fontSize: 10, color: Color(0xFF8C96AD)),
          ),
          value: _advStepWidenEnable,
          onChanged: (v) => setState(() => _advStepWidenEnable = v),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: _numField(_advFloorCtrl, '价格下限(可选，仅限开仓)')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_advCeilCtrl, '价格上限(可选，仅限开仓)')),
          ],
        ),
        const SizedBox(height: 10),
        ElevatedButton.icon(
          onPressed: _createAdvancedGrid,
          icon: const Icon(Icons.bolt, size: 18),
          label: const Text('启动动态网格策略'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2962FF),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildBasicGridForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              onPressed: () => setState(_prefillDefaults),
              child: const Text('按现价填充区间', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'LongOnly', label: Text('做多网格')),
            ButtonSegment(value: 'Neutral', label: Text('中性双向')),
            ButtonSegment(value: 'ShortOnly', label: Text('做空网格')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
          showSelectedIcon: false,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _numField(_lowerCtrl, '区间下限')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_upperCtrl, '区间上限')),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _numField(_countCtrl, '网格数量 (2-50)')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_lotCtrl, '每格手数')),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _numField(_slCtrl, '止损价 (可选)')),
            const SizedBox(width: 8),
            Expanded(child: _numField(_tpCtrl, '止盈价 (可选)')),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Text('间距模式: ', style: TextStyle(fontSize: 12, color: Colors.white70)),
            ChoiceChip(
              label: const Text('等差', style: TextStyle(fontSize: 12)),
              selected: _spacing == 'Arithmetic',
              onSelected: (_) => setState(() => _spacing = 'Arithmetic'),
            ),
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('等比', style: TextStyle(fontSize: 12)),
              selected: _spacing == 'Geometric',
              onSelected: (_) => setState(() => _spacing = 'Geometric'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ElevatedButton.icon(
          onPressed: _createBasicGrid,
          icon: const Icon(Icons.grid_on, size: 18),
          label: const Text('启动基础区间网格'),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2962FF),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildAdvancedGridCard(AdvancedGridStrategy g) {
    final isLong = g.direction == 'Long';
    final pnlColor = g.realizedPoints >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: g.active ? const Color(0xFF4FC3F7).withOpacity(0.55) : const Color(0xFF23293A),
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
                  color: isLong ? const Color(0xFFB71C1C) : const Color(0xFF00695C),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(isLong ? '动态做多' : '动态做空', style: const TextStyle(fontSize: 10)),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: g.active ? const Color(0xFF1B5E20) : const Color(0xFF37474F),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(g.active ? '运行中' : '已暂停', style: const TextStyle(fontSize: 10)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${g.name} (${g.symbol})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                icon: Icon(g.active ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 20),
                onPressed: () => widget.controller.toggleAdvancedGrid(g.id),
                tooltip: g.active ? '暂停' : '恢复',
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20, color: Colors.white54),
                onPressed: () => widget.controller.deleteAdvancedGrid(g.id),
                tooltip: '删除',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text('持仓/计划: ${g.heldLots}/${g.planLots}手', style: const TextStyle(fontSize: 12)),
              Text('档位(多/空): ${g.gearLabel}', style: const TextStyle(fontSize: 12, color: Color(0xFF4FC3F7))),
              Text('有效步长: ${g.effectiveStepTicks}t', style: const TextStyle(fontSize: 12)),
              Text('轮次: ${g.pairCount}', style: const TextStyle(fontSize: 12)),
              Text(
                '盈利: ${g.realizedPoints >= 0 ? '+' : ''}${g.realizedPoints.toStringAsFixed(1)}点',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: pnlColor),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '下笔开仓价: ${g.nextOpenPrice.toStringAsFixed(1)} · ${g.lastEvent}',
            style: const TextStyle(fontSize: 11, color: Color(0xFFFFCA28)),
          ),
          const SizedBox(height: 8),
          // Hot plan adjustment buttons (matching LongP2705_pure.py: -10 / -1 / +1 / +10)
          Row(
            children: [
              const Text('计划热调:', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
              const SizedBox(width: 6),
              for (final d in [-10, -1, 1, 10])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => widget.controller.adjustAdvancedGridPlan(g.id, d),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: d < 0 ? const Color(0xFF3E2723) : const Color(0xFF1A237E),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        d > 0 ? '+$d' : '$d',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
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

  Widget _buildBasicGridCard(GridStrategy g) {
    final heldCount = g.levels.where((l) => l.hasPosition).length;
    final profitColor = g.realizedProfit >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: g.active ? const Color(0xFF2962FF).withOpacity(0.5) : const Color(0xFF23293A),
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
                  color: g.active ? const Color(0xFF1B5E20) : const Color(0xFF37474F),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(g.active ? '运行中' : '已暂停', style: const TextStyle(fontSize: 10)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${g.name} (${g.symbol})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              IconButton(
                icon: Icon(g.active ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 20),
                onPressed: () => widget.controller.toggleGrid(g.id),
                tooltip: g.active ? '暂停' : '恢复',
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20, color: Colors.white54),
                onPressed: () => widget.controller.deleteGrid(g.id),
                tooltip: '删除',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '区间 ${g.lowerPrice.toStringAsFixed(1)} ~ ${g.upperPrice.toStringAsFixed(1)} | ${g.gridCount}格 × ${g.lotPerGrid}手 | 模式: ${g.mode}',
            style: const TextStyle(fontSize: 11, color: Color(0xFF8C96AD)),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('持仓格数: $heldCount / ${g.levels.length}', style: const TextStyle(fontSize: 12)),
              Text('套利次数: ${g.completedTrades}', style: const TextStyle(fontSize: 12)),
              Text(
                '网格收益: ${g.realizedProfit >= 0 ? '+' : ''}${g.realizedProfit.toStringAsFixed(1)}',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: profitColor),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '最新动态: ${g.lastTriggerNote}',
            style: const TextStyle(fontSize: 11, color: Color(0xFFFFCA28)),
          ),
        ],
      ),
    );
  }

  Widget _numField(TextEditingController ctrl, String label) {
    return TextField(
      controller: ctrl,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(fontSize: 11, color: Color(0xFF8C96AD)),
        isDense: true,
        filled: true,
        fillColor: const Color(0xFF1C2233),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
