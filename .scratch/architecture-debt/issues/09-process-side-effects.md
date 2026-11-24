# 09: 进程级副作用与服务端停机生命周期

**What to build:** 收敛底层组件的全局副作用，补完整的服务端 stop 语义。spec 结论 P3-9 / P3-10。

- `HcConnection.swift:70,87` 在实例 `launch()` 里 `signal(SIGPIPE, SIG_IGN)`，改进程全局处置。
  把置位收口到宿主启动的一处（mac app 启动 / 测试 helper 入口），或正式文档化为"宿主责任"并加测试守卫；
  不要在每条连接启动时反复置。
- `BridgeServer.swift:143-145` 的 `stop()` 只 `beginGracefulShutdown()` 不等 serveTask；
  补一个有界等待（如 2s）+ 强制拆残留流，让同进程「停止→启动」不再依赖 `start()` 的 5 次 EADDRINUSE 重试兜底。
- `LogSink`（`BridgeRuntime.swift:287-317`）固定路径单例，确认多实例/测试场景下不会互相踩（当前看是串行队列追加，风险低）。

**证据：** `HcConnection.swift:16-19` 注释承认进程级副作用；`BridgeServer.swift:73-77` 注释记录同端口重启竞态。

**验收标准：**
- [ ] SIGPIPE 处置只在宿主启动处置一次，`rg 'signal\(SIGPIPE'` 命中 1 处
- [ ] 有重复 start/stop 测试（≥3 轮）断言端口可立即复用、无 serveTask 残留
- [ ] `swift test` 全绿

**Blocked by:** 无

**Status:** needs-triage
