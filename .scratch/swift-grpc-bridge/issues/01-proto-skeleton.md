# 01: 契约与骨架——proto v1 + HerdrBridgeKit 服务端可跑

**What to build:** 定义 `herdr.chat.v1` 全量 proto 契约（对齐现有 WS v1.1 语义：ChatService 的 Open=server-streaming 首条快照、History、Send、Interrupt、AnswerPrompt、ReadScreen 占位；AgentsService 的 Watch=server-streaming 首条全量、Label；Agent/ChatMessage/Part 字段含 pinned/space/helpers/seen/index），建 HerdrBridgeKit Swift 包骨架，GRPCServer（plaintext h2c + keepalive 服务端参数）挂**内存假数据**源跑起来。Watch/Open 两流的「首条=快照」契约由进程内 loopback 集成测试钉住——这是整个迁移的最高测试 seam，先立起来。

**Blocked by:** 无（可立即开工）

**Status:** ready-for-agent

- [ ] proto 一份，Swift codegen 跑通（依赖组合 grpc-swift-2≥2.4 + nio-transport≥2.13 + protobuf≥2.5，平台 macOS 15+；细节见 spec Further Notes 与记忆 grpc-swift-toolchain）
- [ ] Android/iOS 侧的生成命令记录在案（本票只验 Swift 端，命令留档即可）
- [ ] GRPCServer 起随机端口，内存假 agent/假消息源可被 loopback 客户端调用
- [ ] loopback 测试：Watch 首条=全量 agents、Open 首条=快照+后续增量事件（append/update/reset 的 oneof 形状）
- [ ] ReadScreen 回 UNIMPLEMENTED 状态码
- [ ] 会话切换（reset）事件在 Open 流上有契约测试
