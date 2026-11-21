# 07: iOS 客户端——共享 proto 模块 + 最小闭环（可与 06 并行）

**What to build:** iPhone 客户端：直接 import 与 mac 服务端共享的 proto 生成模块（无手写 JSON 帧解码），grpc-swift 客户端 channel + keepalive；连接管理照已文档化的 Android 模式（loading/failed/重开、单 channel）；UI 按 IA 线稿做最小闭环：Inbox（状态分组）+ 会话页（快照+流式+发送）。

**Blocked by:** 05

**Status:** ready-for-agent

- [ ] iPhone 走 Tailscale 全链路：列表 / 打开会话 / 发送 / 流式回复
- [ ] 弱网语义与 Android 对齐：打开失败出错误+重试，恢复自动重开
- [ ] **channel 状态机驱动流重启（06 票真机踩坑）：连接脱离 READY 即取消并重发
  Watch/Open——服务端优雅停机的 GOAWAY 不杀已在流，只靠流自身终止会永久卡死
  （Android 的 hotfix 见 06 工单 Comments，复刻同款纪律）**
- [ ] per-RPC deadline 全覆盖 + max receive message size 调大 + keepalive 无 GOAWAY（与 06 同参，见 spec Further Notes）
- [ ] 协议类型零手写（全部来自生成模块）
- [ ] iOS 18+ 门槛写入工程配置；协议解码测试对齐三端 fixtures 惯例（用生成类型反序列化样例）
