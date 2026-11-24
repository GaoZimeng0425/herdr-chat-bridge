# architecture-debt — 全仓架构审核结果（2026-11-24）

> 来源：2026-11-24 对 `HerdrBridgeKit/`（SPM 服务端/契约/客户端三 target）、`mac/`（菜单栏 app）、
> `android/`（Compose）、`ios/`（SwiftUI）的代码审核。本目录是**后续改造的依据**，不是决策记录：
> 每条发现对应 `issues/` 一票，票内带证据与验收标准。所有票当前 `Status: needs-triage`——
> 按 AGENTS.md 主流程，动工前先用 `/grill-with-docs` 拷问、必要时 `/to-tickets` 打磨，再逐票 `/implement`。

## 一句话

分层意图是清楚的（`bridge.proto` 单一契约源 → 服务端 `AgentSource`/`ChatSource` seam → mac 内嵌服务端 +
Android/iOS 三端壳），大部分"怪"处都有注释说明是刻意取舍；但存在 **4 处结构性耦合、
3 处一致性/维护债务、3 处已知但需要认账的妥协**。优先做 01+02：把协议类型挡在 gRPC service 边界外。

## 审核覆盖

| 端 | 生产源码量级 | 重点审核文件 |
|---|---|---|
| 服务端 kit | ~5.1k 行生成码 + ~4k 行手写 | `Package.swift`、`bridge.proto`、`BridgeServer.swift`、`AgentSource/ChatSource.swift`、`HcAgentSource/HcChatSource.swift`、`HcClient/HcConnection.swift`、`PendingApprovals.swift`、`HookEndpoint.swift` |
| Swift 共享客户端 | ~1.6k | `BridgeClientService.swift`、`ChatStore.swift`、`ProtoMapping.swift`、`Models.swift` |
| mac 壳 | ~0.7k | `BridgeRuntime.swift`、`MenuView.swift` |
| Android | ~3k | `GrpcBridgeClient.kt`、`OneShotBridge.kt`、`ChatStore.kt`、`AppViewModel.kt`、widget 三件 |
| iOS | ~1.2k | `AppModel.swift`、`ChatScreen.swift`、配对 sheet |

## 审核结论

### P1 — 结构性耦合

**1. protobuf 类型直接当领域模型，seam 只是"传输形状的 seam"**
`AgentSource.subscribe()` 返回 `CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind>`
（`AgentSource.swift:38-55`，签名在 `:46`），`ChatSource.open/history` 直接收发 `Bridge_V1_*`
（`ChatSource.swift:8-30`），`PendingApprovals.Entry.prompt` 直接是 `Bridge_V1_ChatPrompt`
（`PendingApprovals.swift:67`）。服务端 service、内存假源、真源、客户端映射、三端 UI 全绑在 wire type 上。
AGENTS.md 不得不规定"改协议 = 三端同 commit"——这不是纪律好，是耦合的代价。
→ 票 01。

**2. 数据源层泄漏 gRPC 错误码**
`HcChatSource.history()` 直接抛 `RPCError(code: .invalidArgument)`（`:65`）与
`RPCError(code: .failedPrecondition)`（`:76`），`PendingApprovals.answer()` 抛 `.aborted` / `.invalidArgument`
（`:203-206`），`ChatSource` 协议注释也直接写 FAILED_PRECONDITION（`:16-17`）。数据源无法脱离 gRPC 复用
（CLI dump、纯逻辑测试、未来本地 UI 都要拖着 GRPCCore）。
→ 票 02（依赖 01）。

**3. 同一"连接恢复契约"两端分叉，行为不一致**
同一个 GOAWAY 僵尸流问题：Swift 用租约（`BridgeClientService.swift:36-46` watch/chat 45s +
`FirstEventGate`；`watchOnce` `:192-236`、`openAttempt` `:287-329`），Android 用 channel
`ConnectivityState` 状态机（`GrpcBridgeClient.kt:236-275`）。后果用户可见：Swift 每 45s 幂等重发快照，
`more` 翻页被重置（代码注释 `:41-42` 自认代价）；Android 不动 Open 流。根因在服务端
`BridgeServer.swift:143-145` graceful shutdown 不杀在流。恢复语义既不在协议里也不在共享层，
无法统一验证，任一端改了另一端不会跟着变。
→ 票 03（需先拍板统一语义）。

**4. 配对格式三份实现，靠 golden 串手工同步**
`HerdrBridgeKit/PairPayload.swift`（编码侧）与 `HerdrChatClient/PairPayload.swift`（解码侧）各一份，
后者注释直言"两份实现……是包的既有分层"（`:4-5`）；Android 第三份 `android/net/PairPayload.kt`。
一个一次性 QR JSON 格式被 SPM 的"客户端 target 不链服务端 target"逼成三份，三端测试各持一份 golden 字面量。
→ 票 04（快速赢，独立）。

### P2 — 一致性 / 维护成本

**5. 客户端状态归约双实现手工镜像**
`HerdrChatClient/ChatStore.swift:30-31` 明写"Android ChatStore 的 Swift 镜像，语义逐一对应"，
`ConnIndicator.swift:9` 同样标注镜像；`ProtoMapping.swift` / `ProtoMapping.kt` 也各一份。
协议事件语义一变要手工改两处，只能靠注释和测试纪律兜底——这是镜像式跨平台里最容易漂移的地方。
→ 票 05（依赖 01、03）。

