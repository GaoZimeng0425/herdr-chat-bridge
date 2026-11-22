# 05: thinking 折叠卡——两源思考流消费 + 块间距统一

**What to build:** thinking（Claude）/ reasoning（ZCode）当前两源都在归一化层主动跳过
（历史拍板，本票作废）。数据实锤（2026-11-22 本会话 DB）：ZCode reasoning part 142 条
（`{type:"reasoning", text}` + part 行自带 time_created/time_updated）、Claude jsonl
assistant 行 thinking block。学 ZCode Desktop 折叠卡（benchmark-zcode.md Markdown 节
reasoning 条：收起态=「思考中/已思考 Ns」+最后一行非空文本滚摘要，展开纯文本 pre-wrap
限高内滚——不走 Markdown 防长思考重解析卡顿，:463-474）。

1. **proto**（三端同 commit，additive）：ChatPart oneof 加 `reasoning { string text;
   optional int64 duration_ms; }`。duration ZCode 可算（part time 差）、Claude 无
   （不填）——「已思考 Ns」两源精度差，沿用组头双态先例。
2. **产出**：`Normalize.swift`（Claude）assistant 行 thinking block → `.reasoning`
   （现跳过点）；`ZcodeView.swift` reasoning part → `.reasoning(text, duration=
   time_updated-time_created)`。**注意：两个文件是并行 zcode 会话的敏感领地，
   开工前 `git log -- <file>` 对时，若 zcode 会话仍在推这些文件先等/协调。**
3. **Android UI**：Part 加 Thinking 类型（text/durationMs）；displayBlocks 把连续
   reasoning 合成独立 ThinkingBlock（不进工具簇、不打断文本段聚合？——打断：thinking
   与正文是不同消息级单元，照 text 段一样独立成块）；折叠卡=收起「已思考 Ns」
   （无 duration 显示「已思考」）+末行非空摘要单行省略，点开限高（~200dp）内滚
   纯文本（C.T3 弱化色）；working 中最新 thinking 卡显示「思考中…」（不加动画，
   交互纪律）。
4. **块间距统一（并进本票，同碰 ChatScreen 列表层）**：现状相邻块净距 0/6/12/18/24dp
   五档 + User↔AI 不对称（User→AI 0dp、AI→User 18dp）。收编为**列表层统一块间净距
   ~10dp**（数值实施时可 ±2dp 微调，定了进 DESIGN.md spacing token）：各块组件外距
   重算（AiRich bottom 18dp、ToolCluster 6dp、UserBubble 0 等全部改为统一半距方案），
   保证任意相邻组合净距一致。

**Blocked by:** 无（实施前查 zcode 并行会话状态——ZcodeView/Normalize 领地）

**Status:** done（2026-11-22，merge 含 d262048；两轴评审返修后过——05+06 一个实施单元、proto 生成码同 commit。真机眼验：思考卡三态/点开保持/MCP 签/块间距均匀，装机后看）

- [ ] 两源会话各见 thinking 折叠卡：收起=「已思考 Ns」+末行摘要；点开限高内滚纯文本
- [ ] ZCode 卡显示时长、Claude 卡无时长省略 Ns（两源精度差不加机制）
- [ ] working 中最新 thinking 显示「思考中…」，完成边沿收口
- [ ] 任意相邻块组合（User/AI/簇/thinking 卡两两）净距一致（Roborazzi 基线更新，DESIGN.md spacing token 同 commit）
- [ ] proto 改动三端同 commit（proto+两源 Swift+Android 生成码）；两源归一化测试各加 reasoning 用例
