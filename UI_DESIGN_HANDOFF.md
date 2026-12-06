# QuantMobile 程序界面与功能设计交接文档

## 1. 当前版本与代码目录
- **工程根目录**：`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader`
- **Flutter 客户端源码**：`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/flutter_app/lib`
  - 主界面与更新弹窗：`screens/trading_home_screen.dart`
  - 下单面板：`widgets/quick_order_panel.dart`
  - 五档盘口：`widgets/orderbook_panel.dart`
  - K 线图：`widgets/kline_chart.dart`
  - 策略列表与参数编辑器：`widgets/grid_strategy_panel.dart`
  - 主题模型：`models/app_theme.dart`
  - 交易控制器与热更新：`services/trading_bridge.dart`
  - 应用内更新器：`services/app_updater.dart`
- **本地网页预览**：`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/preview_web/index.html`
- **局域网秒更服务**（已启动在 port `8790`）：`http://10.0.0.40:8790/release/version.json`（当前 APK：`v0.2.18` Build 20）

## 2. 已完成的界面与交互功能
1. **三色背景切换（下单页单按钮循环）**：
   - 在「行情下单」Tab K 线图下方提供 1 个按钮循环切换：**午夜灰 / 纯黑 / 白色**（持久化至 `app_theme.json`），全套 3 个 Tab 卡片与文字对比度均已适配。
2. **按钮与标题单行自适应**：
   - 修复了窄屏按钮折行（「对手价 / 排队价 / 限价」、下单四键、`当前合约一键全平`、方向切换、`±1/±10` 热调）；
   - 行情标题简化为 `棕榈油  p2705  8948.0  +0.71%`，策略标题简化为 `p2705 可用策略 (N)` 并配 `FittedBox` 单行防折行。
3. **策略页「⚡ 热更新策略」**：
   - 1 秒拉取 `/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/preview_web/release/strategies.json`（当前 `v2026.12.06.1`），保留运行状态与持仓，免重装 APK 更新策略参数。
4. **应用内 APK 更新修复**：
   - 增加 25 秒流超时、`barrierDismissible: false` 防误触关闭、`已下载 X.X / Y.Y MB` 实时进度条。
5. **品种与滑块**：
   - 已移除 `SHFE.rb2705`，保留 `DCE.p2705`、`DCE.y2705`、`SPC y2705&p2705`、`SHFE.ag2703`；
   - `planLots` 滑块上限已扩至 `200` 手（默认 `100` 手）。

## 3. 待在「程序界面设计」对话继续的事项
- **双账号切换查看（模拟盘 / 实盘）**：
  - 凭证配置文件：`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/tq_gateway/tq_config.txt`（已配置天勤账号 `TQ_USER` 跑模拟，以及广金实盘 `TQ_BROKER_ID / TQ_BROKER_ACCOUNT`）；
  - 后端网关（`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/tq_gateway/server.py`）：扩展支持在模拟账户（`sim` / `TqKq`）与实盘账户（`live` / `TqAccount`）之间安全切换，并将当前激活账户标识、资金（权益/可用/浮盈）、持仓和委托实时推送给 App；
  - 前端 UI（`trading_home_screen.dart`）：在顶部或账户汇总栏增加 **「模拟盘 / 实盘」一键切换查看控件**（模拟用蓝色标识、实盘用橙/红色醒目警示防误下单），切换后即时刷新对应账号的余额、持仓、委托与策略状态。
- **夜盘竞价（「开盘捡钱包」）独立界面/看板接入**：
  - 后端独立模块：`/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/tq_gateway/night_auction_strategy.py` + `auction_config.json`（及 `tq_gateway/night_auction.py`）；
  - 界面需支持：按品种每日设置买入/卖出偏离度（如 `-40` / `+20`）、步长、手数；展示昨收盘价、买/卖起始挂单价、成交汇总（买卖成交手数与均价），并与网格策略界面清晰隔离。
- **App 云端通道与实盘网关对接联动**：
  - 确保「交易上云」连接 `tq_gateway/server.py` 时，策略列表开关/热调参数/对账状态卡片与后端 `DynamicGridManager` 实时双向同步。
