import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/trading_models.dart';
import '../services/app_updater.dart';
import '../services/trading_bridge.dart';
import '../widgets/dom_order_panel.dart';
import '../widgets/grid_strategy_panel.dart';
import '../widgets/kline_chart.dart';
import '../widgets/orderbook_panel.dart';
import '../widgets/quick_order_panel.dart';

class TradingHomeScreen extends StatefulWidget {
  const TradingHomeScreen({super.key});

  @override
  State<TradingHomeScreen> createState() => _TradingHomeScreenState();
}

class _TradingHomeScreenState extends State<TradingHomeScreen> with WidgetsBindingObserver {
  late final TradingController _ctrl;
  int _tabIndex = 0;
  bool _showDomOrder = true;
  bool _useSplitOrder = true;
  bool _showKlineInTrade = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = TradingController();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _ctrl.setAppBackground(false);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _ctrl.setAppBackground(true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
            titleSpacing: 8,
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'QuantMobile',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F2B3D),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _ctrl.backendLabel,
                      maxLines: 1,
                      softWrap: false,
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
            ),
            actions: [
              TextButton.icon(
                onPressed: _showUpdateDialog,
                icon: const Icon(Icons.system_update, size: 13, color: Color(0xFFFFCA28)),
                label: const Text('更新', maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11, color: Color(0xFFFFCA28))),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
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
                          maxLines: 1,
                          softWrap: false,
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
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
              ),
            ],
          ),
          body: Column(
            children: [
              // Account summary strip (广金实盘账户)
              Container(
                decoration: BoxDecoration(
                  color: _ctrl.isLiveAccount
                      ? (pal.isLight ? const Color(0xFFFFF1F2) : const Color(0xFF2B1418))
                      : pal.cardBg,
                  border: Border(
                    bottom: BorderSide(
                      color: _ctrl.isLiveAccount ? const Color(0xFFEF5350) : pal.border,
                      width: _ctrl.isLiveAccount ? 1.2 : 0.8,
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
                                ? const Color(0xFFEF5350).withOpacity(0.2)
                                : const Color(0xFF2962FF).withOpacity(0.14),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: _ctrl.isLiveAccount
                                  ? const Color(0xFFEF5350)
                                  : const Color(0xFF38BDF8),
                              width: 0.8,
                            ),
                          ),
                          child: Text(
                            _ctrl.isLiveAccount ? '广金实盘' : '未上云(本地)',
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
                            _ctrl.isTqConnected ? _ctrl.currentBrokerLabel : '点右上角「交易上云」接入 G广金期货 实盘',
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
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(child: Padding(padding: const EdgeInsets.only(right: 6), child: _metric('动态权益', acct.equity.toStringAsFixed(0), pal.textPrimary, pal.textSecondary))),
                        Expanded(child: Padding(padding: const EdgeInsets.only(right: 6), child: _metric('可用资金', acct.available.toStringAsFixed(0), pal.textPrimary.withOpacity(0.82), pal.textSecondary))),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _metric(
                              '持仓浮盈',
                              '${acct.unrealizedPnl >= 0 ? '+' : ''}${acct.unrealizedPnl.toStringAsFixed(0)}',
                              acct.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                              pal.textSecondary,
                            ),
                          ),
                        ),
                        Expanded(
                          child: _metric(
                            '平仓盈亏',
                            '${acct.realizedPnl >= 0 ? '+' : ''}${acct.realizedPnl.toStringAsFixed(0)}',
                            acct.realizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                            pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Contract selector strip + "+ 合约" manager button (prioritize active/traded symbols first)
              Builder(
                builder: (ctx) {
                  final activeSyms = <String>{
                    for (final g in _ctrl.snapshot.advancedGrids)
                      if (g.active) g.symbol,
                    for (final p in _ctrl.snapshot.positions)
                      if (p.volume > 0) p.symbol,
                    for (final o in _ctrl.snapshot.orders)
                      if (o.status == 'Working') o.symbol,
                  };
                  final tradedSyms = <String>{
                    for (final t in _ctrl.snapshot.trades) t.symbol,
                  };
                  int symScore(String sym) => activeSyms.contains(sym) ? 2 : (tradedSyms.contains(sym) ? 1 : 0);
                  final sortedQuotes = List<QuoteTick>.from(_ctrl.snapshot.quotes)
                    ..sort((a, b) => symScore(b.symbol).compareTo(symScore(a.symbol)));
                  return SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      itemCount: sortedQuotes.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (context, idx) {
                        if (idx == sortedQuotes.length) {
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
                        final q = sortedQuotes[idx];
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
                  );
                },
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
                label: '竞价策略',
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
    final sym = _ctrl.selectedSymbol;
    final symPos = _ctrl.snapshot.positions.where((p) => p.symbol == sym).toList();
    final symOrders = _ctrl.snapshot.orders
        .where((o) => o.symbol == sym && o.status == 'Working')
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
      children: [
        // 顶部模式条：分栏下单 / 原版DOM / K线显隐 / 背景切换
        Row(
          children: [
            InkWell(
              onTap: () => setState(() {
                _showDomOrder = true;
                _useSplitOrder = true;
              }),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (_showDomOrder && _useSplitOrder) ? const Color(0xFF2962FF).withOpacity(0.18) : pal.cardBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: (_showDomOrder && _useSplitOrder) ? const Color(0xFF2962FF) : pal.border),
                ),
                child: Text(
                  '分栏下单',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: (_showDomOrder && _useSplitOrder) ? const Color(0xFF93C5FD) : pal.textPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            InkWell(
              onTap: () => setState(() {
                _showDomOrder = true;
                _useSplitOrder = false;
              }),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: (_showDomOrder && !_useSplitOrder) ? const Color(0xFF2962FF).withOpacity(0.18) : pal.cardBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: (_showDomOrder && !_useSplitOrder) ? const Color(0xFF2962FF) : pal.border),
                ),
                child: Text(
                  '原版DOM',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: (_showDomOrder && !_useSplitOrder) ? const Color(0xFF93C5FD) : pal.textPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            InkWell(
              onTap: () => setState(() => _showKlineInTrade = !_showKlineInTrade),
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _showKlineInTrade ? (pal.isLight ? const Color(0xFFDBEAFE) : const Color(0xFF1F2B44)) : pal.cardBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: pal.border),
                ),
                child: Text(
                  _showKlineInTrade ? '收起K线' : '显示K线',
                  style: TextStyle(fontSize: 11, color: pal.textPrimary),
                ),
              ),
            ),
            const Spacer(),
            InkWell(
              onTap: _ctrl.cycleBgPreset,
              borderRadius: BorderRadius.circular(6),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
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
                      pal.label,
                      style: TextStyle(fontSize: 11, color: pal.textPrimary, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_showKlineInTrade) ...[
          const SizedBox(height: 6),
          KlineChart(
            bars: _ctrl.currentKlines,
            activeGrids: _ctrl.currentSymbolGrids,
            activeAdvancedGrids: _ctrl.currentSymbolAdvancedGrids,
            lastPrice: quote.lastPrice,
            palette: pal,
          ),
        ],
        const SizedBox(height: 6),
        if (_showDomOrder)
          DomOrderPanel(controller: _ctrl, splitMode: _useSplitOrder)
        else ...[
          // 无限易风格：当前合约持仓快捷条
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: pal.cardBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: pal.border),
            ),
            child: symPos.isEmpty
                ? Text('当前合约无持仓', style: TextStyle(fontSize: 11, color: pal.textSecondary))
                : Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      for (final p in symPos)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${p.direction == 'Long' ? '多' : '空'}${p.volume}手',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: p.direction == 'Long' ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '@${p.avgPrice.toStringAsFixed(1)} (${p.unrealizedPnl >= 0 ? '+' : ''}${p.unrealizedPnl.toStringAsFixed(0)})',
                              style: TextStyle(fontSize: 10.5, color: pal.textSecondary),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () => _ctrl.reversePosition(sym, p.direction == 'Long'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: pal.isLight ? const Color(0xFFDBEAFE) : const Color(0xFF1F2B44),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text('反手', style: TextStyle(fontSize: 9.5, color: pal.isLight ? const Color(0xFF1D4ED8) : const Color(0xFF93C5FD))),
                              ),
                            ),
                          ],
                        ),
                    ],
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
        if (symOrders.isNotEmpty) ...[
          const SizedBox(height: 8),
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
                  '本合约在途挂单 (${symOrders.length})',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: pal.textPrimary),
                ),
                const SizedBox(height: 4),
                for (final o in symOrders)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Text(
                          '${o.side == 'Buy' ? '买' : '卖'}${o.offset == 'Open' ? '开' : '平'}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: o.side == 'Buy' ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${o.volume - o.filledVolume}/${o.volume}手 @ ${o.price.toStringAsFixed(o.price >= 1000 ? 1 : 2)}',
                          style: TextStyle(fontSize: 11, color: pal.textPrimary),
                        ),
                        const Spacer(),
                        InkWell(
                          onTap: () => _ctrl.cancelOrder(o.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF7F1D1D).withOpacity(0.35),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFEF5350).withOpacity(0.6)),
                            ),
                            child: const Text('撤单', style: TextStyle(fontSize: 10.5, color: Color(0xFFFCA5A5))),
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
    );
  }

  Widget _buildPositionsOrdersTab() {
    final pal = _ctrl.palette;
    final positions = _ctrl.snapshot.positions;
    final orders = _ctrl.snapshot.orders;
    final filledOrders = _ctrl.isTqConnected
        ? _ctrl.snapshot.trades
        : (_ctrl.snapshot.trades.isNotEmpty
            ? _ctrl.snapshot.trades
            : orders.where((o) => o.filledVolume > 0 || o.status == 'Filled').toList());
    final workingOrders = orders.where((o) => o.status == 'Working').toList();
    final otherOrders = orders.where((o) => o.status != 'Working' && o.filledVolume == 0 && o.status != 'Filled').toList();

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
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(child: Text('暂无持仓', style: TextStyle(color: pal.textSecondary))),
          )
        else
          _buildPositionsTable(positions),
        const SizedBox(height: 12),
        Text('成交记录 (${filledOrders.length})', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFFFFCA28))),
        const SizedBox(height: 6),
        if (filledOrders.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(child: Text('暂无成交记录', style: TextStyle(color: pal.textSecondary, fontSize: 12))),
          )
        else ...[
          _buildFillSummaryTable(filledOrders),
          _buildOrdersTable(filledOrders.take(30).toList(), isFillTable: true),
        ],
        const SizedBox(height: 12),
        Text('当前挂单 (${workingOrders.length})', style: TextStyle(fontSize: 13, color: pal.textSecondary)),
        const SizedBox(height: 6),
        if (workingOrders.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(child: Text('暂无挂单', style: TextStyle(color: pal.textSecondary, fontSize: 12))),
          )
        else
          _buildOrdersTable(workingOrders.take(30).toList()),
        if (otherOrders.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('已撤 / 其它委托 (${otherOrders.length})', style: TextStyle(fontSize: 12, color: pal.textSecondary)),
          const SizedBox(height: 6),
          _buildOrdersTable(otherOrders.take(15).toList()),
        ],
      ],
    );
  }

  static String _shortSym(String sym) => sym.contains('.') ? sym.split('.').last : sym;

  Widget _tblCell(String text, {TextAlign align = TextAlign.left, Color? color, bool bold = false, double size = 11}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Text(
        text,
        textAlign: align,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: size,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          color: color ?? _ctrl.palette.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  Widget _buildPositionsTable(List<PositionRecord> positions) {
    final pal = _ctrl.palette;
    return Container(
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: Table(
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: const {
          0: FlexColumnWidth(1.5),
          1: FlexColumnWidth(1.1),
          2: FlexColumnWidth(1.8),
          3: FlexColumnWidth(1.3),
        },
        border: TableBorder(horizontalInside: BorderSide(color: pal.border, width: 0.5)),
        children: [
          TableRow(
            decoration: BoxDecoration(color: pal.cardBg2, borderRadius: const BorderRadius.vertical(top: Radius.circular(8))),
            children: [
              _tblCell('合约', color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell('方向/手', align: TextAlign.center, color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell('均价/现价', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell('浮盈', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
            ],
          ),
          for (final p in positions) ...[
            () {
              final isLong = p.direction == 'Long';
              final pnlColor = p.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
              return TableRow(
                children: [
                  _tblCell(_shortSym(p.symbol), bold: true, size: 10.5),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: isLong ? const Color(0xFFD32F2F) : const Color(0xFF00897B),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '${isLong ? '多' : '空'}${p.volume}',
                          maxLines: 1,
                          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                  _tblCell('${p.avgPrice.toStringAsFixed(0)}/${p.lastPrice.toStringAsFixed(0)}', align: TextAlign.right, color: pal.textSecondary, size: 10.5),
                  _tblCell('${p.unrealizedPnl >= 0 ? '+' : ''}${p.unrealizedPnl.toStringAsFixed(0)}', align: TextAlign.right, color: pnlColor, bold: true),
                ],
              );
            }(),
          ],
        ],
      ),
    );
  }

  static String _zhStatus(String s) {
    switch (s) {
      case 'Filled':
        return '已成交';
      case 'Working':
        return '挂单中';
      case 'Cancelled':
        return '已撤单';
      case 'Rejected':
        return '已拒单';
      default:
        return s;
    }
  }

  static String _zhSource(String s) {
    switch (s.toLowerCase()) {
      case 'live':
        return '实盘';
      case 'sim':
        return '模拟';
      case 'manual':
        return '手动';
      case 'grid':
        return '网格';
      case 'gateway':
        return '网关';
      case 'auction':
        return '竞价';
      default:
        return s;
    }
  }

  Widget _buildFillSummaryTable(List<OrderRecord> filledOrders) {
    final pal = _ctrl.palette;
    final srvSummary = _ctrl.snapshot.tradeSummary;
    final bySym = <String, Map<String, List<double>>>{};
    var totalLots = 0;
    var totalCount = 0;
    if (srvSummary.isNotEmpty) {
      for (final row in srvSummary) {
        final sym = '${row['symbol'] ?? ''}';
        final side = '${row['side'] ?? 'Buy'}';
        final offset = '${row['offset'] ?? 'Open'}';
        final vol = (row['volume'] as num?)?.toInt() ?? 0;
        final avg = (row['avg_price'] as num?)?.toDouble() ?? 0.0;
        final cnt = (row['count'] as num?)?.toInt() ?? vol;
        totalLots += vol;
        totalCount += cnt;
        final dirKey = '${side == 'Buy' ? '买' : '卖'}${offset == 'Open' ? '开' : '平'}';
        final symMap = bySym.putIfAbsent(sym, () => {});
        final agg = symMap.putIfAbsent(dirKey, () => [0.0, 0.0]);
        agg[0] += vol;
        agg[1] += vol * avg;
      }
    } else {
      totalCount = filledOrders.length;
      for (final o in filledOrders) {
        final vol = o.filledVolume > 0 ? o.filledVolume : o.volume;
        final px = o.filledPrice > 0 ? o.filledPrice : o.price;
        totalLots += vol;
        final dirKey = '${o.side == 'Buy' ? '买' : '卖'}${o.offset == 'Open' ? '开' : '平'}';
        final symMap = bySym.putIfAbsent(o.symbol, () => {});
        final agg = symMap.putIfAbsent(dirKey, () => [0.0, 0.0]);
        agg[0] += vol;
        agg[1] += vol * px;
      }
    }

    final rows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(color: pal.cardBg2, borderRadius: const BorderRadius.vertical(top: Radius.circular(8))),
        children: [
          _tblCell('汇总·合约', color: const Color(0xFFFFCA28), bold: true, size: 10.5),
          _tblCell('方向', align: TextAlign.center, color: pal.textSecondary, bold: true, size: 10.5),
          _tblCell('总手数', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
          _tblCell('均价', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
        ],
      ),
    ];
    for (final entry in bySym.entries) {
      for (final d in entry.value.entries) {
        final vol = d.value[0].toInt();
        final avg = d.value[1] / (d.value[0] > 0 ? d.value[0] : 1.0);
        final isBuy = d.key.startsWith('买');
        rows.add(TableRow(
          children: [
            _tblCell(_shortSym(entry.key), bold: true),
            _tblCell(d.key, align: TextAlign.center, color: isBuy ? const Color(0xFFEF5350) : const Color(0xFF26A69A), bold: true),
            _tblCell('$vol手', align: TextAlign.right),
            _tblCell(avg.toStringAsFixed(1), align: TextAlign.right, color: pal.textSecondary),
          ],
        ));
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFFFCA28).withOpacity(0.45)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('成交汇总', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFFFFCA28))),
                Text('共 $totalCount 笔 · 合计 $totalLots 手', style: TextStyle(fontSize: 10.5, color: pal.textSecondary)),
              ],
            ),
          ),
          Table(
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            columnWidths: const {
              0: FlexColumnWidth(1.5),
              1: FlexColumnWidth(1.0),
              2: FlexColumnWidth(1.1),
              3: FlexColumnWidth(1.4),
            },
            border: TableBorder(horizontalInside: BorderSide(color: pal.border, width: 0.5)),
            children: rows,
          ),
        ],
      ),
    );
  }

  Widget _buildOrdersTable(List<OrderRecord> list, {bool isFillTable = false}) {
    final pal = _ctrl.palette;
    return Container(
      decoration: BoxDecoration(
        color: pal.cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: Table(
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: const {
          0: FlexColumnWidth(1.5),
          1: FlexColumnWidth(0.85),
          2: FlexColumnWidth(0.85),
          3: FlexColumnWidth(1.2),
          4: FlexColumnWidth(1.4),
        },
        border: TableBorder(horizontalInside: BorderSide(color: pal.border, width: 0.5)),
        children: [
          TableRow(
            decoration: BoxDecoration(color: pal.cardBg2, borderRadius: const BorderRadius.vertical(top: Radius.circular(8))),
            children: [
              _tblCell('合约', color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell('买卖', align: TextAlign.center, color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell('手数', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell(isFillTable ? '成交价' : '委托价', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
              _tblCell(isFillTable ? '来源/时间' : '状态', align: TextAlign.right, color: pal.textSecondary, bold: true, size: 10.5),
            ],
          ),
          for (final o in list) ...[
            () {
              final isBuy = o.side == 'Buy';
              final showVol = o.filledVolume > 0 ? o.filledVolume : o.volume;
              final showPx = o.filledPrice > 0 ? o.filledPrice : o.price;
              final stZh = _zhStatus(o.status);
              final srcZh = _zhSource(o.source);
              final timeText = (o.message.isNotEmpty && o.message != 'Filled') ? o.message : stZh;
              return TableRow(
                children: [
                  _tblCell(_shortSym(o.symbol), bold: true, size: 10.5),
                  _tblCell('${isBuy ? '买' : '卖'}${o.offset == 'Open' ? '开' : '平'}',
                      align: TextAlign.center,
                      color: isBuy ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                      bold: true),
                  _tblCell('$showVol', align: TextAlign.right),
                  _tblCell(showPx.toStringAsFixed(1), align: TextAlign.right),
                  if (o.status == 'Working')
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: InkWell(
                          onTap: () => _ctrl.cancelOrder(o.id),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEF5350).withOpacity(0.15),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFEF5350).withOpacity(0.4)),
                            ),
                            child: const Text('撤单', style: TextStyle(fontSize: 10.5, color: Color(0xFFEF5350), fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ),
                    )
                  else
                    _tblCell(
                      isFillTable ? '$srcZh·$timeText' : '$srcZh·$stZh',
                      align: TextAlign.right,
                      color: o.status == 'Filled' ? const Color(0xFF4ADE80) : pal.textSecondary,
                      size: 10,
                    ),
                ],
              );
            }(),
          ],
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
                      label: const Text('111云高速源', style: TextStyle(fontSize: 11)),
                      onPressed: () => setDlgState(() => urlCtrl.text = AppUpdater.defaultCheckUrl),
                    ),
                    ActionChip(
                      label: const Text('局域网秒更源', style: TextStyle(fontSize: 11)),
                      onPressed: () => setDlgState(() => urlCtrl.text = AppUpdater.lanCheckUrl),
                    ),
                    ActionChip(
                      label: const Text('GitHub 备用源', style: TextStyle(fontSize: 11)),
                      onPressed: () => setDlgState(() => urlCtrl.text = AppUpdater.githubCheckUrl),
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
    var initUrl = (_ctrl.tqGatewayUrl ?? '').trim().isNotEmpty
        ? _ctrl.tqGatewayUrl!.trim()
        : TradingController.defaultCloudGatewayUrl;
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

  Widget _metric(String label, String value, Color valueColor, Color labelColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 10, color: labelColor)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: valueColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
