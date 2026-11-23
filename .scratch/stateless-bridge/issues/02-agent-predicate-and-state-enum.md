# 02: 预重构：agent 判定收一处，状态入口解析成枚举，已结束终端移出列表

**What to build:** 已结束的终端从手机的 Inbox 和空间统计里一致地消失。顺带把"这个终端算不算 agent"收成单点定义，把 hc 的状态字符串在入口一次解析成枚举，为后续票铺路（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] "是 agent" = status 上报过、状态可识别、终端仍 live：只在终端模型上定义一次，快照、增量、空间统计、会话打开、写路径的权限检查全部引用它（审计时散在 6 处）
- [ ] hc `status.state` 和终端 `state` 在 hc 数据入口解析成枚举，内部不再传字符串；未知值有明确的归类，不崩
- [ ] 终端变为非 live 时 Watch 流推 `gone`；快照里也不再出现它
- [ ] 测试走 spec 规定的 seam（fake hc + loopback gRPC）：fake hc 推一个终端结束事件 → Watch 流收到 gone，之后的快照里没有它；空间统计口径与列表一致
- [ ] 修正或删除钉住"结束后仍推 updated"旧行为的测试
- [ ] `swift test` 全绿；`zsh mac/build.sh` 构建通过
