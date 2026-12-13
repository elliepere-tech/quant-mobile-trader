# QuantMobile 结构化快照（程序界面设计 v2 交接）

生成时间：2026-12-13 00:45 (Asia/Shanghai)

## 1. 当前系统版本与线上状态
- **App 最新版本**：`v0.2.52`（Build `54`），`origin/main` HEAD `71a2e8f`（[quant_mobile_trader](file:///Users/florian/.gemini/antigravity/scratch/quant_mobile_trader)）。
  - **111 云更新源**：`http://111.229.101.39/quant-mobile/release/version.json`（默认更新源，`build-apk.yml` 推送 `main` 自动编译并校验 SHA256）。
  - **局域网秒更源**：`http://10.0.0.54:8790/release/version.json`（本地 `preview_web` 8790 端口常驻）。
- **106 实盘网关（`106.15.124.217:8766`）**：`quant-mobile-gateway` `active`（广金实盘 `G广金期货 / 12001103`）。
  - 已上线 `state_rev` 单调版本 + 写操作同步 ACK + `onChangeEnd` 滑块松手提交。
  - 已上线委托按每日 `18:00` 结算切日过滤并倒序，不再混入日盘历史委托。
  - 已上线竞价纯实盘行情（禁用新浪兜底）+ 验单表点击「昨收🔒 / 昨夜收🔒」手工覆盖/恢复实盘收盘价 + 20:55~21:00 停止撤单后重置轮次（可改参重启重铺）。
  - 已挂载新版 Web 备份页至 `http://106.15.124.217:8766/?token=<TOKEN>`（与 App 零冲突同步）。
- **缺口策略（`palm_gap_trader` / `139.196.207.12`）**：`palm-gap-hub` `active`（`225778b`），`/wallet` 页面已同步更新为 `✓ y2701 + 昨收/8551 + 步X 档Y 手Z` 单行卡片 + 3 列竖向数字轮盘弹窗。

## 2. 已完成的界面与交互升级（至 v0.2.52）
- **行情下单**：实装 **「分栏下单（币安/OKX风格）」**（默认）与 **「原版DOM」** 顶部一键切换；分栏下单左侧固定 `开/平/自动`、`- 价格 +`、`1/2/5/10手`、精简小巧 `买入`/`卖出`、`平净仓`/`全撤`；右侧可上下滚动盘口 + 网格 `买(1)`/`卖(1)`/`买1 ×`/`卖1 ×` + **「居中」** 一键回现价（点价格只填左框不误发单）；底部 1 行持仓条。
- **竞价策略**：`启动/停止` 单行防换行；品种卡片改为 `✓ y2701 + 昨收/8551 + 步X 档Y 手Z`，点击弹出 3 列竖向数字滚轮（步长/档数/每档手数）。
- **持仓委托**：持仓表去掉「操作(反/平)」列并加宽合约列，完整展示 `p2705` 等合约代码。
- **顶部导航栏**：Web 与 Flutter AppBar 均已防换行自适应。

## 3. 近 547 交易日网格参数回测结论（`KQ.m@DCE.y` & `KQ.m@DCE.p`）
- **豆油主连（`KQ.m@DCE.y`，547天振幅 `7414~9286`）**：
  - 做多最优：`plan=50~80手`（覆盖 `550~880` 点）、`step=8点`、`tp=20点`（最大实占 `37手`，已平 `77,025`，`395` 轮）。
  - 做空最优：`plan=30~50手`（覆盖 `500~830` 点）、`step=12点`、`tp=26点`（最大实占 `18手`，净赚 `36,985`，`ret/dd=1.22`）。
- **棕榈油主连（`KQ.m@DCE.p`，547天振幅 `7720~10518`）**：
  - 做多最优：`plan=40~60手`（覆盖 `550~830` 点）、`step=10点`、`tp=22点`（最大实占 `16手`，已平 `109,865`，`ret/dd=0.53`，`511` 轮）。
  - 做空警示：强势趋势下纯逆势做空网格最大回撤 `37.8万`、`ret/dd=0.03`，建议轻仓 `20~30手`、大步长 `12~16点`、并设置上限防飞。

## 4. 后续在「程序界面设计v2」继续的方向
- 基于以上回测与 `v0.2.52` 真机使用反馈，继续优化 App / Web 界面细节与策略参数调优。

## 5. 白银 `SHFE.ag2703` 底部震荡·脉冲双预设（已写入默认策略表，随时可跑）
- **模块命名约定**：App 内原「网格交易」模块后续统一称为 **「推送网格交易」**；**默认优先启动 `15手双向`（`STR_AG15_LONG` 15手 + `STR_AG15_SHORT` 15手 = 双向总上限 30手，上期所单边大边保证金按 15手计）**。
- **行情前提**：`ag2703` 现价约 `10,346`，近 20 日区间 `8,930~11,760`，`ATR15m ≈ 58.7`；`EMA5d` 仍在 `EMA25d` 下方 `-317bp`。为适应“**底部震荡、偶尔脉冲**”，两套预设开启 `trendOpenFilter=true`（**做多 `trendBandBps=400.0`** 允许当前 `-317bp` 底部震荡做多、仅在深跌破位时停开；**做空 `trendBandBps=100.0`** 严防暴涨逼空），并开启 **全天候开关（`keepActiveAfterClose: true`：`14:59` 仅撤单待机不停机，跨天夜盘 `21:01` 自动恢复）**，保留 `15m破位停开` + `RSI6超买/超卖防追` + **加强版流速躲避（`flowDodgeTicks=15, atrFlowMult=0.40`）** + `80bp` 开盘跳空冻结 20 分钟 + `3` 分钟尾盘禁开 + `600bp (6%)` 组合浮亏硬熔断。
- **方案 A：20手主力平衡版（`STR_AG_LONG` / `STR_AG_SHORT`）**
  - 500日回测：`+1,093,558 元`，最大回撤 `1,314,809 元`，年化 `21.30%`，Sharpe `0.70`，推荐单边备资约 `256.7 万`。
  - 参数：`planLots=20`, `gridStepPoints=10`, `stepBps=12.5`, `atrStepMult=0.55`（当前生效步长 ≈ `32 点`），对称档位 `sellGap=17 / buyGap=12`, `tpGapBps=22.0 / refillGapBps=15.0`, `atrTpMult=1.10 / atrRfMult=0.68`（当前基准止盈 `65 点` / 回补 `40 点`），`wideGearScale=3.0`, `rearrangeMaxOcc=0.20`, `recenterWithStep=true`。
- **方案 B：15手宽格低回撤版（`STR_AG15_LONG` / `STR_AG15_SHORT`）**
  - 500日回测：`+978,754 元`，最大回撤仅 `785,784 元`，年化 `27.88%`，Sharpe `0.77`，推荐单边备资约 `175.5 万`。
  - 参数：`planLots=15`, `gridStepPoints=12`, `stepBps=15.0`, `atrStepMult=0.65`（当前生效步长 ≈ `38 点`），对称档位 `sellGap=20 / buyGap=14`, `tpGapBps=26.0 / refillGapBps=18.0`, `atrTpMult=1.30 / atrRfMult=0.80`（当前基准止盈 `76 点` / 回补 `47 点`），其余动态调档（`3x`）与脉冲/熔断风控同方案 A。

## 6. 菜籽油 `CZCE.OI701` 宽格平衡·低回撤双预设（已写入默认策略表，待推入「策略区」）
- **「程序界面设计 v2」接入动作**：请将 `STR_OI_LONG` / `STR_OI_SHORT`（20手主力平衡版，优先）与 `STR_OI15_LONG` / `STR_OI15_SHORT`（15手低回撤版）同步展示并推送至「策略区」（「推送网格交易」模块），并在策略卡片设置项中支持 **`keepActiveAfterClose`（全天候收盘不停机：`true` 时 14:59 仅撤单待机、21:01/09:01 自动恢复运行）**；当前 `strategies.json` 与 `dynamic_grid.py` 中 4 条 `OI701` 预设已默认开启 `"keepActiveAfterClose": true`。
- **合约前提**：`CZCE.OI701`（`price_tick=1.0`, `volume_multiple=10.0`, 交易所手续费 `2.0 元/手`, 交易所保证金 `7%` / 实盘按 `10%` 估算；夜盘 `21:00-23:00`，每天约 `22.7` 根 15m K 线，5d/25d 双均线对应 `emaFast15m=115 / emaSlow15m=575`）。现价约 `9,778`，`ATR15m ≈ 23.9`，`EMA5d` 与 `EMA25d` 差 `-112.7bp`（处于 `±150bp` 震荡带宽内）。
- **核心风控规则**：`rearrangeMaxOcc=0.0`（仅空仓按步长退格重锚）、`portStopBps=0.0`（菜籽油具备显著区间均值回归特征，不设地板强平熔断）、`emaFast15m=115 / emaSlow15m=575 / trendBandBps=150.0 / trendOpenFilter=true`、`flowDodgeTicks=12 / atrFlowMult=0.40`（5s 校准 `0.1%` 脉冲阈值）、`gapFreezeBps=80.0 / gapFreezeMin=20`、`preCloseNoOpenMin=3`、`keepActiveAfterClose=true`。
- **方案 A：20手主力平衡版（`STR_OI_LONG` / `STR_OI_SHORT`）**
  - 500日比例复权回测：`+355,578 元`，最大回撤 `97,862 元`，年化 `57.3%`（10% 保证金）/ `72.1%`（7% 保证金），Sharpe `1.31`，Calmar `1.82`，推荐单边备资约 `31 万`；`2tick+2x` 压力测试仍达 `+267,660 元`（年化 `40.0%`）。
  - 参数：`planLots=20`, `gridStepPoints=16`, `stepBps=17.0`, `atrStepMult=0.65`（当前生效步长 `17 点`），对称档位 `sellGap=32 / buyGap=22`, `tpGapBps=34.0 / refillGapBps=23.0`, `atrTpMult=1.28 / atrRfMult=0.88`（当前基准止盈 `33 点` / 回补 `22 点`），`wideGearScale=3.0`。
- **方案 B：15手超宽低回撤版（`STR_OI15_LONG` / `STR_OI15_SHORT`）**
  - 500日比例复权回测：`+227,680 元`，最大回撤仅 `83,164 元`，年化 `47.0%`，Sharpe `1.09`，Calmar `1.37`，推荐单边备资约 `24.2 万`；`2tick+2x` 压测 `+243,874 元`（年化 `50.6%`），单合约 219 日与近 26 日 5s 均稳健正收益。
  - 参数：`planLots=15`, `gridStepPoints=20`, `stepBps=21.0`, `atrStepMult=0.80`（当前生效步长 `21 点`），对称档位 `sellGap=40 / buyGap=28`, `tpGapBps=42.0 / refillGapBps=29.0`, `atrTpMult=1.60 / atrRfMult=1.10`（当前基准止盈 `41 点` / 回补 `28 点`），其余风控同方案 A。