**6. Android widget 是第二套网络栈 + 第二份状态源**
`OneShotBridge.fetchAgents()` 自建 channel 只取 Watch 首事件（`OneShotBridge.kt:17-39`），与
`GrpcBridgeClient` 不共享连接；也没配 keepalive / 32MiB 收向上限（对比 `GrpcBridgeClient.kt:83-89`），
大快照场景行为与主客户端不一致。状态落 DataStore（`WidgetStore.kt`）与 app 内存 `ChatStore` 并存，
`parseTarget`/`authMetadata` 各写一份。
→ 票 06（依赖 01/05 的映射收敛）。

**7. 契约能力不对称：iOS 没接 CommandsService**
`bridge.proto:70-76` 定义了 `CommandsService.List`，服务端已实现（`CommandsService.swift`），
Android 已消费（`GrpcBridgeClient.kt:173-183`），但 Swift 客户端 `BridgeClientService` 没有 `listCommands`
——iOS 无法用命令面板。`.scratch/command-palette/spec.md:49` 已记 iOS 跟进欠账。
→ 票 07（独立）。

### P3 — 已知取舍，但需要认账

**8. `BridgeRuntime` 上帝对象 + 手工生命周期**
`start()` 串起 hc / approvals / agents / chat / server / hookEndpoint 6+ 组件、3 个 drop 闭包、
versionBox（`BridgeRuntime.swift:55-147`）；`teardown()` 手工逆序拆（`:158-169`）。任何新增组件都要改这里，
中途失败靠 catch 里 teardown 回滚。`VersionBox`（`:263-283`）、
`RecoveryFlag`（`BridgeClientService.swift:427-439`）、`FirstEventGate`（`:443-490`）三个
`@unchecked Sendable` 锁盒子，都是为绕"同步回调 ↔ actor 状态"边界而生。
→ 票 08。

**9. 底层组件改进程全局状态**
`HcConnection.ignoreSigpipe()` 在实例 `launch()` 里设 `signal(SIGPIPE, SIG_IGN)`
（`HcConnection.swift:70,87`），影响宿主全部代码——注释承认"宿主若依赖 SIGPIPE 默认行为需自知"。
`LogSink` 单例固定写 `~/Library/Logs/herdr-chat-bridge.log`（`BridgeRuntime.swift:287-317`）。
→ 票 09。

**10. `BridgeServer.stop()` 不等收尾 + 生成码入库**
`stop()` 只 `beginGracefulShutdown()`，不等 serveTask，残留流靠进程退出回收（`BridgeServer.swift:143-145`）；
同进程反复启停靠 `start()` 里 5 次重试兜 EADDRINUSE（`:84-128`）。服务器生命周期不完整。
生成的 `bridge.pb.swift` + `bridge.grpc.swift` 共 ~5100 行入库属维护负担（见 Further Notes，暂不单独立票）。

## 决策清单 / 改造原则

1. **先 01+02**：把 proto 类型挡在 gRPC service 边界外，再抽领域错误。这两条能同时缓解 04/05/06 的漂移面，
   且不碰三端 UI。
2. **解耦不等于重写**：保留现有 `AgentSource`/`ChatSource` 协议形状与服务层契约测试，只在边界加纯领域类型
   与转换层；`InMemory*` 假源同步改，避免测试只验证假源。
3. **恢复语义先拍板再改两端**：03 是决策票不是实现票——没定"是否允许 45s 重取快照"之前不要动客户端。
4. **小步独立项并行**：04（配对共享）、07（iOS 命令面板）与主线无硬依赖，可先做。
5. 所有票遵守 AGENTS.md：代码实施在 worktree 分支隔离；改 UI 遵循 DESIGN.md；协议改动三端同 commit。

## 工单

| 票 | 内容 | 依赖 | 优先级 |
|---|---|---|---|
| 01-domain-model-boundary | 纯领域类型 + gRPC service 边界映射（解 proto 耦合） | 无 | P1 |
| 02-domain-errors | 领域错误枚举 + service 层单点映射 gRPC 状态码 | 01 | P1 |
| 03-recovery-contract-alignment | 拍板统一两端恢复语义（租约 vs 连接状态机）并落 spec | 无 | P1（决策） |
| 04-pair-payload-shared | 配对格式单一共享源，消三份实现 + golden 手工同步 | 无 | P1（快速赢） |
| 05-client-store-unify | Swift/Kotlin 状态归约与映射的漂移收敛 | 01, 03 | P2 |
| 06-widget-network-convergence | widget 短连接/状态源与主客户端收敛 | 01, 05 | P2 |
| 07-ios-commands-parity | iOS 客户端暴露 `listCommands` + 面板能力对账 | 无 | P2 |
| 08-composition-root | `BridgeRuntime` 组合根与同步边界盒子收编 | 无 | P3 |
| 09-process-side-effects | SIGPIPE 全局副作用 + `stop()` 生命周期收尾 | 无 | P3 |

推荐执行序：04、07（独立快速）→ 01 → 02 → 03（决策）→ 05 → 06 → 08、09（按收益排）。

## Further Notes

- P3-10 的生成码入库：AGENTS.md 硬规则要求 `gen-proto.sh` 重生成并提交，三端直接吃生成码、
  不引入 protoc 构建期依赖；当前选择利大于弊，若改需同时改三端构建链，暂不立票。
- `InMemoryAgentSource` / `InMemoryChatSource` 各自复制了一份 broadcast/subscriber/snapshot 逻辑，
  契约测试主要验证假源行为；01 改造时须把测试重心移向真源（live 测试 + 契约测试双轨），
  否则解耦后仍留"两套实现"的同类问题。
- 本次审核未覆盖 UI 像素级走查（DESIGN.md 合规性由既有 `/code-review` 两轴负责），
  也未做性能剖析；仅静态架构 review。
