# 01: 领域模型与 proto 解耦（gRPC service 边界映射）

**What to build:** 让 protobuf 类型只出现在 gRPC service 边界，source 层与假源改说领域语言。
spec 结论 P1-1（`.scratch/architecture-debt/spec.md`）。

- 新增一个**无依赖**的纯领域 target（如 `HerdrBridgeDomain`），定义 `Agent`、`ChatMessage`、`Part`、
  `Prompt`、`AgentView`、`ChatSnapshot` 等领域类型；`HerdrBridgeKit` 与 `HerdrChatClient` 都依赖它，
  都不再把 `HerdrBridgeKitProto` 的类型透传到自己的公开 API。
- `AgentSource` / `ChatSource` 协议签名改为领域类型（`AgentSource.swift:38-55`、`ChatSource.swift:8-30`）；
  `PendingApprovals.Entry.prompt` 也改领域 `Prompt`（`PendingApprovals.swift:67`）。
- `ChatService` / `AgentsService` / `CommandsService` 在 service 边界做领域→proto 与 proto→领域转换，
  gRPC 契约与状态码保持不变（**不改 proto**，避免触发三端同 commit）。
- `InMemoryAgentSource` / `InMemoryChatSource` 同步改造；把测试重心移向真源（live + loopback 双轨），
  不要只验证假源。

**证据：** `AgentSource.swift:46`、`ChatSource.swift:13-30`、`PendingApprovals.swift:67`；
生成码 `bridge.pb.swift` + `bridge.grpc.swift` ~5100 行已入库，任何协议变更都经它扩散到全仓。

**验收标准：**
- [ ] `swift build` / `swift test`（`HerdrBridgeKit/`）全绿，存量 loopback 契约测试不改语义
- [ ] 有一条边界测试断言 source 层源码不 import `HerdrBridgeKitProto`（可用 ast-grep 规则扫描）
- [ ] 新增领域类型单测 + 双向映射往返测试（每条 oneof kind 至少一例）
- [ ] `InMemory*` 假源与真源在同一组测试向量下产出一致事件序列

**Blocked by:** 无

**Status:** needs-triage
