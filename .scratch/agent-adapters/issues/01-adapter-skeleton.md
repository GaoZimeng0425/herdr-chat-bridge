# 01: bridge 适配器骨架

**What to build:** bridge 里「每种 agent 一个适配器」的骨架先立起来：Claude 的现有逻辑原样搬进 Claude 适配器，会话数据接缝的真实现按终端的
agent 种类分派。打开会话的首条整串带上「适配器状态」。非 Claude 的会话，角标不再把 hc 的记录条数当工具数，状态起点取 hc 的状态时刻。
手机上看得见的结果：opencode 会话等回答时不再挂「1」角标，omp、opencode 卡片的计时照常显示；Claude 一个像素不变。

来源：`.scratch/agent-adapters/spec.md`（适配器的形状、协议）。

**Blocked by:** None (can start immediately).

**Touches:** 会话数据接缝的真实现（按 agent 种类分派）；Claude 适配器（从现有代码原样抽出）；Agent 视图里角标与状态起点的来源；
协议首条整串的「适配器状态」及其重生成；iOS 只要求编译。

**Status:** done（2026-12-04 合并 main 并重部署；手机 / Pad 上的画面留用户看，见 Comments「待用户」）

- [x] Claude 的会话内容逻辑全部收进 Claude 适配器；分派按 hc 状态里的 agent 种类；认不出种类的终端没有适配器，行为与改动前一致
      （空白页、可发话可打断）
- [x] 协议只加不改：首条整串带「适配器状态」（缺省 / 正常 / 没报到 / 不可用）；改 proto → 重新生成 → 三端同一个提交；iOS 编译通过
      （iOS 的 xcodebuild 没跑——用户 12-02 要求不跑，见 Comments「没跑 xcodebuild」）
- [x] 角标：Claude 照旧取它自己上报的记录条数；别的 agent 在有适配器之前为 0（opencode 会话「需要你」时不再挂「1」）
- [x] 状态起点：没有适配器的 agent 取 hc 终端记录的状态时刻，取不到为 0；Claude 的算法不动
- [x] 回环用例：分派、角标口径、状态起点、适配器状态四样各有一组；Swift 全量 `--no-parallel` 不改断言全绿
- [x] 真机：只重部署 bridge（不换 APK），手机上 opencode 会话的角标与计时按上面变化；Claude 会话逐项对照改动前一致
      （对已部署的 bridge 做了部署前后的指纹对照，见 Comments「验证」；手机画面没看）

## Comments

### 实施记录（2026-12-04）

- **骨架的形状**：`AgentAdapter` 协议——`kind` / `open` / `cardFacts` 必需，`page` / `image` / `toolDetail` / `sessionInfo` / `noteSend` 有缺省实现
  （= 不提供 / 没有开着的会话）；`AdapterRegistry` 按 hc `status.app` 选（`agentKind(of:)` 与协议的 `Agent.app` 是同一个定义）；
  `Unadapted` 是没有适配器的情形（`open` 回 nil，卡片上只取 hc 的状态时刻）。Claude 的会话内容逻辑原样搬进 `ClaudeAdapter`；
  `ChatSource` / `AgentSource` 两个协议与它们的内存假实现没动。
- **没归适配器的**（仍在 `HcChatSource` / `HcAgentSource`）：查终端表与 isAgent、send / interrupt / readScreen 透传 hc、确认卡
  （挂起审批表的订阅与作答、blocked 时 `state_since` 取最早那条挂起的产生时刻）、分支（读 cwd 的 `.git`）。所以 `answerPrompt` 不过适配器：
  「先答者生效」是各 agent 共用的挂起审批表，omp / opencode 的审批以后作为表里的另一种条目接进来（留给 08 / 13 判断）。
- **会话流怎么并**：适配器交出 `SessionContent`（首条整串 + 内容事件流）；`HcChatSource` 另建一条流出（内容 + 确认卡），
  `CancellableEventStream.relay(into:failure:)` 把内容流转进去——内容流出错原样传（`session_switched`），会话流先结束时把内容流停掉
  （适配器据 onTermination 退订）。比改动前多一跳 Task，内容事件之间的次序不变。内容流没人停却自己走完 = `adapter_stream_ended`
  （UNAVAILABLE），是这次加的防御分支，现有代码走不到。
- **票面没写、实现时发现的**：hc 只在快照与 `terminal.get` 里给 `status_ms`，`status` 事件不带，`TerminalTable` 原本也不更新它——照票面直接取
  表里的值，没有适配器的 agent 的计时会一直锚在 bridge 起来那一刻（部署前那台 bridge 是 12-03 23:33 起的，omp / opencode 当天都换过状态）。
  处理：`applyEvent(_:now:)` 收事件到达时刻，状态词换了就补记（事件自己带 `status_ms` 就以它为准；hc 与 bridge 同机同时钟），`HcClient` 喂事件时给。
  既有测试 `statusEventUpdatesStatusButNotStatusMs` 钉的是「不给到达时刻就不动」，断言没改。
