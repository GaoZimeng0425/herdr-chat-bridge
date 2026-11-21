# Spec: Swift 原生 bridge + gRPC 协议（下线 bun/WS）

> 2026-11-20 拍板方向：macOS 端整体 Swift 化，传输层换 gRPC。触发背景：WS 手写连接管理连环坑
> （socket 泄漏 / 半开判死 / rid 对账 / 无 loading，均已修但每端要各修一遍）+ iOS 端未开工
> （即将第三遍手写协议客户端）。诊断过程与选型论证见 2026-11-20 晚会话。

## Problem Statement

手机 app 遥控 Mac 上 Herdr 里的 Claude Code，现状是三份手写协议实现（bridge zod / Android kotlinx / iOS Codable 即将第三份）+ 两套手写连接管理（bridge ws 心跳、Android BridgeClient 重连），协议每次演进要人肉同步三端（AGENTS.md 硬规则存在的根本原因）。连接层 bug 修完一轮还会在 iOS 端再修一遍。Mac 侧还要维护 bun 编译产物嵌入 app 的构建/签名舞步和壳↔子进程 IPC。

## Solution

- **macOS 端单进程纯 Swift**：菜单栏 app 内嵌 gRPC 服务端（grpc-swift 2.x，GRPCCore + NIO transport），bun/TS bridge、bridge-bin、`--status-json` IPC、BridgeProcess 自愈全部删除。
- **.proto 成为三端唯一契约**：Android 用 grpc-kotlin 官方客户端，iOS/macOS 共享同一 proto 生成模块。心跳/重连/deadline 全部由官方库内建（HTTP/2 PING、channel 自动重连、per-RPC timeout）。
- 现有功能全部对齐：agents 三视图、聊天（快照+增量流+发送+打断）、看板 label、prompt 透传占位。

## User Stories

1. 作为手机用户，我想点开任意 session 都能看到转圈或内容，即使 Mac↔手机链路半死也不要无声空白（gRPC deadline 保证 15s 内必有回包或报错）。
2. 作为手机用户，我想在电梯/切换 Wi-Fi 后 app 自动恢复连接并重开当前会话（客户端 channel 内建重连，无需手写）。
3. 作为手机用户，我想收到 Claude 的回复流式长出（server-streaming 首条快照 + 增量事件）。
4. 作为手机用户，我想发消息/打断/回复确认卡片（unary RPC，ack 即状态码）。
5. 作为手机用户，我想长按/菜单设置看板分类并跨端同步（AgentLabel → hc terminal.label 透传不变）。
6. 作为手机用户，我想看到 agent 列表实时更新（Watch 流首条全量 + 增量事件）。
7. 作为 Mac 用户，我想菜单栏 app 一个进程搞定一切（无子进程、无 IPC、崩溃面缩小）。
8. 作为 Mac 用户，我想 app 升级只走 xcodebuild 一条构建链。
9. 作为开发者，我想改协议时三端编译期同步（改 .proto → 三端重新生成 → 不兼容处编译红）。
10. 作为开发者，我想连接层不再手写（keepalive/重连/deadline 都是库参数）。
11. 作为开发者，我想移植 transcript 解析时复用现有 jsonl fixtures 和 bun 测试作为规格书。
12. 作为开发者，我想 iOS 端直接 import 共享生成模块，不手写解码器（kotlinx 判别字段那类坑在 Swift 端不存在）。
13. 作为手机用户，断网时 UI 有明确错误态与重试入口（应用层状态机保留，超时来源换成 deadline）。
14. 作为 Mac 用户，token 鉴权与 Tailscale whois 对端校验语义不变（换到 gRPC metadata + 拦截器）。

## Implementation Decisions

