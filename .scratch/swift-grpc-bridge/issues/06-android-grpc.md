# 06: Android 切 gRPC——grpc-kotlin 客户端 + ChatStore 瘦身

**What to build:** Android 客户端从 OkHttp WebSocket 换 grpc-kotlin：channel 复用 + 内建重连（退避语义对齐现有 backoffMs）、per-RPC deadline（chat.open 15s 超时由 deadline 报错驱动，替代手写超时 job）、keepalive 客户端参数。ChatStore 删 rid 簿记与 ack 对账（unary 调用结果即回执），loading/failed/reopen 应用层状态机保留（这次空白 bug 修出的 UX 语义不变）。三视图 UI、工具簇、Markdown、PromptCard 一概不动。

**Blocked by:** 05

**Status:** done

- [x] 真机全链路：列表三视图 / 打开会话（快照+流式）/ 发送 / 打断 / 看板 label 跨端可见（2026-11-21 用户眼验通过）
- [x] 弱网语义保持：链路黑洞时打开会话 15s 内出错误+重试（deadline 驱动），恢复后自动重开当前会话（停/启 bridge 真机复验：~11s 自动恢复，用户确认）
- [x] per-RPC deadline 全覆盖：Send/Label/History 等所有 unary 显式超时，不只 Open（2026-11-21 调研，见 spec Further Notes）
- [x] 流式 Open 重连用 waitForReady + 退避（对齐 backoffMs），unary 快败快重试（承重墙=channel READY 驱动重开，见 Comments 语义澄清）
- [x] max receive message size 调大（>4MB 长会话快照可传，loopback 双向测试钉住；真机 32MiB 配置在位）
- [x] keepalive 15s 全程无 GOAWAY/重连风暴（真机 120s 观察 + 状态迁移日志机器验证）
- [x] 无 socket 并存：任何时刻到服务端只有一条 channel（真机 ss 实测恰一条 ESTAB；换目标 shutdownNow）
- [x] ChatStore 归约测试改造后全绿（loading/failed/重开语义有测试钉住）
- [x] OkHttp WebSocket 依赖从构建里移除

## Comments

- 2026-11-21 实现完成。交付物（`android/`）：
  - **构建**：protobuf-gradle-plugin + grpc 全家 1.57.2（与 grpc-kotlin 1.4.1 的
    strictly 锁配平——1.6x 生成桩会撞 @Override）；`app/src/main/proto` 符号链接到
    `../HerdrBridgeKit/Protos`（单一 proto 源，改协议三端同 commit）；okhttp 从
    构建移除。
  - **net 层**（五件，替换 BridgeClient/Frame）：`BridgeState`（三态枚举 +
    `parseTarget` 兼容旧 `ws://host:port/v1` 存量地址零迁移）、`Models`（渲染 DTO，
    剥 @Serializable）、`BridgeEvent`（事件模型：Watch 快照 agents+spaces 同载）、
    `ProtoMapping`（proto→模型唯一换算点，枚举字符串化保 UI 既有匹配、未知形态
    跳过）、`GrpcBridgeClient`（OkHttp channel：keepalive 15s/10s/withoutCalls、
    32MiB 收向、单 channel 卫生、Watch waitForReady+backoffMs 重开、Open
    waitForReady、unary deadline 10s/History 15s）。
  - **ChatStore 瘦身**：rid 簿记/ack 对账/nextRid/pendingByRid 全删；unary 回执走
    `markSendResult(text, ok)`；loading/failed/reopen 状态机原样（占位
    Sending→Sent→canonical 回声替换的同文本对账保留）。
  - **AppViewModel**：openChat→`openSession` 挂起（首事件 15s 闸门，超时
    OpenTimeoutException→markOpenFailed）；onReady（channel READY）自动重开当前
    会话＝原 onAuthed 语义；unary 全走 `launchUnary`（快败记日志，send 带
    onFail 回执）。
  - 测试：ChatStoreTest 重写 8 条（状态机/对账/terminal 归属/history 前插去重）、
    ProtoMappingTest 4、BridgeStateTest 3、FrameTest 删；Grouping/Segments/
    Roborazzi 截图 7 张零回归（UI 仅机械换型：BridgeClient.State→BridgeState、
    Authed→Ready、ServerFrame.Prompt→net.Prompt）。
- **Open 流的「deadline」拍板**：真 gRPC deadline 不适用于长寿流（15s 会杀健康
  流）。实现用 `withTimeoutOrNull` 首事件闸门——超时取消级联取消底层 RPC
  （collectJob 在 coroutineScope 内），语义等同 deadline；unary 是真 deadline。
  spec Further Notes #2 的字面（「Open 15s 超时由 deadline 报错驱动」）按此理解。
