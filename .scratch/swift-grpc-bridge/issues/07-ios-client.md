# 07: iOS 客户端——共享 proto 模块 + 最小闭环（可与 06 并行）

**What to build:** iPhone 客户端：直接 import 与 mac 服务端共享的 proto 生成模块（无手写 JSON 帧解码），grpc-swift 客户端 channel + keepalive；连接管理照已文档化的 Android 模式（loading/failed/重开、单 channel）；UI 按 IA 线稿做最小闭环：Inbox（状态分组）+ 会话页（快照+流式+发送）。

**Blocked by:** 05

**Status:** in-progress（2026-11-24 搁置：用户「ios 可以先不做」）

- [ ] iPhone 走 Tailscale 全链路：列表 / 打开会话 / 发送 / 流式回复（**待真机装机眼验**——机器侧等价路径已全绿，见 Comments；用户侧 Xcode Run 即可）
- [x] 弱网语义与 Android 对齐：打开失败出错误+重试，恢复自动重开（黑洞闸门 loopback 钉住；恢复自动重开＝watch 死亡恢复 onReady → reopenCurrentSession + Open 流租约）
- [x] **channel 状态机驱动流重启（06 票真机踩坑）**——**iOS 侧拍板为等价实现「流租约到期重发」**：grpc-swift-2 无公开 connectivityState（package-internal）看不了状态机，但实证（ZombieFactsTests）同 channel 的新 RPC 在 GOAWAY 后**自发换新连接**（与 grpc-java 的 IDLE 死锁关键差异）→ Watch 45s / Open 5min 租约到期即取消重发，僵尸流必然被清理且新流落新连接。纪律精神（「不能只靠流自身终止」）满足，残留差异与恢复上界记录在 Comments
- [x] per-RPC deadline 全覆盖 + max receive message size 调大 + keepalive 无 GOAWAY（unary 真 deadline / 流式 waitForReady+首事件闸门两分法；32MiB 双向都设——**踩坑：maxResponseMessageBytes 没接进 nio-transport 解帧器，实际由 maxRequestMessageBytes ?? 4MB 限双向**，9MB 快照实测钉住；keepalive 15s/10s 对已部署 app 40s 稳定窗 live 机器验证零回落）
- [x] 协议类型零手写（全部来自 HerdrBridgeKitProto 生成模块；手写 ServerFrame JSON 解码与 FrameDecodingTests 已删）
- [x] iOS 18+ 门槛写入工程配置；协议解码测试对齐 fixtures 惯例（ProtoMappingTests 用生成类型 serializedData→反序列化→映射全链；proto 时代约定＝in-code 样例，不再维护 JSON fixtures——08 票 cutover 后 protocol/fixtures 整体退役）

## Comments