- **传输与协议**：gRPC over plaintext h2c（Tailscale WireGuard 链路已加密，等价现状 WS+token）；鉴权 = 每 RPC `authorization` metadata 带 token，服务端拦截器校验 + `tailscale whois` 对端校验（loopback 放行、失败按权限错误拒），对齐现有 ws/whois.ts 语义。
- **服务划分（herdr.chat.v1）**：
  - **Agent 来源预留**（2026-11-20 补，为「手机遥控 ZCode」feature 铺路）：Agent 消息与 Watch 流事件带 `source` 枚举（`claude_code` / `zcode`），首期只实现 `claude_code`；proto3 加字段向后兼容，ZCode provider 后续作为独立 feature 骑上本架构（读路径 = `~/.zcode/cli/db/db.sqlite`（session/message/part 表）+ `rollout/model-io-sess_*.jsonl`；写路径 = `zcode-host-local-1` 本地 API（127.0.0.1:65230，私有协议，需 spike 探明并有版本跟进风险）。
  - `ChatService`：`Open(OpenReq) returns (stream ChatEvent)`——首条事件=快照（messages+hasMore），随后 append/update/reset 事件；客户端关闭流=退订（取代 chat.close 与连接级订阅簿记）。`History` unary 分页。`Send`/`Interrupt`/`AnswerPrompt` unary。
  - `AgentsService`：`Watch(Empty) returns (stream AgentEvent)`——首条=全量 agents，随后 update/gone 事件。
  - `Label`：unary（index 空=删除语义不变）。
  - `ReadScreen`：unary，占位错误码（步骤⑥之后实装）。
  - Agent/ChatMessage/Part(tool) 字段对齐 v1.1 概念透传（pinned/space/helpers/seen/index）。
- **Swift 结构**：新 Swift Package `HerdrBridgeKit`（模块：HcClient、SessionResolver、TranscriptReader、Normalize、ChatHub、GrpcServer、Whois），mac app target 依赖它；proto 生成代码独立子模块供 iOS 客户端共享。mac app 删除 BridgeProcess/status-json/bridge-bin 相关。
- **hc 对接不变**：仍是两条 `hc connect` 子进程（Swift Process + 管道读行），心跳 45s 判死、退避 1s→30s、重连重订阅语义照搬；事件形状解析以现有 test/hc 抓包测试为规格。
- **transcript 链路照搬**：resolveSession(pid)→glob、字节偏移增量+半行缓存+截断重写、assistant 按 message.id 合并、tool_result 回挂、未知类型静默跳过——以现有 bun 测试逐条移植。
- **Android**：grpc-kotlin + protobuf-gradle-plugin；删 OkHttp/BridgeClient 手写重连与 pendingByRid 对账；ChatStore 保留 loading/failed/reopen 应用层状态机（超时改由 deadline 报错驱动）。
- **iOS**：新写客户端直接用共享生成模块 + grpc-swift client；不写手写帧解码。
- **平台门槛**：macOS 15+ / iOS 18+（grpc-swift 2.x SimpleServiceProtocol 的 @available）；手机与 Mac 均满足。
- **迁移策略**：单一 cutover、不成对双跑——按模块切片移植，每片「测试先行、绿了再下一片」，全部对齐后一个 commit 删 bridge/ 与 WS 层。protocol/fixtures/ 退役，jsonl 样例文件转给 Swift 测试继续用。
- **keepalive**：服务端 PING 周期 ~30s、客户端 keepalive 时间 ~15s（对齐本轮 bun/OkHttp 实测调参）。**配平警告**：HTTP/2 服务端有 min ping time（官方默认 5min）——无流量时 ping 得比它勤会被 GOAWAY 断连，客户端 15s keepalive 要求服务端显式放宽该阈值，否则长挂机出现断连 churn（详见 Further Notes 生产注意事项）。

## Testing Decisions

