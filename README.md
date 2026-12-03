# QuantMobile Trader（Rust + Flutter 模拟期货/网格交易手机客户端）

从零构建的合规开源架构示例：底层使用 **Rust** 编写模拟行情、撮合引擎与网格策略核心（通过 C-ABI FFI 暴露给 Flutter），移动端使用 **Flutter** 实现类无限易风格的快捷下单与网格监控界面。

## 目录结构

```text
quant_mobile_trader/
├── rust_core/                # Rust 核心引擎（行情模拟、撮合、持仓风控、网格策略、FFI）
│   ├── Cargo.toml
│   └── src/
│       ├── models.rs         # 合约、五档行情、K线、委托、持仓、账户、网格数据结构
│       ├── market_sim.rs     # 模拟期货行情与五档盘口/K线生成器（rb2605/ag2606/au2606/IF2606）
│       ├── grid.rs           # 网格策略引擎（等差/等比、做多/做空/中性、止盈止损）
│       ├── engine.rs         # 模拟盘撮合与持仓/保证金/反手/全平逻辑
│       ├── ffi.rs            # C-ABI JSON FFI 接口
│       └── lib.rs            # 导出与单元测试
└── flutter_app/              # Flutter 移动端客户端
    ├── pubspec.yaml
    └── lib/
        ├── main.dart
        ├── models/trading_models.dart
        ├── services/trading_bridge.dart  # 自动加载 Rust FFI，未编译时自动降级为纯 Dart 模拟
        ├── screens/trading_home_screen.dart
        └── widgets/
            ├── kline_chart.dart          # 自绘 K 线图 + 网格线实时叠加显示
            ├── orderbook_panel.dart      # 五档盘口（点击价格自动填入限价框）
            ├── quick_order_panel.dart    # 快捷四键下单（买多/卖空/平多/平空/对手价/排队价/全平）
            └── grid_strategy_panel.dart  # 网格创建与运行状态监控
```

## 本地运行步骤（macOS）

### 1. 安装 Rust 与 Flutter（如本机尚未安装）

```bash
# 安装 Rust
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
source "$HOME/.cargo/env"

# 安装 Flutter（以 Homebrew 为例）
brew install --cask flutter
```

### 2. 运行 Rust 单元测试并编译动态库

```bash
cd rust_core
cargo test
cargo build --release
```

编译产物位于 `rust_core/target/release/libquant_core.dylib`（macOS）。
- 若要在 **Android** 运行：使用 `cargo-ndk` 编译 `aarch64-linux-android` 并将 `libquant_core.so` 放到 `flutter_app/android/app/src/main/jniLibs/arm64-v8a/`。
- 若要在 **iOS** 运行：编译 `aarch64-apple-ios` 静态库 `libquant_core.a` 并在 Xcode 中链接。

### 3. 初始化 Flutter 平台目录并启动

```bash
cd flutter_app
flutter create . --platforms=ios,android,macos
flutter pub get
flutter run
```

> 说明：`trading_bridge.dart` 会优先加载 `libquant_core`（顶部状态栏显示 `Rust FFI`）；如果尚未把动态库放入对应平台目录，会自动无缝回退到内置的 `Dart 模拟` 引擎，方便直接预览 UI 和交互。

## 后续接入实盘（合规路线）

1. 将 `rust_core/src/market_sim.rs` 与 `engine.rs` 抽象为 `BrokerGateway` trait。
2. 接入期货公司官方 **CTP** 或 **OpenCTP / SimNow** 模拟盘接口。
3. 将 `GridStrategy` 策略执行迁至 Rust 服务端常驻进程（通过 WebSocket/gRPC 与 Flutter 手机端同步），避免手机锁屏或断网导致网格漏单。
