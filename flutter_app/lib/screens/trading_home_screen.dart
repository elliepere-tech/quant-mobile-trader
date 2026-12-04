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
        final upColor = quote.change >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);

        return Scaffold(
          appBar: AppBar(
            titleSpacing: 12,
            title: Row(
              children: [
                const Text('QuantMobile 模拟盘', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F2B3D),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _ctrl.backendLabel,
                    style: const TextStyle(fontSize: 10, color: Color(0xFF4FC3F7)),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.system_update, size: 20),
                tooltip: '检查更新 (v${AppUpdater.currentVersion})',
                onPressed: _showUpdateDialog,
              ),
              IconButton(
                icon: Icon(
                  _ctrl.isTqConnected ? Icons.cloud_done : Icons.cloud_off,
                  color: _ctrl.isTqConnected ? const Color(0xFF4FC3F7) : Colors.white70,
                ),
                tooltip: '连接天勤网关',
                onPressed: _showTqGatewayDialog,
              ),
              IconButton(
                icon: Icon(_ctrl.isRunning ? Icons.pause : Icons.play_arrow),
                tooltip: _ctrl.isRunning ? '暂停模拟行情' : '恢复模拟行情',
                onPressed: _ctrl.toggleFeed,
              ),
            ],
          ),
          body: Column(
            children: [
              // Account summary strip
              Container(
                color: const Color(0xFF131722),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _metric('动态权益', acct.equity.toStringAsFixed(0), Colors.white),
                    _metric('可用资金', acct.available.toStringAsFixed(0), Colors.white70),
                    _metric(
                      '持仓浮盈',
                      '${acct.unrealizedPnl >= 0 ? '+' : ''}${acct.unrealizedPnl.toStringAsFixed(0)}',
                      acct.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                    ),
                    _metric(
                      '平仓盈亏',
                      '${acct.realizedPnl >= 0 ? '+' : ''}${acct.realizedPnl.toStringAsFixed(0)}',
                      acct.realizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A),
                    ),
                  ],
                ),
              ),

              // Contract selector strip
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  itemCount: _ctrl.snapshot.quotes.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, idx) {
                    final q = _ctrl.snapshot.quotes[idx];
                    final selected = q.symbol == _ctrl.selectedSymbol;
                    final qColor = q.change >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
                    return InkWell(
                      onTap: () => _ctrl.selectSymbol(q.symbol),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: selected ? const Color(0xFF24304A) : const Color(0xFF131722),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: selected ? const Color(0xFF2962FF) : const Color(0xFF23293A),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(q.symbol, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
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
                    Text(
                      '${_ctrl.currentInstrument.name} (${quote.symbol})',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    Text(
                      quote.lastPrice.toStringAsFixed(quote.lastPrice >= 1000 ? 1 : 2),
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: upColor),
                    ),
                    const SizedBox(width: 8),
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
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tabIndex,
            onDestinationSelected: (i) => setState(() => _tabIndex = i),
            backgroundColor: const Color(0xFF131722),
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
            ],
          ),
        );
      },
    );
  }

  Widget _buildTradeTab(QuoteTick quote) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
      children: [
        KlineChart(
          bars: _ctrl.currentKlines,
          activeGrids: _ctrl.currentSymbolGrids,
          activeAdvancedGrids: _ctrl.currentSymbolAdvancedGrids,
          lastPrice: quote.lastPrice,
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 11,
              child: OrderBookPanel(
                quote: quote,
                onSelectPrice: _ctrl.pickLimitPrice,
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
    final positions = _ctrl.snapshot.positions;
    final orders = _ctrl.snapshot.orders;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('当前持仓 (${positions.length})', style: const TextStyle(fontSize: 13, color: Color(0xFF8C96AD))),
            if (positions.isNotEmpty)
              TextButton(
                onPressed: () => _ctrl.closeAll(),
                child: const Text('全部清仓', style: TextStyle(color: Color(0xFFFFB74D), fontSize: 12)),
              ),
          ],
        ),
        if (positions.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('暂无持仓', style: TextStyle(color: Colors.white38))),
          )
        else
          for (final p in positions) _buildPositionTile(p),
        const SizedBox(height: 12),
        Text('最近委托 / 成交 (${orders.length})', style: const TextStyle(fontSize: 13, color: Color(0xFF8C96AD))),
        const SizedBox(height: 6),
        if (orders.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('暂无委托记录', style: TextStyle(color: Colors.white38))),
          )
        else
          for (final o in orders.take(30)) _buildOrderTile(o),
      ],
    );
  }

  Widget _buildPositionTile(PositionRecord p) {
    final isLong = p.direction == 'Long';
    final pnlColor = p.unrealizedPnl >= 0 ? const Color(0xFFEF5350) : const Color(0xFF26A69A);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF23293A)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: isLong ? const Color(0xFFD32F2F) : const Color(0xFF00897B),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(isLong ? '多' : '空', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${p.symbol}  ${p.volume}手', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                Text(
                  '均价 ${p.avgPrice.toStringAsFixed(1)} | 现价 ${p.lastPrice.toStringAsFixed(1)}',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF8C96AD)),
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
    final isBuy = o.side == 'Buy';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(6),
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
                Text('${o.symbol}  ${o.volume}手 @ ${o.price.toStringAsFixed(1)}', style: const TextStyle(fontSize: 12)),
                Text('${o.source} · ${o.message}', style: const TextStyle(fontSize: 10, color: Color(0xFF8C96AD))),
              ],
            ),
          ),
          if (o.status == 'Working')
            TextButton(
              onPressed: () => _ctrl.cancelOrder(o.id),
              child: const Text('撤单', style: TextStyle(fontSize: 11)),
            )
          else
            Text(o.status, style: const TextStyle(fontSize: 11, color: Colors.white54)),
        ],
      ),
    );
  }

  void _showUpdateDialog() {
    final urlCtrl = TextEditingController(text: AppUpdater.defaultCheckUrl);
    final tokCtrl = TextEditingController();
    String status = '当前版本：v${AppUpdater.currentVersion} (build ${AppUpdater.currentBuild})';
    UpdateInfo? found;
    double? progress;
    bool busy = false;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF131722),
          title: const Text('应用自动更新', style: TextStyle(fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(status, style: const TextStyle(fontSize: 12, color: Color(0xFFFFCA28))),
              const SizedBox(height: 10),
              TextField(
                controller: urlCtrl,
                style: const TextStyle(fontSize: 11),
                decoration: const InputDecoration(
                  labelText: '更新源 (GitHub Release 或 version.json)',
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
                  labelText: '可选 Token (私有仓库时填写)',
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
              if (progress != null) ...[
                const SizedBox(height: 10),
                LinearProgressIndicator(value: progress),
                const SizedBox(height: 4),
                Text('下载中 ${(progress! * 100).toStringAsFixed(0)}%', style: const TextStyle(fontSize: 11)),
              ],
            ],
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
                          status = '正在检查最新版本...';
                        });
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
                          status = '正在下载安装包...';
                        });
                        try {
                          await AppUpdater.downloadAndInstall(
                            apkUrl: found!.apkUrl,
                            bearerToken: tokCtrl.text.trim(),
                            onProgress: (p) => setDlgState(() => progress = p),
                          );
                          setDlgState(() {
                            busy = false;
                            status = '已拉起安卓安装器';
                          });
                        } catch (e) {
                          setDlgState(() {
                            busy = false;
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

  void _showTqGatewayDialog() {
    final urlCtrl = TextEditingController(
      text: _ctrl.tqGatewayUrl ?? 'ws://192.168.1.100:8765',
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131722),
        title: const Text('连接天勤 (TqSdk) 模拟网关', style: TextStyle(fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '请先在电脑或服务器运行 tq_gateway/server.py（在本地 .env 配置你的天勤账号密码），然后在下方填写网关地址：',
              style: TextStyle(fontSize: 12, color: Color(0xFF8C96AD)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlCtrl,
              decoration: const InputDecoration(
                labelText: 'WebSocket 地址',
                hintText: 'ws://192.168.x.x:8765',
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
        actions: [
          if (_ctrl.isTqConnected)
            TextButton(
              onPressed: () {
                _ctrl.disconnectTqGateway();
                Navigator.of(ctx).pop();
              },
              child: const Text('断开并切回本地模拟', style: TextStyle(color: Color(0xFFEF5350))),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () {
              final url = urlCtrl.text.trim();
              if (url.isNotEmpty) {
                _ctrl.connectTqGateway(url);
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('连接'),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, Color valueColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF8C96AD))),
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
