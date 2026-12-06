import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/app_updater.dart';
import '../services/trading_bridge.dart';
import '../widgets/grid_strategy_panel.dart';
import '../widgets/kline_chart.dart';
import '../widgets/orderbook_panel.dart';
import '../widgets/quick_order_panel.dart';

class TradingHomeScreen extends StatefulWidget {
  const TradingHomeScreen({super.key});

  @override
  State<TradingHomeScreen> createState() => _TradingHomeScreenState();
}

class _TradingHomeScreenState extends State<TradingHomeScreen> {
  late final TradingController _ctrl;
  int _tabIndex = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = TradingController();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final acct = _ctrl.snapshot.account;
        final quote = _ctrl.currentQuote;
        final pal = _ctrl.palette;
        final upColor = quote.change >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
        final baseTheme = pal.isLight ? ThemeData.light() : ThemeData.dark();

        return Theme(
          data: baseTheme.copyWith(
            scaffoldBackgroundColor: pal.scaffoldBg,
            appBarTheme: AppBarTheme(
              backgroundColor: pal.cardBg,
              foregroundColor: pal.textPrimary,
              elevation: 0,
            ),
            colorScheme: baseTheme.colorScheme.copyWith(
              primary: const Color(0xFF2962FF),
              secondary: const Color(0xFF4FC3F7),
              surface: pal.cardBg,
            ),
          ),
          child: Scaffold(
            backgroundColor: pal.scaffoldBg,
            appBar: AppBar(
            titleSpacing: 10,
            title: Row(
              children: [
                const Flexible(
                  child: Text(
                    'QuantMobile',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F2B3D),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _ctrl.backendLabel,
                    style: TextStyle(
                      fontSize: 10,
                      color: _ctrl.isTqConnected
                          ? const Color(0xFF4ADE80)
                          : const Color(0xFF4FC3F7),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton.icon(
                onPressed: _showUpdateDialog,
                icon: const Icon(Icons.system_update, size: 14, color: Color(0xFFFFCA28)),
                label: const Text('更新', style: TextStyle(fontSize: 11, color: Color(0xFFFFCA28))),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  minimumSize: Size.zero,
                ),
              ),
              const SizedBox(width: 2),
              // 交易上云开关：点亮=云端交易，点灭=手机本地交易（长按可改云服务器配置）
              GestureDetector(
                onLongPress: _showTqGatewayDialog,
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: _onTapCloudToggle,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: _ctrl.isTqConnected
                          ? const Color(0xFF14532D)
                          : (_ctrl.cloudDesired
                              ? const Color(0xFF3E2723)
                              : const Color(0xFF1C2233)),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: _ctrl.isTqConnected
                            ? const Color(0xFF4ADE80)
                            : const Color(0xFF2E3852),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _ctrl.isTqConnected ? Icons.cloud_done : Icons.cloud_outlined,
                          size: 14,
                          color: _ctrl.isTqConnected
                              ? const Color(0xFF4ADE80)
                              : Colors.white54,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _ctrl.isTqConnected ? '已上云' : '交易上云',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: _ctrl.isTqConnected
                                ? const Color(0xFF4ADE80)
                                : Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: Icon(_ctrl.isRunning ? Icons.pause : Icons.play_arrow, size: 18),
                tooltip: _ctrl.isRunning ? '暂停行情刷新' : '恢复行情刷新',
                onPressed: _ctrl.toggleFeed,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          body: Column(
            children: [
              // Account summary strip + Dual-Account (模拟盘 / 实盘) Switcher
              Container(
                decoration: BoxDecoration(
                  color: _ctrl.isLiveAccount
                      ? (pal.isLight ? const Color(0xFFFFF1F2) : const Color(0xFF2B1418))
                      : pal.cardBg,
                  border: Border(
                    bottom: BorderSide(
                      color: _ctrl.isLiveAccount ? const Color(0xFFEF5350) : pal.border,
                      width: _ctrl.isLiveAccount ? 1.4 : 0.8,
                    ),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _ctrl.isLiveAccount
                                ? const Color(0xFFEF5350).withValues(alpha: 0.2)
                                : const Color(0xFF2962FF).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: _ctrl.isLiveAccount
                                  ? const Color(0xFFEF5350)
                                  : const Color(0xFF38BDF8),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            _ctrl.isLiveAccount ? '⚠ 实盘账户' : '模拟账户',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _ctrl.isLiveAccount
                                  ? const Color(0xFFFF6B6B)
                                  : const Color(0xFF38BDF8),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _ctrl.currentBrokerLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: _ctrl.isLiveAccount
                                  ? const Color(0xFFFCA5A5)
                                  : pal.textSecondary,
                            ),
                          ),
                        ),
                        if (_ctrl.isSwitchingAccount)
                          const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 1.8),
                            ),
                          ),
                        Container(
                          decoration: BoxDecoration(
                            color: pal.cardBg2,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: pal.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildAccountSwitchBtn(
                                label: '模拟盘',
                                selected: !_ctrl.isLiveAccount,
                                activeColor: const Color(0xFF2962FF),
                                textColor: pal.textSecondary,
                                onTap: () => _handleSwitchAccount(toLive: false),
                              ),
                              _buildAccountSwitchBtn(
                                label: '实盘',
                                selected: _ctrl.isLiveAccount,
                                activeColor: const Color(0xFFEF5350),
                                textColor: pal.textSecondary,
                                onTap: () => _handleSwitchAccount(toLive: true),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _metric('动态权益', acct.equity.toStringAsFixed(0), pal.textPrimary, pal.textSecondary),
                        _metric('可用资金', acct.available.toStringAsFixed(0), pal.textPrimary.withOpacity(0.82), pal.textSecondary),
                        _metric(
                          '持仓浮盈',
                          '${acct.unrealizedPnl >= 0 ? '+' : ''}${acct.unrealizedPnl.toStringAsFixed(0)}',
                          acct.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                          pal.textSecondary,
                        ),
                        _metric(
                          '平仓盈亏',
                          '${acct.realizedPnl >= 0 ? '+' : ''}${acct.realizedPnl.toStringAsFixed(0)}',
                          acct.realizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                          pal.textSecondary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Contract selector strip + "+ 合约" manager button
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  itemCount: _ctrl.snapshot.quotes.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    if (idx == _ctrl.snapshot.quotes.length) {
                      return InkWell(
                        onTap: _showContractManagerDialog,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: pal.cardBg2,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF2962FF)),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.add, size: 14, color: Color(0xFF2962FF)),
                              SizedBox(width: 2),
                              Text('合约', style: TextStyle(fontSize: 12, color: Color(0xFF2962FF), fontWeight: FontWeight.w600)),
                            ],
                          ),
                        ),
                      );
                    }
                    final q = _ctrl.snapshot.quotes[idx];
                    final selected = q.symbol == _ctrl.selectedSymbol;
                    final qColor = q.change >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
                    return InkWell(
                      onTap: () => _ctrl.selectSymbol(q.symbol),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: selected
                              ? (pal.isLight ? const Color(0xFFDBEAFE) : const Color(0xFF24304A))
                              : pal.cardBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected ? const Color(0xFF2962FF) : pal.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(q.symbol, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.textPrimary)),
                            const SizedBox(width: 6),
                            Text(
                              q.lastPrice.toStringAsFixed(q.lastPrice >= 1000 ? 1 : 2),
                              style: TextStyle(fontSize: 12, color: qColor),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Active symbol header
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${_ctrl.currentInstrument.name.replaceAll(RegExp(r'\d+$'), '')}  ${quote.symbol.contains('.') ? quote.symbol.split('.').last : quote.symbol}',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: pal.textPrimary),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      quote.lastPrice.toStringAsFixed(quote.lastPrice >= 1000 ? 1 : 2),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: upColor),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${quote.change >= 0 ? '+' : ''}${quote.changePct.toStringAsFixed(2)}%',
                      style: TextStyle(fontSize: 12, color: upColor),
                    ),
                  ],
                ),
              ),

              // Main content
              Expanded(
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    _buildTradeTab(quote),
                    _buildPositionsOrdersTab(),
                    GridStrategyPanel(controller: _ctrl),
                    GridStrategyPanel(controller: _ctrl, nightAuctionOnly: true),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            backgroundColor: pal.cardBg,
            height: 60,
            destinations: [
              const NavigationDestination(icon: Icon(Icons.candlestick_chart), label: '行情下单'),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: _ctrl.snapshot.positions.isNotEmpty,
                  label: Text('${_ctrl.snapshot.positions.length}'),
                  child: const Icon(Icons.account_balance_wallet_outlined),
                ),
                label: '持仓委托',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: _ctrl.activeStrategyCount > 0,
                  label: Text('${_ctrl.activeStrategyCount}'),
                  child: const Icon(Icons.grid_on),
                ),
                label: '策略区',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: _ctrl.nightAuction.running,
                  label: const Text('ON'),
                  child: const Icon(Icons.bolt),
                ),
                label: '夜盘竞价',
              ),
            ],
          ),
        ),
      );
      },
    );
  }

  Widget _buildTradeTab(QuoteTick quote) {
    final pal = _ctrl.palette;
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
      children: [
        KlineChart(
          bars: _ctrl.currentKlines,
          activeGrids: _ctrl.currentSymbolGrids,
          activeAdvancedGrids: _ctrl.currentSymbolAdvancedGrids,
          lastPrice: quote.lastPrice,
          palette: pal,
        ),
        const SizedBox(height: 6),
        // 单按钮一键切换背景：午夜灰 -> 纯黑 -> 白色
        Align(
          alignment: Alignment.centerRight,
          child: InkWell(
            onTap: _ctrl.cycleBgPreset,
            borderRadius: BorderRadius.circular(6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: pal.cardBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: pal.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.palette_outlined, size: 13, color: pal.textSecondary),
                  const SizedBox(width: 4),
                  Text(
                    '背景: ${pal.label}',
                    style: TextStyle(fontSize: 11, color: pal.textPrimary, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 11,
              child: OrderBookPanel(
                quote: quote,
                onSelectPrice: _ctrl.pickLimitPrice,
                palette: pal,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 13,
              child: QuickOrderPanel(controller: _ctrl),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPositionsOrdersTab() {
    final pal = _ctrl.palette;
    final positions = _ctrl.snapshot.positions;
    final orders = _ctrl.snapshot.orders;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('当前持仓 (${positions.length})', style: TextStyle(fontSize: 13, color: pal.textSecondary)),
            if (positions.isNotEmpty)
              TextButton(
                onPressed: () => _ctrl.closeAll(),
                child: const Text('全部清仓', style: TextStyle(color: Color(0xFFFFB74D), fontSize: 12)),
              ),
          ],
        ),
        if (positions.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('暂无持仓', style: TextStyle(color: pal.textSecondary))),
          )
        else
          for (final p in positions) _buildPositionTile(p),
        const SizedBox(height: 12),
        Text('最近委托 / 成交 (${orders.length})', style: TextStyle(fontSize: 13, color: pal.textSecondary)),
        const SizedBox(height: 6),
        if (orders.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('暂无委托记录', style: TextStyle(color: pal.textSecondary))),
          )
        else
          for (final o in orders.take(30)) _buildOrderTile(o),
      ],
    );
  }

  Widget _buildPositionTile(PositionRecord p) {
    final pal = _ctrl.palette;
    final isLong = p.direction == 'Long';
    final pnlColor = p.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: isLong ? const Color(0xFFD32F2F) : const Color(0xFF00897B),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(isLong ? '多' : '空', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p.symbol}  ${p.volume}手', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: pal.textPrimary)),
                Text(
                  '均价 ${p.avgPrice.toStringAsFixed(1)} | 现价 ${p.lastPrice.toStringAsFixed(1)}',
                  style: TextStyle(fontSize: 11, color: pal.textSecondary),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${p.unrealizedPnl >= 0 ? '+' : ''}${p.unrealizedPnl.toStringAsFixed(1)}',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: pnlColor),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => _ctrl.reversePosition(p.symbol, isLong),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                    child: const Text('反手', style: TextStyle(fontSize: 11, color: Color(0xFF4FC3F7))),
                  ),
                  TextButton(
                    onPressed: () => _ctrl.closeAll(symbol: p.symbol),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
                    child: const Text('平仓', style: TextStyle(fontSize: 11, color: Color(0xFFFFB74D))),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOrderTile(OrderRecord o) {
    final pal = _ctrl.palette;
    final isBuy = o.side == 'Buy';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: pal.border),
      ),
      child: Row(
        children: [
          Text(
            '${isBuy ? '买' : '卖'}${o.offset == 'Open' ? '开' : '平'}',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: isBuy ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${o.symbol}  ${o.volume}手 @ ${o.price.toStringAsFixed(1)}', style: TextStyle(fontSize: 12, color: pal.textPrimary)),
                Text('${o.source} · ${o.message}', style: TextStyle(fontSize: 10, color: pal.textSecondary)),
              ],
            ),
          ),
          if (o.status == 'Working')
            TextButton(
              onPressed: () => _ctrl.cancelOrder(o.id),
              child: const Text('撤单', style: TextStyle(fontSize: 11)),
            )
          else
            Text(o.status, style: TextStyle(fontSize: 11, color: pal.textSecondary)),
        ],
      ),
    );
  }

  void _showContractManagerDialog() {
    final symCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final tickCtrl = TextEditingController(text: '1');
    final baseCtrl = TextEditingController(text: '5000');

    const presets = [
      ('DCE.y2705', '豆油2705', 2.0, 8040.0),
      ('CZCE.OI705', '菜油2705', 1.0, 9120.0),
      ('SHFE.au2706', '沪金2706', 0.02, 628.0),
      ('CFFEX.IF2606', '沪深300股指', 0.2, 3960.0),
      ('DCE.m2705', '豆粕2705', 1.0, 2980.0),
    ];

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF131722),
          title: const Text('自选期货合约管理', style: TextStyle(fontSize: 16)),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('当前已选合约（点 ✕ 删除）', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _ctrl.snapshot.instruments.map((inst) {
                      return InputChip(
                        label: Text(inst.symbol, style: const TextStyle(fontSize: 11)),
                        deleteIcon: const Icon(Icons.close, size: 14),
                        onDeleted: _ctrl.snapshot.instruments.length > 1
                            ? () {
                                _ctrl.removeContract(inst.symbol);
                                setDlgState(() {});
                              }
                            : null,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('快捷添加常用合约', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: presets.map((p) {
                      return ActionChip(
                        label: Text('+ ${p.$1}', style: const TextStyle(fontSize: 11)),
                        onPressed: () {
                          _ctrl.addContract(
                            symbol: p.$1,
                            name: p.$2,
                            tickSize: p.$3,
                            basePrice: p.$4,
                          );
                          setDlgState(() {});
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('手动添加任意合约 / 价差合约', style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD))),
                  const SizedBox(height: 6),
                  TextField(
                    controller: symCtrl,
                    style: const TextStyle(fontSize: 12),
                    decoration: const InputDecoration(
                      labelText: '合约代码 (如 DCE.y2705 或 SPC y2705&p2705)',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: nameCtrl,
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            labelText: '名称 (可选)',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 72,
                        child: TextField(
                          controller: tickCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            labelText: 'tick',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('完成'),
            ),
            ElevatedButton(
              onPressed: () {
                final err = _ctrl.addContract(
                  symbol: symCtrl.text,
                  name: nameCtrl.text,
                  tickSize: double.tryParse(tickCtrl.text) ?? 1.0,
                  basePrice: double.tryParse(baseCtrl.text) ?? 5000.0,
                );
                if (err == null) {
                  symCtrl.clear();
                  nameCtrl.clear();
                  setDlgState(() {});
                }
              },
              child: const Text('添加合约'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showUpdateDialog() async {
    final saved = await AppUpdater.loadConfig();
    if (!mounted) return;
    final urlCtrl = TextEditingController(text: saved.checkUrl);
    final tokCtrl = TextEditingController(text: saved.token);
    String status = '当前版本：v${AppUpdater.currentVersion} (build ${AppUpdater.currentBuild})';
    UpdateInfo? found;
    double? progress;
    int receivedBytes = 0;
    int totalBytes = 0;
    bool busy = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF131722),
          title: const Text('私有安全自动更新', style: TextStyle(fontSize: 16)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(status, style: const TextStyle(fontSize: 12, color: Color(0xFFFFCA28))),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('GitHub 私有源', style: TextStyle(fontSize: 11)),
                      onPressed: () => setDlgState(() => urlCtrl.text = AppUpdater.defaultCheckUrl),
                    ),
                    ActionChip(
                      label: const Text('局域网秒更源', style: TextStyle(fontSize: 11)),
                      onPressed: () => setDlgState(() => urlCtrl.text = AppUpdater.lanCheckUrl),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: urlCtrl,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    labelText: '更新源地址',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: tokCtrl,
                  obscureText: true,
                  style: const TextStyle(fontSize: 11),
                  decoration: const InputDecoration(
                    labelText: '私有仓库 Token (填一次自动记住)',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                if (found != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    '发现新版本 v${found!.version}\n${found!.releaseNotes}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF4FC3F7)),
                  ),
                ],
                if (busy || progress != null) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: (progress != null && progress! > 0) ? progress : null,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    totalBytes > 0
                        ? '已下载 ${(receivedBytes / 1048576).toStringAsFixed(1)} / ${(totalBytes / 1048576).toStringAsFixed(1)} MB (${((progress ?? 0) * 100).toStringAsFixed(0)}%)'
                        : receivedBytes > 0
                            ? '已下载 ${(receivedBytes / 1048576).toStringAsFixed(1)} MB...'
                            : '正在连接服务器...',
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(ctx).pop(),
              child: const Text('关闭'),
            ),
            if (found == null)
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        setDlgState(() {
                          busy = true;
                          status = '正在保存配置并检查新版本...';
                        });
                        await AppUpdater.saveConfig(urlCtrl.text, tokCtrl.text);
                        try {
                          final info = await AppUpdater.checkForUpdate(
                            checkUrl: urlCtrl.text.trim(),
                            bearerToken: tokCtrl.text.trim(),
                          );
                          setDlgState(() {
                            busy = false;
                            found = info;
                            status = info == null ? '当前已是最新版本' : '检测到新版本 v${info.version}';
                          });
                        } catch (e) {
                          setDlgState(() {
                            busy = false;
                            status = '检查失败: $e';
                          });
                        }
                      },
                child: const Text('检查更新'),
              )
            else
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        setDlgState(() {
                          busy = true;
                          progress = 0.0;
                          receivedBytes = 0;
                          totalBytes = 0;
                          status = '正在连接下载服务器...';
                        });
                        try {
                          await AppUpdater.downloadAndInstall(
                            info: found!,
                            bearerToken: tokCtrl.text.trim(),
                            onStage: (s) {
                              if (!ctx.mounted) return;
                              setDlgState(() => status = s);
                            },
                            onProgress: (p, r, t) {
                              if (!ctx.mounted) return;
                              setDlgState(() {
                                progress = p >= 0 ? p : null;
                                receivedBytes = r;
                                totalBytes = t;
                              });
                            },
                          );
                          if (!ctx.mounted) return;
                          setDlgState(() {
                            busy = false;
                            status = '已拉起安卓安装器';
                          });
                        } catch (e) {
                          if (!ctx.mounted) return;
                          setDlgState(() {
                            busy = false;
                            progress = null;
                            status = '更新失败: $e';
                          });
                        }
                      },
                child: const Text('立即下载安装'),
              ),
          ],
        ),
      ),
    );
  }

  void _onTapCloudToggle() {
    if (_ctrl.isTqConnected || _ctrl.cloudDesired) {
      // 已点亮 -> 点一下直接点灭，切回手机本地交易（行情仍保持自动实时直连！）
      _ctrl.turnOffCloudTrading();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(milliseconds: 1400),
          content: Text('已切回手机本地交易（实时行情保持自动直连）'),
        ),
      );
      return;
    }
    if (_ctrl.hasSavedCloudConfig) {
      _ctrl.saveAndConnectCloud(
        url: _ctrl.tqGatewayUrl!,
        username: _ctrl.savedCloudUser,
        password: _ctrl.savedCloudPass,
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          duration: Duration(milliseconds: 1400),
          content: Text('正在连接云端交易服务器...（长按「交易上云」可修改服务器配置）'),
        ),
      );
    } else {
      _showTqGatewayDialog();
    }
  }

  void _showTqGatewayDialog() {
    var initUrl = _ctrl.tqGatewayUrl ?? '';
    var initTok = _ctrl.savedCloudUser ?? '';
    if (initUrl.contains('?token=')) {
      final u = Uri.tryParse(initUrl);
      if (u != null && u.queryParameters['token'] != null) {
        initTok = u.queryParameters['token']!;
        initUrl = '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}';
      }
    }
    final urlCtrl = TextEditingController(text: initUrl);
    final tokCtrl = TextEditingController(text: initTok);
    final passCtrl = TextEditingController(text: _ctrl.savedCloudPass ?? '');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131722),
        title: const Text('交易上云配置', style: TextStyle(fontSize: 16)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '行情已默认自动直连交易所实时盘口。\n填入你的云服务器地址：支持 HTTP Hub (http://x.x.x.x:8766) 或 TqGateway WebSocket (ws://x.x.x.x:8765)，仅保存在手机本地，填一次永久记住；长按「交易上云」可重设：',
                style: TextStyle(fontSize: 11, color: Color(0xFF8C96AD), height: 1.4),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  labelText: '云网关地址 (HTTP 8766 / WS 8765)',
                  hintText: 'http://x.x.x.x:8766 或 ws://x.x.x.x:8765 (可带 ?token=...)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: tokCtrl,
                obscureText: true,
                style: const TextStyle(fontSize: 12),
                decoration: const InputDecoration(
                  labelText: '云端 Token (上方链接已含可留空)',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
              ),
              if (_ctrl.tqStatusMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  _ctrl.tqStatusMessage!,
                  style: const TextStyle(fontSize: 11, color: Color(0xFFFFB74D)),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_ctrl.isTqConnected || _ctrl.cloudDesired)
            TextButton(
              onPressed: () {
                _ctrl.turnOffCloudTrading();
                Navigator.of(ctx).pop();
              },
              child: const Text('点灭切回本地', style: TextStyle(color: Color(0xFFEF5350))),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () {
              var finalUrl = urlCtrl.text.trim();
              final tok = tokCtrl.text.trim();
              if (finalUrl.isNotEmpty) {
                if (!finalUrl.startsWith('http://') &&
                    !finalUrl.startsWith('https://') &&
                    !finalUrl.startsWith('ws://') &&
                    !finalUrl.startsWith('wss://')) {
                  finalUrl = 'http://$finalUrl';
                }
                final parsed = Uri.tryParse(finalUrl);
                if (parsed != null && !parsed.hasPort) {
                  if (parsed.scheme == 'http' || parsed.scheme == 'https') {
                    finalUrl = '${parsed.scheme}://${parsed.host}:8766${parsed.path}${parsed.hasQuery ? '?${parsed.query}' : ''}';
                  } else if (parsed.scheme == 'ws' || parsed.scheme == 'wss') {
                    finalUrl = '${parsed.scheme}://${parsed.host}:8765${parsed.path}${parsed.hasQuery ? '?${parsed.query}' : ''}';
                  }
                }
                if (tok.isNotEmpty && !finalUrl.contains('token=')) {
                  final sep = finalUrl.contains('?') ? '&' : '?';
                  finalUrl = '$finalUrl${sep}token=${Uri.encodeComponent(tok)}';
                }
                _ctrl.saveAndConnectCloud(
                  url: finalUrl,
                  username: tok,
                  password: passCtrl.text,
                );
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('点亮上云'),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountSwitchBtn({
    required String label,
    required bool selected,
    required Color activeColor,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: _ctrl.isSwitchingAccount ? null : onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
            color: selected ? Colors.white : textColor,
          ),
        ),
      ),
    );
  }

  Future<void> _handleSwitchAccount({required bool toLive}) async {
    if (!_ctrl.isTqConnected) {
      if (toLive) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先连接云端网关后再切换至实盘账户')),
        );
        _showTqGatewayDialog();
      }
      return;
    }
    if (toLive && _ctrl.isLiveAccount) return;
    if (!toLive && !_ctrl.isLiveAccount) return;

    if (toLive) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF131722),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFFEF5350), size: 20),
              SizedBox(width: 6),
              Text('切换至实盘账户', style: TextStyle(fontSize: 15, color: Color(0xFFEF5350))),
            ],
          ),
          content: const Text(
            '切换后将连接实盘期货资金账号，手动下单与策略自动委托均会真实成交。确认继续？',
            style: TextStyle(fontSize: 12.5, height: 1.4),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF5350), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认切实盘'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    final targetMode = toLive ? 'live' : (_ctrl.hasKqConfig ? 'kq' : 'sim');
    final err = await _ctrl.switchAccountMode(targetMode);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1600),
        content: Text(err ?? (toLive ? '已切换至实盘账户，请谨慎下单' : '已切换至模拟盘账户')),
      ),
    );
  }

  Widget _metric(String label, String value, Color valueColor, Color labelColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 10, color: labelColor)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
