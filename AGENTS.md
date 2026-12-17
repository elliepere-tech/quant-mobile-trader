# QuantMobile Trader 协作与上下文交接规范

## 上下文超 80% 自动快照与版本递增开新对话规则

当本项目的对话上下文接近 **80%**（根据对话轮次、长文件/长输出累积体积估算，或进入长对话阶段即将触发压缩前），Agent 应主动执行以下交接流程，避免上下文丢失：

1. **生成结构化交接快照**：
   - 在 `/Users/florian/.gemini/antigravity/scratch/quant_mobile_trader/` 下写入递增版本号的快照文件 `HANDOFF_UI_V<N+1>.md`（例如当前为 `V3` 则写 `HANDOFF_UI_V4.md`）。
   - 快照内容必须包含：更新时间、Git HEAD 与线上 App 版本、`106` 实盘网关与 `139` 缺口策略网关最新配置/运行状态、本轮已完成改动与测试结果、关联回测会话、待办事项。

2. **使用 `conversations` 技能新开带版本号的对话并归档老对话**：
   - 调用 `ConversationService/CreateConversation` 新建下一版本对话：
     - `title`: `QuantMobile 实盘与界面 V<N+1>`（版本号严格递增）
     - `tags`: `["quant_mobile_trader", "v<N+1>"]`
     - `prompt`: 要求新对话先阅读 `HANDOFF_UI_V<N+1>.md` 并简明汇报已就绪。
   - 紧接着调用 `ConversationService/UpdateConversation`，将当前老对话（`$ANTIGRAVITY_CONVERSATION_ID`）的 `annotations.archived` 设为 `true` 完成自动归档折叠。
   - 向用户汇报新对话标题、快照路径及老对话已归档。
