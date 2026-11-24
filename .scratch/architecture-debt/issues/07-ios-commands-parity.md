# 07: iOS 客户端 CommandsService 能力对账

**What to build:** 协议定义了 `CommandsService.List`，服务端与 Android 已实现，Swift 客户端没接。
spec 结论 P2-7。

- `BridgeClientService.swift` 增加 `listCommands(terminal:) async throws -> [CommandInfo]`
  （unary 15s deadline，与 Android `GrpcBridgeClient.kt:173-183` 同参）。
- iOS 侧至少做到"能拉到清单"；命令面板 UI 是否同步移植需拍板——
  `.scratch/command-palette/spec.md:49` 已记 iOS 跟进欠账，本票先消除**客户端能力**层面的不对称。
- 如决定 iOS 不做面板 UI，在 spec 里写明 `wontfix` 理由，避免下次审核重复发现。

**证据：** `bridge.proto:70-76` 定义、`CommandsService.swift` 实现、
`GrpcBridgeClient.kt:173` 消费、`BridgeClientService.swift` 无对应方法。

**验收标准：**
- [ ] Swift 客户端有 `listCommands`，有 loopback 契约测试（含 NOT_FOUND / 失败可重试）
- [ ] iOS app 编译通过（`xcodegen generate` 若动 project.yml）
- [ ] spec 明确记录 iOS 面板 UI 的 go / wontfix 决策

**Blocked by:** 无

**Status:** needs-triage（2026-11-24 搁置：用户「ios 可以先不做」）
