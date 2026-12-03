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
  final _nameCtrl = TextEditingController();
  final _lowerCtrl = TextEditingController();
  final _upperCtrl = TextEditingController();
  final _countCtrl = TextEditingController(text: '8');
  final _lotCtrl = TextEditingController(text: '1');
  final _slCtrl = TextEditingController();
  final _tpCtrl = TextEditingController();

  String _mode = 'Neutral'; // LongOnly | ShortOnly | Neutral
  String _spacing = 'Arithmetic'; // Arithmetic | Geometric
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
    _nameCtrl.text = '${inst.name} 震荡网格';
    _lowerCtrl.text = (p - span).toStringAsFixed(p >= 1000 ? 1 : 2);
    _upperCtrl.text = (p + span).toStringAsFixed(p >= 1000 ? 1 : 2);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _lowerCtrl.dispose();
    _upperCtrl.dispose();
    _countCtrl.dispose();
    _lotCtrl.dispose();
    _slCtrl.dispose();
    _tpCtrl.dispose();
    super.dispose();
  }

  void _createGrid() {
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
        content: Text(err ?? '网格策略已启动，将在 K 线图上显示网格线'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final grids = widget.controller.snapshot.grids;
    final quote = widget.controller.currentQuote;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        // Creation Card
        Container(
          padding: const EdgeInsets.all(12),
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
                    '新建网格策略 (${quote.symbol})',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  TextButton(
                    onPressed: () => setState(_prefillDefaults),
                    child: const Text('按现价填充区间', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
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
                onPressed: _createGrid,
                icon: const Icon(Icons.grid_on, size: 18),
                label: const Text('启动模拟网格策略'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2962FF),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '运行中的网格策略 (${grids.length})',
          style: const TextStyle(fontSize: 13, color: Color(0xFF8C96AD)),
        ),
        const SizedBox(height: 8),
        if (grids.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('暂无网格策略，点击上方按钮一键创建', style: TextStyle(color: Colors.white38)),
            ),
          )
        else
          for (final g in grids) _buildGridCard(g),
      ],
    );
  }

  Widget _buildGridCard(GridStrategy g) {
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