- 2026-11-21 实现完成（worktree feature/07-ios-client，提交 54f68af）。交付物：
  - **HerdrBridgeKit 新增 `HerdrChatClient` 目标**（+`HerdrChatClientTests`）：放包内而非
    ios/ 工程里的原因＝本机无 iOS 模拟器 runtime，`swift test` on macOS 是唯一可跑的
    逻辑测试位（ios/ 的 xcodebuild test 跑不了）；ios/ app 只 link 这份。
  - **net 层**（对齐 Android 六件）：`BridgeState`（三态 + parseTarget 容忍 ws:// 前缀）、
    `Models`（AgentState 真枚举而非 Android 的字符串化——iOS 是新 UI 直接吃类型）、
    `BridgeEvent`、`ProtoMapping`（proto→模型唯一换算点，UNRECOGNIZED/未知 oneof →
    nil 跳过）、`ChatStore`（@MainActor @Observable；06 票 UX 契约逐一镜像 + **快照合并
    占位**——Open 租约幂等重发时未对账占位不丢）、`InboxGrouping`（IA ② 分组序：
    需要你→置顶→回复中→空闲→完成折叠；blocked 压过 pinned）。
  - **`BridgeClientService`**（actor）：NIOTS 传输（Darwin 官方推荐）+ 单 channel 卫生
    （换目标 cancel runTask 立拆旧 TCP）+ keepalive 15s/10s/allowWithoutCalls +
    streamOptions（waitForReady 无 deadline）/unaryOptions（真 deadline 不 waitForReady）
    两分法 + Open 首事件 15s 结构化闸门（OpenSessionTimeout）。
  - **恢复纪律（本票核心拍板，ZombieFactsTests 实证）**：
    - FACT-1：服务端优雅停机（`server.stop()`＝菜单 toggle 语义）后在流 Watch 6s+
      不终止——**僵尸流在 grpc-swift-2 同样存在**（06 票 Android 结论跨库成立）。
    - FACT-2：同一 client 上再发新 Watch **能连上新服务端拿到快照**——与 grpc-java
      「channel 落 IDLE 只被新 RPC 唤醒→没人发 RPC 就永久卡死」不同，grpc-swift-2 的
      新 RPC 会自发换新连接。**因此不需要 Android 的状态机驱动重启，也不需要重建
      传输层**：租约到期重发流即可（Watch 45s；Open 5min + 快照合并占位保幂等）。
    - 恢复语义：流自身终止/出错 → backoffMs 退避重开；watch 死亡后恢复（首事件到达
      且上轮失败过）→ onReady → VM 自动重开当前会话（Android onReady 同位）。
    - **残留差异（如实记录）**：菜单停/启场景下 Watch ≤45s 恢复，Open 流僵尸的最坏
      恢复上界＝chatLease 5min（健康链路上重发对用户无感：快照合并占位 + 稳定消息
      id 不拉动滚动；代价仅用户翻到历史深处时 moreHistory 重置）。硬断链（TCP 断）
      走错误路径秒级恢复。要与 Android 的 ~11s 完全对齐只需把 chatLease 调小——
      留给真机体验后定。
  - **ios/ app**（xcodegen，iOS 18 门槛入 project.yml）：Onboarding（IA ①）+ Inbox
    分组列表（IA ②，Spaces tab 砍掉待后续票）+ 会话页（IA ⑥ 最小闭环：快照/流式/
    发送/打断 + IA ⑦ 确认卡最小版；工具簇单行摘要、History 翻页留后续票）+ 设置
    （IA ⑧）。AppModel（@MainActor @Observable）粘合：Hooks 盒子延迟挂钩绕 Swift 6
    初始化限制。手写 ServerFrame/FrameDecodingTests/旧 AgentListScreen 删除。
  - **测试（31 条，macOS swift test）**：ProtoMapping 6（含 9MB 级序列化 roundtrip）、
    ChatStore 11（06 票语义镜像 + 快照合并占位）、BridgeState/InboxGrouping 6、
    RecoveryDiscipline 4（**停/启服务端 2.3s 恢复 agent+会话流** / 黑洞闸门 2.0s /
    unary 快败 / 9MB 大快照）、ZombieFacts 1（库行为实证）、LiveClient 2（APP_LIVE
    门控，对已部署 mac app：Watch 快照+ready+40s 稳定窗零回落 / 错 token 永不 ready）。
    全量 31+105（既有 kit 套件）双 target 连跑三轮全绿。
- **live 对拍抓到真 P1（已修）**：unary 便捷重载 `chat.send(.with{...}, options:)`
  构造的请求**不带自定义 metadata**——send/interrupt/answerPrompt/label/history 五个
  unary 全部没带 authorization token（loopback 无鉴权拦截器所以测不出，对部署 app
  一打就 unauthenticated）。修复＝全部改 `request: authedRequest(...)` 全形态；
  **loopback RecoveryDisciplineTests 的服务端鉴权改常开**（auth: .init(token:)）防
  这类裸奔再溜过去。
- 真机装机（用户侧一步）：ios/HerdrChat.xcodeproj 用 Xcode 打开 → Signing 选个人
  team（本机有 Apple Development 身份）→ iPhone 连上 Run。模拟器/真机 sdk 无签名
  编译均已在 CLI 验证（BUILD SUCCEEDED）。