- **Claude 恒报「正常」**（实施者的判断，规格轴评审核过成立）：Claude 不靠探头对号、历史也读得到；「没报到」是靠探头对号的 agent 才有的状态。
  Mods 报没报到只影响实时那一段，用户此前也明确删掉了手机上的「没装 Mods」提示。
- **协议**：`ProjectedList.adapter_state = 4` 与 `AdapterState`（UNSPECIFIED / OK / NOT_REPORTED / UNAVAILABLE）；头部错误码表加
  `adapter_stream_ended`；`Agent.state_since` / `Agent.tools` 的注释改成各 agent 通用的口径。重生成产物里另有 23 行 `self.<oneof> = nil`
  是 protoc-gen-swift 1.42.1 的写法（上次生成用的版本更旧），与本次改动无关。Android 构建期自动重生成（`generateDebugProto` 已验出
  `AdapterState`）；本票不改 Android / iOS 代码。
- **没跑 xcodebuild**（用户 12-02 明确要求不跑）：工单「iOS 编译通过」那半句没有执行——新增的是纯追加的字段与枚举，生成码随 `swift build`
  编过，`ios/` 没有改动。下次有人开 Xcode 时顺手编一次。
- 组合根：`BridgeRuntime` 建一个 `ClaudeAdapter` 放进 `AdapterRegistry`，两个真实现共用；`herdr-chat-dump` 多打印适配器状态。
  技术方案同步了分层表（加「适配器」一行）、`status_ms` / `status.records` 两行、`state_since` 的取法、§5.3 流契约与 §5.4 错误码。

### 验证

- 回环 `AdapterDispatchLoopbackTests` 8 条：登记了的种类走它的适配器（整串 / 翻页 / 卡片几项 / 发话占位）、没送到的那句撤回、
  没登记的种类空白页 + 可发话可打断 + 翻页 / 取图 / 取详情的错、非 agent 仍拒、首条整串带适配器状态（正常 / 没报到 / 不可用 / 缺省）、
  角标口径、状态起点、换词补记；`TerminalTableTests` 加 3 条。既有测试断言一条没改。
- Swift 全量 `--no-parallel` 486 条绿（75 + 411）；变异 16 个全杀（登记处 / 打开 / 发话与撤回 / 两边的角标 / 计时 / 适配器状态 /
  补记的三种 / 转交的三种 / blocked 覆盖 / 卡片角标 / 翻页）。
- 评审：两轴各一轮，都是 APPROVE-WITH-NITS，无 P0 / P1。规范轴的 nit（重复的错误文案、缺省登记处两处各写一遍、`now` 的 0 哨兵、
  被停的内容流也走了出错分支、技术方案不变量漏列 `factsScans`、测试替身）与规格轴的 nit（`open` 回 nil 的语义）已在 `53b18f9` 返修，
  返修后全量仍 486 条绿。
- 对已部署的 bridge（2026-12-04 14:51 从 main `07a6694` 部署）做了部署前后的指纹对照：Claude 两条会话（216 条 / 162 条）的整串
  **去掉新增字段后逐字节相同**，卡片 18 项、翻页、会话信息、工具详情指纹全同，打开耗时 75–94 ms（部署前 70–101 ms）；
  omp / opencode 的 `state_since` 从 0 变成 hc 的 `status_ms`（分秒不差），整串为空、适配器状态为缺省；角标 0 → 0
  （两条当时都空闲，hc 没有记录可数）。新进程起来 2 分半：CPU 0.2%、RSS 92 MB、日志无错。
- 没验到的：换词补记只在 fake hc 上验过（那两条会话部署后没换过状态，真事件上没观察到）；手机 / Pad 上的画面没看。

### 留给后面票的两句

- 「没报到 / 不可用时整串为空」靠适配器自觉，bridge 不强制——05 / 10 接真适配器时收口。
- `AgentAdapter.open` 回 nil 只有 `Unadapted` 用；登记了的适配器交不出内容也要回带自己状态的空整串（协议注释里写了）。

### 待用户

- 手机 / Pad 上看：opencode 会话（`t1rm`）等回答时卡片不再挂「1」；omp（`t1rk`）与 opencode 卡片的计时在走、换状态后从换的那一刻重新起算；
  Claude 会话和以前一样（不用装新 APK，旧包本来就吃这些字段）。看完 `zsh mac/build.sh --release` 释放部署租约（现归 main）。
