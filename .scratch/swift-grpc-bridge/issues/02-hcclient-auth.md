# 02: 真实 agent 视图——HcClient 移植 + 鉴权/whois

**What to build:** 把 01 的内存假 agent 源换成真 HcClient：两条 `hc connect` 子进程（事件订阅/普通请求）各自监督——心跳 45s 判死、退避 1s→30s、重连重订阅；hc 事件形状解析（foreground data 扁平、labels 嵌套、status 不带 status_ms 等）以现有 bridge 的 hc 测试为规格逐条移植。同时接上鉴权：每 RPC `authorization` metadata 带 token，服务端拦截器校验 + `tailscale whois` 对端校验（loopback 放行、失败按权限错误拒）。

**Blocked by:** 01

**Status:** done

- [x] hc 子进程监督与事件解析的移植测试全绿（假 hc 子进程脚本先例照搬）
- [x] 错 token 被拒、无 token 被拒、loopback 放行——鉴权拦截器测试
- [x] whois 失败/未通过按对端错误拒绝（假 tailscale 可执行文件先例照搬）
- [x] 对真 hc 起服务端，测试客户端 Watch 流能反映真实终端的增减与状态变化
- [x] hc 重启场景：子进程被杀后自动重连、agent 流恢复（监督语义对齐 bun 版）

## Comments

- 2026-11-20 完成。交付物（`HerdrBridgeKit/`，`swift test` 60/60，满负载六连绿）：
  - `HcModels.swift`（hc 协议类型子集宽松解码 + HcJSON 值类型，未知格式跳过）、`TerminalTable.swift`（归约器，插入序对齐 bun Map）、`HcConnection.swift`（NDJSON 子进程连接）、`HcClient.swift`（两条监督连接：心跳/退避/重连重订阅/stop 语义照搬）、`AgentView.swift`（toAgent/toSpaces 移植）、`HcAgentSource.swift`（AgentSource 真 hc 实现）、`TokenStore.swift`、`Whois.swift`（whois/parseUser/checkListenHost）、`AuthServerInterceptor.swift`（token + 对端校验 + 版本 metadata）、`BridgeServer` Config 加 `auth`。
  - 测试：TerminalTable 13 + HcConnection 5 + HcClient 8 + AgentView 4 + HcAgentSource 5 + Guard 6 + AuthInterceptor 6 + LiveHc 3（env 门控 `HC_LIVE=1`）+ 01 的 Loopback 10。夹具：`Fixtures/fake_hc.py`（照搬 fakeHc.ts 全套环境变量编排 + terminal.label 支持）、`Fixtures/fake_tailscale.sh`。
- **live 验证记录（2026-11-20，本机真 hc 8 终端在线）**：`HC_LIVE=1 swift test --filter LiveHcTests` 3/3——①探针终端创建（label where=SWIFT02）→ Watch 快照出现该空间，kill → 快照消失（0.5s）；②真 claude 后台起 → Watch 收到该终端 updated 状态事件（2.0s）；③kill -9 两条 hc connect 子进程 → down→up → 重订阅推新快照、表恢复（8.1s）。
- **大坑（03+ 票直接受益）**：`FileHandle.bytes`（`.lines`）的行投递会被 actor 上的睡眠任务饿死——响应与帧全部积压到超时唤醒才成批到达（时间戳实证）。读管道一律用 `readabilityHandler` 把 chunk 推进 `AsyncStream`、消费侧自己拼行（顺带就是 bun LineReader 的忠实移植）。
- 有意偏差 bun 的三处（都朝更稳的方向）：①事件连接**进程退出即刻判死**（不等心跳窗口），心跳超时路径保留（hermetic 钉住）；②`onHcState` 从没 up 过不广播 down（首连重试抖动不算断连）；③hc `snapshot` 变更即使 changed 为空也回调（missed 重建后客户端要全量刷新信号）。
- 鉴权语义映射：WS 4401 → `UNAUTHENTICATED`（错/无 token）；WS 4403 → `PERMISSION_DENIED`（whois 未通过 "peer not allowed" / whois 失败 "whois failed"）；对端按 IP 缓存（连接生命周期等价）；版本回传走响应 metadata `x-bridge-version`/`x-hc-version`（01 拍板的方案）。**流式 RPC 的服务端拒绝在客户端读 messages 时才浮出**——客户端必须消费流而不是直接 return。
- 01 review 遗留的「未知终端 throws」已折入：`AgentSource.setLabel` 加 `throws`（hc 断线 → UNAVAILABLE）；label 语境 nil→NOT_FOUND 仍够用，03 票读路径再统一 `noSuchTerminal`。
- `AgentSource` 生产装配：`HcAgentSource(hc:hasTranscript:)`（03 票接 ChatHub 后注入真 pid 查询；现在恒 false）。05 票 mac app 用 `AuthServerInterceptor.Config.liveWhois()` 组装生产对端校验。
- **2026-11-21 两轴 code-review（Standards/Spec 并行 sub-agent，均亲跑 swift test）均 pass-with-findings，已全部处置**（hermetic 64/64 五连绿 + live 3/3 复跑）：
  - **Standards P2（通知链 spawn Task 丢序 + 订阅快照交错）已修**：通知回调改 async 由读循环顺序 await（两层 Task 转发全去掉，忠实 bun 同步回调语义）；订阅快照落地前的早到通知在 HcClient 排队，快照应用后按序重放——彻底关掉「旧快照覆盖新事件 + lastSeq 回退」窗口。修此问题途中把 HcConnection 的请求等待从 CheckedContinuation 换成 AsyncStream 单消费者（响应/超时/死亡三方竞争只取首个，结构上杜绝双 resume）。
  - Standards P3 全修：whois 子进程先读后等（防管道缓冲死锁）+ 错误消息带命令名；kill() SIGTERM 3s 升 SIGKILL；`onSpawn` 让 stop() 无监督空窗；token 常量时间比较；死代码清理。
  - Spec P2（PeerGate 缓存生命周期）如实改声明：**缓存随 bridge 进程存活，tailnet 撤权后同 IP 在重启前仍过第二层校验**（token 每 RPC 仍校验）；要即时收回须重启 bridge 或换 token。记录在案，05 票组装时如需即时收回再加 TTL。
  - Spec P3：偏差②③各补钉住测试（missed 到空表仍推 snapshot；首连失败期不广播 down）；`ip(fromPeer:)` 六形状断言 + 「真 loopback → 对端校验零调用」；HcTerminal 注释列「有意不保留」字段清单（03 票读路径注意）；requireAgent 两码合一已在案（03 票回收）。