- **2026-11-21 两轴 code-review（并行 sub-agent，均亲跑全量 + live）**：Spec 轴
  **fail**（1×P1 + 1×P2 + 5×P3）、Standards 轴 **mixed**（3×P2 + 7×P3）——发现
  全部处置（处置提交 8e8179e，回归 31+105 三绿 + APP_LIVE 120s 稳定窗 + 双 sdk）：
  - **P1 / P2-2（两轴同指，本票最重要的评审产出）**：GOAWAY 僵尸场景下
    watchDegraded 只在错误路径置位 → onReady 不触发 → 会话流只能等 chatLease
    300s（5 分钟静默，无事件无错误无自动重开），与 Android ~11s 差一个量级；且
    该权衡此前只在提交信息「拍板」未入工单未获用户确认。**处置（双管）**：
    ① chatLease 300s→45s（与 watch 同参）；② watchOnce 增「整轮零事件 = 僵尸
    嫌疑」判定（健康流每轮至少有自己的快照首事件）→ 置 degraded → 下轮快照
    即 onReady → VM 重开会话。菜单停/启场景恢复时效拉回 Android 量级带。
  - **P2-1（Standards）**：openChat 的 catch 不区分 CancellationError——切换/重开
    时旧流被取消，错误态误标到**新**会话（loading 是新会话的）。补
    `catch is CancellationError { return }` + 两处 `openTerminal == terminal` 守卫
    （Android 重抛纪律补回）。
  - **P2（Spec）DESIGN.md 未遵循**：UI 全系统默认样式违反硬规则。处置＝**token
    层接入**：Theme.swift（纯黑底 Grok 风 / tint #7AB6FF / 状态色 / 圆角）+ 四屏
    换肤；DESIGN.md 表内落 iOS 实现位（source-of-truth 加 Theme.swift，同 commit）。
    **排版刻度（sp→pt）与组件细节留 UI 完整票**，以 DESIGN.md 尾注豁免（完整
    对齐立票后删该行）。
  - **P2-3 / P3-1**：ZombieFacts 探针零断言（假绿面）——FACT-1 基线
    `#expect(waitUntil...)` + FACT-2 支柱 `#expect(gotSecond)` 均落硬断言（库
    升级若改变「新 RPC 自发换新连接」行为会先红在这里）。
  - P3-2：看板分类挂会话页 ⋯ 菜单（IA ④，setIndex 不再无挂点）；P3-3：连接层
    失败回显（onNotice 通道，IA ① 红字）；P3-4/5：teardown 不 await 与租约竞态
    盲区落注释记录；P3-6：watchFirstEvent 直排去 fire-and-forget（与 disconnect
    的状态序不乱）；P3-8/9：9MB 注释勘误、disconnected「未连接」文案。
  - **P3-7（记录不修）**：AppModel 编排层无自动化测试（ios/ 无测试 target、本机
    无模拟器 runtime）——VM 粘合逻辑靠 loopback 服务层测试 + 真机眼验覆盖；
    编排下沉可测层留后续票。P3-10（非本票责任）：HerdrBridgeKitTests 旧 target
    间歇崩溃先于本票存在（父提交 3/3 复现）→ 立票 09 排查。
  - **Spec 轴复审（8e8179e）：改判 pass（APPROVED）**——P1 双管处置验证通过
    （含「健康流每轮必有快照首事件」的服务端保障核证：AgentsService 进 handler
    无条件先推快照）；零事件判定顺带补上「服务端死透 + waitForReady 挂住无错」
    场景永不降级的缺口。复审新抓 3×P3 已处置（提交 4c8d915）：
    - P3-c（记录与实现不符，**勘误**）：首批处置脚本在 P2-2 断言处中断，
      FACT-1 基线断言 / 9MB 注释 / 未连接文案三项未落盘而上条提交信息误称已做
      ——三项补齐 + 本条如实留痕。
    - P3-a：状态点色接入即跨端漂移（iOS working→warn / error→err vs Android
      working→tint / error→warn）——iOS 对齐 Android Common.kt 映射。
    - P3-b：零事件降级路径补直接测试（连死端口→整轮零事件→degraded→服务端
      起→onReady 恢复联动，6.5s 用例）。
  - **Standards 轴定向复审（8e8179e）：改判 pass**——P2-1（竞态逐一推演关闭）、
    P2-2（含 /tmp 探针 11 跑实测：机制成立、恢复最终一致且有界）验证通过；
    其 P2-3/P3 建议绑在 8e8179e 上（FACT-1 断言与零事件测试当时确缺）——两者
    已在 4c8d915 落盘（本工单上节），复审后验证在位。留痕两条：
    - 良性竞态（不修）：首事件与租约同刻到达时零事件判定可能误置 degraded →
      多一次幂等 onReady 重开（瞬时视觉占位缺失，服务端不丢消息）——方向安全。
    - 时效口径诚实化：最坏对齐（错误退避主导）＝退避帽 30s + 租约 45s，
      「典型十秒级、最坏 ~75s」；Config 注释已按此改写（2c719e6）。
  - 评审确认的可取面（Standards 原文）：FirstEventGate/RecoveryFlag 手工同步无双
    resume；取消传播链完整无僵尸任务；widenPayload 有 9MB 全链路测试钉住；
    ChatStoreTests 覆盖同文连发对账与快照合并保占位等真易碎边界。
