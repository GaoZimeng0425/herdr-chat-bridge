# 06: Android 切 gRPC——grpc-kotlin 客户端 + ChatStore 瘦身

**What to build:** Android 客户端从 OkHttp WebSocket 换 grpc-kotlin：channel 复用 + 内建重连（退避语义对齐现有 backoffMs）、per-RPC deadline（chat.open 15s 超时由 deadline 报错驱动，替代手写超时 job）、keepalive 客户端参数。ChatStore 删 rid 簿记与 ack 对账（unary 调用结果即回执），loading/failed/reopen 应用层状态机保留（这次空白 bug 修出的 UX 语义不变）。三视图 UI、工具簇、Markdown、PromptCard 一概不动。

**Blocked by:** 05

**Status:** ready-for-agent

- [ ] 真机全链路：列表三视图 / 打开会话（快照+流式）/ 发送 / 打断 / 看板 label 跨端可见
- [ ] 弱网语义保持：链路黑洞时打开会话 15s 内出错误+重试（deadline 驱动），恢复后自动重开当前会话
- [ ] per-RPC deadline 全覆盖：Send/Label/History 等所有 unary 显式超时，不只 Open（2026-11-21 调研，见 spec Further Notes）
- [ ] 流式 Open 重连用 waitForReady + 退避（对齐 backoffMs），unary 快败快重试
- [ ] max receive message size 调大（>4MB 长会话快照真机可开）
- [ ] keepalive 15s 全程无 GOAWAY/重连风暴（依赖服务端放宽 min ping，logcat 验证）
- [ ] 无 socket 并存：任何时刻到服务端只有一条 channel（logcat 验证）
- [ ] ChatStore 归约测试改造后全绿（loading/failed/重开语义有测试钉住）
- [ ] OkHttp WebSocket 依赖从构建里移除