- 好测试只测外部行为：模块黑盒输入输出，不 mock 内部。
- **测试 seam（待用户确认）**：最高 seam = 进程内 gRPC loopback 集成测试（真 GRPCServer 起随机端口 + 真客户端调用），对应现有 `test/ws/server.test.ts` 的先例地位——协议行为（鉴权拒/快照/流事件/whois）全在这层测。其下模块各有独立 seam：HcClient（假 hc 子进程脚本，同 test/hc 先例）、TranscriptReader/Normalize（jsonl fixtures 驱动，fixtures 文件复用）、ChatHub（临时目录）。
- Android 侧沿用 JVM 单测（ChatStore 归约测试先例），grpc 层不 mock，用 loopback 小型 integration 测试可选。
- Prior art：`bridge/test/hc/*`（子进程 mock）、`bridge/test/transcript/*`（fixtures）、`bridge/test/ws/server.test.ts`（loopback 集成）、`android ChatStoreTest`（纯归约）。

## Out of Scope

- promptParser / screen.read 实装（步骤⑥，先功能对齐再开新 spec）。
- TLS 证书体系（Tailscale 链路内已加密；对外暴露时另立 spec）。
- Android 桌面小部件（`.scratch/android-widget/` 独立 feature，不受本迁移影响，但工单顺序排在本迁移后）。
- 协议新增功能（只做 v1.1 语义对齐，不加新能力）。
- MQTT / Connect 变体 / 云依赖。

## Further Notes