- **真机记录（2026-11-21，设备 1bef2518，装包覆盖安装——prefs 存量 ws:// 地址
  +token 原样跑通=零迁移验证）**：
  - channel IDLE→CONNECTING→READY 约 200ms（连部署中的 mac app，Tailscale 链路，
    非 loopback 对端真走 whois）。
  - `ss -tn`：恰一条 ESTAB（100.64.23.11:随机端口 → 100.119.43.15:7790）——
    「无 socket 并存」机器验证 ✓。
  - 120s 观察（覆盖 4×服务端 30s ping 周期 + 8×手机 15s keepalive）：日志仅
    一轮状态迁移，无 Watch 断流、无 GOAWAY、无重连循环——「keepalive 15s 全程
    无 churn」机器验证 ✓。
  - **待用户解锁后眼验的 UI 交互项**（锁屏 PIN 无法 adb 驱动）：列表三视图/
    打开会话（快照+流式）/发送/打断/看板 label 跨端；顺带弱网项（停 mac app 后
    打开会话看 15s 错误态+恢复自动重开）。
- **语义澄清（对照验收 4 的字面）**：Open 流的重开承重墙 = channel READY 信号
  （keepalive 10s 判死把 channel 打进 TRANSIENT_FAILURE → 恢复触发 READY →
  onReady → openChat 重开，重开退避由 channel 内建重连承担）；backoffMs 显式
  作用于 Watch 流的断开重开。两者的「恢复后自动重开当前会话」语义与工单字面
  等价，承重构件不同，记录在此。
- **2026-11-21 两轴 code-review（并行 sub-agent，均亲跑 gradle 全绿）**：双
  **fail**（2×P1 + 1×P2 + 若干 P3）——已全部处置（全量 40/40 三绿 + 真机复装复验）：
  - **P1①（本票引入的真 bug：截图守门静默失效）**：重写 build.gradle.kts 时把
    `roborazzi.test.verify` 误打成 `robolectric.test.verify`，7 张截图「全绿」
    是假绿。修复 + 补根因：in-test 规则的基线目录要从 `roborazzi.output.dir`
    系统属性注入（`roborazzi{}` 的 outputDir 只作用于 record/verify task，不进
    单测 JVM——这条本仓一直缺，之前的守门也只在 task 路径上有效）。红绿双向
    验证：全基线绿（渲染与基线一致=UI 换名零视觉改动得证）；挪走一张基线即红。
  - **P1②（Send/Interrupt/AnswerPrompt 无 deadline 且 waitForReady）**：黑洞
    链路下永久挂起、占位永远 Sending。重构 `streamStub`（waitForReady 无
    deadline，长寿流）与 `unaryStub`（显式 deadline、不 waitForReady，快败）
    两分法，三个 unary 补 10s deadline（History 15s、Label 10s 原本就对）。
  - **P2（服务端正常收流后 loading 悬挂）**：openSession 正常返回且快照未到时
    VM 补 `if (store.loading) store.markOpenFailed()`——无声转圈改错误态。
  - P3：文本对账改「只吃最早一条占位」（同文本双发不连坐）+ 测试；UNRECOGNIZED
    枚举/未知 oneof → null 的映射测试补齐；proto 符号链接的跨平台权衡注释；
    channel 换目标改 `shutdownNow`（严格单连接语义，VM 会全量重开无需优雅收尾）；
    grpc-protobuf-lite（grpc-kotlin 传递带入）与 full 并存记录在案（R8 会剔，
    无正确性影响）。
  - 记录性处置：grpc-kotlin 流取消是否真发 RST_STREAM 未抓包（结构推断：scope
    取消 → collect 取消 → ClientCall.cancel，grpc-kotlin 标准语义）。
- **2026-11-21 用户真机暴露恢复缺陷（提交后 hotfix）**：菜单「停止→启动 bridge」后
  手机永远「连接中」。根因是三头死锁：服务端优雅停机发 GOAWAY 但**不杀已在流**
  → 手机 Watch RPC 活在已排空的传输上永不终止（无重试日志佐证）→ channel 落进
  IDLE，而 grpc-java 的 IDLE **只被新 RPC 唤醒**——没人再发 RPC 就永久卡死，
  僵尸 TCP 挂着（ss 实证 ESTAB 残留）。修复：channel 状态机监测「脱离 READY」
  （READY→IDLE/TF）即重启 Watch——取消僵尸 RPC（同时解除服务端 handler 挂起，
  旧连接排空关闭）+ 新 RPC 驱动重连，恢复后 onReady 自动重开会话。真机全链路
  复验（AppleScript 驱动菜单）：停止→1ms 内重启 Watch→TF→僵尸连接清；启动→
  ~11s（grpc 内建重连退避）恢复 READY→新连接。**07 票 iOS 客户端必须同款纪律：
  状态机驱动流重启，不能只靠流自身终止。**
