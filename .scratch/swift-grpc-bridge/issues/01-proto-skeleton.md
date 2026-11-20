# 01: 契约与骨架——proto v1 + HerdrBridgeKit 服务端可跑

**What to build:** 定义 `herdr.chat.v1` 全量 proto 契约（对齐现有 WS v1.1 语义：ChatService 的 Open=server-streaming 首条快照、History、Send、Interrupt、AnswerPrompt、ReadScreen 占位；AgentsService 的 Watch=server-streaming 首条全量、Label；Agent/ChatMessage/Part 字段含 pinned/space/helpers/seen/index），建 HerdrBridgeKit Swift 包骨架，GRPCServer（plaintext h2c + keepalive 服务端参数）挂**内存假数据**源跑起来。Watch/Open 两流的「首条=快照」契约由进程内 loopback 集成测试钉住——这是整个迁移的最高测试 seam，先立起来。

**Blocked by:** 无（可立即开工）

**Status:** done

- [x] proto 一份，Swift codegen 跑通（依赖组合 grpc-swift-2≥2.4 + nio-transport≥2.13 + protobuf≥2.5，平台 macOS 15+；细节见 spec Further Notes 与记忆 grpc-swift-toolchain）
- [x] Android/iOS 侧的生成命令记录在案（本票只验 Swift 端，命令留档即可）
- [x] GRPCServer 起随机端口，内存假 agent/假消息源可被 loopback 客户端调用
- [x] loopback 测试：Watch 首条=全量 agents、Open 首条=快照+后续增量事件（append/update/reset 的 oneof 形状）
- [x] ReadScreen 回 UNIMPLEMENTED 状态码
- [x] 会话切换（reset）事件在 Open 流上有契约测试

## Comments

- 2026-11-20 完成。交付物：`HerdrBridgeKit/`（Package + proto + 生成代码 + 内存假源 + BridgeServer + loopback 契约测试 8/8 绿，`swift test` 复现）。
- proto 命名坑：SwiftProtobuf 会把 `has_xxx` 字段改名成 `hasXxx_p`（避开 has 前缀冲突），故字段定名 `more` / `with_transcript`（三端都干净：Swift `more`/`withTranscript`，Kotlin 同名驼峰）。
- 踩坑记录（02+ 票直接受益）：① 客户端取消流式 RPC 后，服务端 handler 若悬在 `for await`（AsyncStream 不响应任务取消）会永久泄漏、连接不关、`serve()` 不返回——解法是 `CancellableEventStream`（onCancel 里 `finish()`，for-await 自然退出并触发退订清理）；② `BridgeServer.stop()` 不等 `serveTask.value`（连接上有残留 handler 时死等会挂死 teardown），只 `beginGracefulShutdown()`。
- 版本回传（WS auth.ok 的 bridgeVersion/hcVersion）未进 proto：Android 端只解析不使用；02 票的鉴权拦截器用 response metadata 补即可，避免为此发明 RPC。
- 错误映射方向已定：no_such_terminal → NOT_FOUND（服务层 `mapError`），ReadScreen → UNIMPLEMENTED；02/04 票补全其余码。
- 2026-11-20 两轴 code-review（Standards/Spec 并行 sub-agent，均亲跑 swift test）：Standards pass-with-findings——4 条 P3 判断题，转给 02 票定型时处理（「未知终端」跨 seam 统一为 throws 版 `noSuchTerminal`；`terminal: String` 裸传是否包类型）。Spec pass-with-findings 的 4 条已当场折入：
  - **v1.2 spaces 折进 proto**（并行会话给 WS 加了 spaces 帧，proto 不能停在 v1.1）：`AgentSnapshot.spaces`（含无 agent 空间）+ hc 快照重建时源侧广播 snapshot 事件（Watch 流整表刷新），契约测试钉住；无独立 spaces.list RPC——Watch 首推+重推已覆盖。
  - **Source 枚举**（spec 后补的 ZCode 铺路条目）：`Agent.source` / `ChatMessage.source`（UNSPECIFIED/CLAUDE_CODE/ZCODE，首期只实现 claude_code）。
  - **reset 后快照语义钉死**：按各订阅的 OpenRequest.limit 同参截断 + more 同语义（/resume 长会话不全量首推），假源按订阅记 limit 实现并入测试。
  - **prompt 事件补契约测试**（假源加 prompt 驱动口；04 票改形状会红）。
- 最终 `swift test` 10/10 绿（0.02s）。注意：本票工作树曾与并行会话的 v1.2 提交交错（HerdrBridgeKit 骨架被混进 1d69429），后续票开工前先 `git log -- HerdrBridgeKit` 对时。