- 选型 spike 已验（2026-11-20）：bun 上 grpc-js server+client 跑通（http2 OK）；**grpc-swift 2.x 本机跑通**——GRPCServer（plaintext h2c）+ unary（CallOptions.timeout=deadline）+ server-streaming（RPCWriter 首条快照+增量事件）进程内 loopback 全绿。spike 代码在 /tmp/grpc-swift-spike（throwaway）。
- **本机工具链事实（踩坑换来的）**：protoc ✓、swift-protobuf ✓、插件 `protoc-gen-grpc-swift-2` 2.5.0（brew 装 `protoc-gen-grpc-swift`，二进制带 `-2` 后缀，flag 是 `--grpc-swift-2_out`）；**grpc-swift 2.x 活跃开发在 NEW 仓库 `grpc/grpc-swift-2`**（旧仓库 grpc/grpc-swift 停在 2.2.3）；可用组合 = grpc-swift-2 ≥2.4.0 + grpc-swift-nio-transport ≥2.13.0 + grpc-swift-protobuf ≥2.5.0（版本不配平会报「extra argument 'type'」——生成代码与库不匹配）；平台 macOS 15+/iOS 18+；客户端 `Client(wrapping:)`、GRPCServer 无 `.stop`；首编 NIO 全家约 15 分钟。
- 风险清单：①transcript/hc 易碎逻辑移植回归（对策：bun 测试为规格逐条搬）；②grpc-swift 2.x API 较新、示例少（对策：route-guide/hello-world 官方示例为范式，spike 已锚 API 形状）；③iOS 18+ 门槛；④proto 里 chat.reset 语义（会话切换）要在 Open 流上表达清楚（事件类型 oneof）。
- AGENTS.md 需随 cutover 更新：「bridge 一律 bun」等条款、三端 fixtures 惯例改 proto 惯例、mac build.sh 砍半。
- **gRPC 生产注意事项（2026-11-21 网络调研：官方指南 + Datadog/Evan Jones 等实践共识，条目挂对应票验收）**：
    1. **keepalive 两头都是坑**：不配 → 僵尸连接（被动等 OS 级 TCP 超时十几分钟，= WS 时代半开黑洞同病）；配太勤且无流量 → 服务端按 min ping time 判违规 GOAWAY（客户端 15s 需服务端放宽 min ping，05 票）。Datadog 大规模经验是往长了配（~5min），但我们私网 2 端拓扑取短值+显式放宽更合理。移动端 ping 频率还有电量维度（提案 A8）。→ 05/06/07 票验收。**05 票实测拍板（06/07 排障要知道）**：grpc-swift-2 服务端「判死」的呈现是 GOAWAY（含合规 keepalive 场景下不会误发——正反两条测试钉住），不是 TCP 断连；手机端看到 GOAWAY 先区分是正常判死（本机网络已死）还是 churn（间隔配错）。**07 票 iOS 同参落位**：NIOTS 传输 keepalive 15s/10s/allowWithoutCalls，对已部署 mac app 的 40s 稳定窗（覆盖 ≥2 轮客户端 ping + 1 轮服务端 ping）零状态回落——live 测试机器验证。
    2. **deadline 全覆盖纪律**：每个 RPC 都设（不只 Open 15s；Send/Label/History 也显式超时）。默认「无 deadline」= 弱网悬挂，Evan Jones 列为 gRPC 最易配错项之首。→ 06/07 票验收。**06 票实现 nuance**：长寿流（Open/Watch）不吃真 deadline（会杀健康流）——Open 用「首事件 15s 结构化超时闸门」（超时取消级联取消 RPC，语义等同 deadline），unary 全部真 deadline 且不带 waitForReady（快败）。07 票 iOS 同款两分法（streamOptions waitForReady 无 deadline / unaryOptions 显式 deadline）。
  3. **流式纪律**：streaming 起额外线程、可能比 unary 慢（官方 perf 指南）——Send/Interrupt 保持 unary 别顺手流式化；服务端尽早推别攒大 buffer；客户端消费不动时的 backpressure 语义要定（当前聊天流速率低，先记录不动）。拆除死锁教训 01 票已踩（CancellableEventStream）、02 票修过订阅快照交错——callbacks 里不同步阻塞是铁律。
    4. **max message size 默认 ~4MB（收方向）**：长会话全量快照可超，服务端与两客户端都要显式调大并测。→ 05/06/07 票验收。**05 票实测拍板**：服务端收方向已显式 32MiB；超限请求被掐时客户端侧呈现为 UNAVAILABLE「Stream unexpectedly closed (RST_STREAM cancel)」而非 RESOURCE_EXHAUSTED——06/07 对拍时勿误判为传输故障。**07 票新坑（grpc-swift-nio-transport 2.13）**：客户端 `CallOptions.maxResponseMessageBytes` **没接进传输层解帧器**——流处理器用 `maxRequestMessageBytes ?? 4MB` 给双向共享的解帧器定限，响应大消息实际被它掐（9MB 快照实测 resourceExhausted）。iOS 客户端两个方向都设 32MiB（请求本身很小，无副作用）。
    5. **重连语义分工**：流式 RPC 用 waitForReady + 指数退避（对齐现有 backoffMs），unary 快败快重试；channel/stub 全 app 单例复用（06 票「无 socket 并存」条目即此意，gRPC 语境同一条）。→ 06/07 票验收。**07 票实证拍板（与 06 的 Java 语义关键差异）**：grpc-swift-2 客户端收到 GOAWAY 后，**同 channel 上的新 RPC 会自发换新连接**（ZombieFactsTests FACT-2；grpc-java 是 IDLE 只被新 RPC 唤醒 → 06 票死锁）。且 grpc-swift-2 的 `connectivityState` 是 package-internal（无公开状态 API 可看）——iOS 因此不做「channel 状态机驱动流重启」也不重建传输层，纪律 = **流租约到期重发**（Watch 45s/Open 5min；新流自然落新连接，健康链路上只是同连接换流）。
  6. **排障位**：二进制不可肉眼读，websocat 的位置由 grpcurl + 服务端收发全量日志顶上；冒烟命令进 mac app 菜单「打开日志」同款入口。→ 05 票顺手，06 票不强制。
  来源：grpc.io keepalive/deadline/performance 官方指南；Datadog「gRPC at Datadog」；Evan Jones「gRPC is easy to misconfigure」；gRPC 提案 A8；systemsdigest「Six Lessons from Production gRPC」。
