# 02: Zcode 读路径——快照、状态派生与 schema 嗅探守卫

**What to build:** 手机端会话列表里出现 ZCode 会话，与 Claude 会话同屏混排（同一套 Inbox/Spaces/Index 三视图），带来源（source=zcode）数据；点开任意 ZCode 会话看到完整历史快照。列表只显示活会话（presence 存在或 7 天内更新过），状态分组 working/blocked/done/idle 的派生规则与 Claude 侧同一套。若 ZCode 库结构不认识（升级变了样），禁用 ZCode 来源并明确通知，Claude 侧不受任何影响（US 1/2/8/9/12）。

实现要点（spec + spike 事实）：

- `~/.zcode/cli/db/db.sqlite` **只读**打开（WAL 并发读安全），session / message / part 三级表；本票只做全量快照，`sequence` 列留给 03 做增量。
- 状态派生（spec 拍板）：presence 有活进程 + 近期消息活动 = working；permission 待确认 = blocked；presence 退场 = done/idle 按 last_outcome。派生逻辑纯函数，单测直接钉。
- Spaces 分组按会话 cwd（session 的 workspacePath）。会话 id 形如 `sess_<uuid>`。
- fixture 坑（spike 实测）：`message.data` 里的模型字段是 **`providerID`/`modelID`（大写 ID）**，与协议侧 `providerId`/`modelId` 不同形，fixture 用真实形状+虚构内容（照 transcript fixtures 先例）。
- 嗅探守卫（US12 首 installment）：schema 版本/表结构不认识 → 禁用 ZcodeAgentSource/ZcodeChatSource + 通知；照 AgentSource/ChatSource 既有抽象挂第二组实现（HcAgentSource/HcChatSource 的对侧）。

**Blocked by:** swift-grpc-bridge 05（mac app 收编；外部流程闸——proto 的 source 枚举与 source 抽象其实已随迁移 01–03 落地，等 05 是「新架构成为部署现实」的拍板）

**Status:** ready-for-agent

- [ ] 假 SQLite fixture 库（真实 schema 采样、虚构内容）驱动：agents.list 混排出 zcode 会话、chat.open 出完整快照、状态派生纯函数全绿（swiftc harness 惯例）
- [ ] 列表过滤正确：无 presence 且 7 天外更新的会话不出现；Spaces 按 cwd 分组正确
- [ ] 嗅探守卫：构造「未来 schema」fixture → 源禁用 + 通知可见，Claude 源行为零变化
- [ ] 真库冒烟：对 3.4GB 真库只读快照成功且 Desktop 在跑时无扰动（WAL）；本机 spike 遗留测试会话（/tmp/zcode-spike workspace）可作冒烟对象
