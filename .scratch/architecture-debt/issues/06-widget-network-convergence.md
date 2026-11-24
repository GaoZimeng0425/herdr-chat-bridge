# 06: widget 短连接 / 状态源与主客户端收敛

**What to build:** widget 的独立拉取是平台约束下的必然（进程隔离），但重复实现要收敛。spec 结论 P2-6。

- `OneShotBridge.kt:17-39` 自建 channel 取 Watch 首事件；对比 `GrpcBridgeClient.kt:83-89` 少了
  keepalive 与 32MiB 收向上限——大快照（>4MB 默认解帧上限）场景 widget 会失败而 app 正常。
- 复用 `parseTarget` / `authMetadata` / `ProtoMapping`（票 01 后映射走领域类型），
  并把 channel 参数（keepalive、maxInboundMessageSize、超时语义）抽成共享常量或工厂。
- 明确第二份状态源（DataStore `WidgetStore.kt` vs app 内存 `ChatStore`）的存在理由并在 spec 写清；
  若保留，写快照的节流/失败语义要与 app 主路径对齐（不冲掉最后已知好数据）。

**证据：** `OneShotBridge.kt:19-21` 裸 `OkHttpChannelBuilder`；`WidgetStore.kt` 独立 DataStore 文件。

**验收标准：**
- [ ] widget 与 app 共用同一份 channel 配置常量（keepalive 15s / 32MiB / 超时）
- [ ] 构造 >4MB 快照的 loopback 测试：主客户端与 widget 短连接都能拿到
- [ ] `parseTarget` / `authMetadata` 各只剩一份定义（rg 验证）
- [ ] widget 失败路径保留最后已知快照 + 离线标记的测试仍全绿

**Blocked by:** 01, 05

**Status:** needs-triage
