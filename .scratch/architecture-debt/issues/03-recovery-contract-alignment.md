# 03: 两端恢复语义拍板（决策票）

**What to build:** 先把"连接恢复契约"变成一条明确的、被两端共同遵守的规格，再谈实现。
这是**决策票**，不是实现票——没拍板前不要动客户端代码。spec 结论 P1-3。

当前分叉：
- Swift：`BridgeClientService.swift:36-46` 用 watch/chat 45s 租约 + `FirstEventGate`；
  `watchOnce`（`:192-236`）/`openAttempt`（`:287-329`）每轮重发；代价见 `:41-42`——
  Open 重取快照会重置用户正在翻的 `more` 历史页。
- Android：`GrpcBridgeClient.kt:236-275` 用 `ConnectivityState` 状态机，脱离 READY 重启 Watch；
  Open 流不主动重发（`:111-128`）。

需要回答的三个问题：
1. 僵尸流的根因是否应在服务端修（`BridgeServer.swift:143-145` graceful shutdown 不杀在流），
   让两端都去掉租约/状态机 workaround？
2. 若保留客户端 workaround：是否接受 Swift 每 45s 重取快照 + `more` 重置？
   是则 Android 是否也要对齐（行为一致），否则接受两端行为不同并写进协议文档？
3. 恢复触发的对外信号（`onReady` / `onNotice` / loading 态）是否统一语义？

**证据：** `BridgeClientService.swift:16-26` FACT-1/FACT-2 是 grpc-swift-2 库限制；
`GrpcBridgeClient.kt:256-261` 是 grpc-java GOAWAY 实测。两端面对同一问题给出不同用户可见行为。

**验收标准：**
- [ ] 产出决策文档 `.scratch/architecture-debt/recovery-contract.md`，含三问的结论与理由
- [ ] 用户拍板（三问任一选择），文档顶部记 `拍板：YYYY-MM-DD 用户xxx`
- [ ] 据决策拆出实现票（若需要）：服务端修流终止 / 两端对齐租约 / 明确记录分叉为既定行为

**Blocked by:** 无

**Status:** needs-triage
