# 02: 领域错误枚举 + service 层单点映射

**What to build:** 数据源不再抛 gRPC 类型；错误码映射集中在 service 边界，与 proto 头注释的
"WS v1.1 ack error code → gRPC 状态码全表"对齐。spec 结论 P1-2。

- 在领域 target（票 01）定义 `DomainError`：`noSuchTerminal(String)` / `notAnAgent(String)` /
  `cursorExpired` / `sessionNotOnDisk` / `hcUnavailable(method, underlying)`。
- `HcChatSource.history()`（`:65`、`:76`）、`HcChatSource.forwardToHc()`（`:109-119`）、
  `HcAgentSource.setLabel()`（`:112-128`）、`PendingApprovals.answer()`（`:199-212`）改抛领域错误。
- `ChatService.mapError()`（`:100-109`）、`AgentsService.label()`（`:43-56`）做唯一映射点：
  `noSuchTerminal→NOT_FOUND`、`notAnAgent/cursorExpired→FAILED_PRECONDITION`、
  `sessionNotOnDisk→INVALID_ARGUMENT`、`hcUnavailable→UNAVAILABLE`、
  `promptResolved→ABORTED`。错误 message 前缀（如 `no_such_terminal:`、`cursor_expired:`）保持不变，
  客户端 `isPromptResolved` 等判定不受影响。

**证据：** `ChatSource.swift:16-17` 文档直接写 FAILED_PRECONDITION；数据源当前依赖 `GRPCCore`。

**验收标准：**
- [ ] source 层不再 import `GRPCCore`（除协议本身声明的 Sendable 需求外）
- [ ] 错误码映射表有穷举测试：8 档错误码 × message 前缀断言
- [ ] 既有客户端错误态测试（ABORTED 撤卡、cursor_expired 重开）全绿无回归
- [ ] `swift test` 全绿

**Blocked by:** 01

**Status:** needs-triage
