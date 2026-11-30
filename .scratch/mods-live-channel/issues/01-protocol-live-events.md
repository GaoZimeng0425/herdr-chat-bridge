# 01: 协议铺路——`live` 事件与「Mods 已报到」

**What to build:** 手机与 bridge 之间的协议加上「实时」这一类事件，以及快照里的「Mods 是否已为这条会话报到」。这一张不改任何行为：三端照旧工作，只是都认识新字段；旧客户端（iPhone）收到新事件会安静地跳过。字段与语义见规格「协议增量」。

**Blocked by:** 00（前提核实后协议才定稿）

**Touches:** 协议定义与生成码（三端同一个 commit）；iOS 与 Android 事件映射层对未知事件的处理；契约测试（内存假数据源 → 进程内 bridge → 客户端）。

**Status:** done（2026-11-30，分支 `feature/mods-live-channel`；两轴评审通过后合回 main）

- [x] 快照带 `mods_connected`；`ChatEvent` 新增 `live`，内含规格列的六种（started / delta / commit / drop / turn_done / mods_state），字段编号不与既有冲突。
- [x] 改协议 → 重新生成 → 三端同一个 commit；Android 构建通过，iOS 共用库与 app 编译通过。
- [x] 契约测试：内存假数据源发出每一种 `live` 事件，Android 与 iOS 的映射层各自的结果符合规格（Android 全部映射；iOS 跳过且不抛错）。
- [x] 协议头部注释写清新事件的语义与顺序保证（同一条流上按产出顺序到达；`commit` 排在它取代的临时块之后）。
- [x] proto 头部的状态码表补 `read_transcript_failed`（`UNAVAILABLE`：打开会话时会话文件打不开、或读到一半失败；
      票 08 已经在发这个状态，只是头部注释还没写）。
- [x] 既有测试全绿；新测试做过变异验证（去掉一个映射分支必须变红）。

## Comments

**2026-11-30 实施记录**

**协议定下来的形状**（规格只画了骨架；子消息的字段在这里定，以 `bridge.proto` 的头部注释为准）

- `ChatSnapshot.mods_connected = 4`：打开这一刻 Mods 是否已为这条会话报到。
- `ChatEvent.live = 7`，内含 `ChatLive { terminal; oneof kind { started = 2, delta = 3, commit = 4, drop = 5,
  turn_done = 6, mods_state = 7 } }`——编号与规格「协议增量」一致，不与既有冲突。
- `LiveBlockStarted { block_id, kind, tool_name, summary }`、`LiveBlockKind { TEXT, THINKING, TOOL, USER_INPUT }`：
  工具名和一句话说明放在开始事件里（票 06 要在工具开始时就显示卡片）。
- `LiveTextDelta { block_id, text }`。
- `LiveCommit { repeated drop_block_ids; oneof change { ChatMessage append = 2; ChatMessage update = 3 } }`：
  规格写的是「按既有 append/update 规则并入」，这里把「追加还是覆盖」在协议里写明，客户端不用猜
  （同一条消息分几行落盘时先 append 后 update）。
- `LiveDrop { repeated block_ids }`、`LiveTurnDone {}`、`LiveModsState { connected }`。被打断不单独标：
  被打断前说出来的部分会落盘、由 `commit` 并入（票 00 实测），客户端不需要区分；以后要加也只能加字段。
- 头部注释：实时内容的来由（两种东西：进行中的块 / 正式消息）、快照后的重放顺序、顺序保证、旧客户端跳过；
  状态码表补 `read_transcript_failed`（票 08 留下的）。

**三端（同一个提交）**

- Swift：重新生成产物（只增不减，工具链版本没变）；内存假源 `InMemoryChatSource` 加两个驱动口
  （`seed(modsConnected:)`、`live(_:)`）。真实现这一张不动：不产生 `live`，快照的 `mods_connected` 恒为 false。
- iOS 共用客户端库：映射层对 `live` 一律跳过（重新生成后编译器要求补这个分支）；`mods_connected` 不映射。
- Android：`BridgeEvent.ChatLive(terminal, LiveEvent)`、`ChatSnapshot.modsConnected`；`LiveEvent` 六种加 `BlockKind`。
  认不出的归 null：没有种类、块的种类未填或不认识、`commit` 没带正式消息。`ChatStore` 对 `ChatLive` 什么都不做
  （Kotlin 2 对密封类的 `when` 语句要求写全，所以显式写了空分支）——票 03 起才进界面。
  `LiveEvent.Commit.overwrite` 对应协议里的 append / update（评审建议改名：原先叫 `update`，`false` 其实是「追加」）。

**测试**（每条都做过变异验证）

| 测试 | 守什么 | 改坏哪里会红 |
|---|---|---|
| `LoopbackContractTests.openCarriesLiveEventsUnchangedAndInOrder` | 六种 `live` 原样、按序过真实的 gRPC；`mods_connected` 真假两档 | bridge 把 `live` 换成 `reset` |
| `LiveEventsOnTheWireTests.liveEventsAreSkippedAndTheStreamKeepsDelivering` | iOS 共用库：跳过、流不断、后面的事件照常到 | `live` 映射成别的事件 |
| `ProtoMappingTests.liveEventsAreSkippedWithoutBecomingOtherEvents` | 六种各映射为 nil | 同上（六处断言全红） |
| `ProtoMappingTests.snapshotWithModsFlagStillMaps` | 带标记的快照照常映射 | 见到标记就丢快照 |
| `ProtoMappingTests.eventKindFromANewerBridgeIsSkippedNotFatal` | 对端以后新增的事件：解包不失败、跳过 | 「未知事件」映射成 `reset` |
| `LiveEventMappingTest`（Android，7 条） | 六种映射、append / update 分得清、认不出的归 null、`mods_connected`、向后兼容 | 前六条：七处一起改坏 → 全红（含去掉 `delta` 分支）；第七条同上一行；返修补的两处断言各由一个变异验过 |
| `ChatStoreLiveEventsTest`（Android） | 六种实时事件不改变会话页状态 | 分支里清空消息 |

说明：Android 没有进程内 bridge 的测试夹具，「契约」在「手拼的 proto → 映射函数」这一层测（先例 `ProtoMappingTest`）；
过线那一段由 Swift 的两条测试守（同一份 proto、同一个 bridge）。向后兼容那条用手拼的线上字节（`ChatEvent` 的 8 号
字段）构造出「协议里不存在的事件」——原来的 `unknownOneofSkipped` 只测了空事件。

**验证**

- Swift 全量 237 + 69 条全绿；Android `testDebugUnitTest` 267 条全绿，`spotlessCheck`、`assembleDebug` 通过；
  iOS `xcodebuild`（generic/platform=iOS）BUILD SUCCEEDED。
- 没部署之前手机上看不出任何变化（真实现不产生 `live`）；合并后按流程重新部署 bridge。手机上的 APK 没有重装
  （这一张不改行为，旧 APK 对新协议兼容）。
- 过程中的一次乌龙：往 `ProtoMappingTests.swift` 追加测试时，把既有测试 `screenPromptMapsTextAndOptionLabels` 的
  期望值敲错了两个词（this → the），测试变红，绕了一大圈才用 `git diff` 看出来；已从 HEAD 原样恢复，
  最终这个文件的 diff 零删除。
- 文档：`docs/技术方案.md` §5 的事件清单等票 09 收尾时统一改写；`HANDOFF.md` 合并后更新。

**评审记录**（2026-11-30，两轴各一轮，都是 APPROVE）

- 规范轴：2 条 P2、4 条 P3。已改：`ProtoMapping.chatEvent` 的一句注释失真（写着「proto 事件里不带 terminal」）；
  proto 里「实时内容」小节原先插在确认卡消息中间，挪到 Open 流事件小节末尾，状态码表那一行补了票号并对齐；
  `LiveEvent.Commit.update` 改名 `overwrite`；假源的 `reported` 改名 `modsReportedTerminals`。
  未改：测试辅助代码（`Recorder` / `waitUntil`）与别的测试文件各有一份——是既有惯例。
- 规格轴：2 条 P3。已改：`mods_state` 的测试只喂过 `connected=true`（评审员的变异「恒真」能活下来）→ 补了 false；
  proto 注释「正式消息：已写进会话文件的」与规格「`commit` 一律用上报里的内容生成，不等文件」矛盾 → 改成
  「Mods 报了落盘的（不等会话文件真写出来）」。顺手补了一条「terminal 取流上下文」的断言。
- 两位评审员各自重跑了生成脚本（零差异）并复现了变异。
- **给票 02 的输入**（规格轴提醒）：`LiveCommit` 是 append 还是 update 由 bridge 判定——同一条流已经发过这条消息的
  编号就发 update，所以 bridge 要记住每条流发过哪些编号。
- 评审前就把 Status 标成 done 并随代码进了分支（规范轴指出工单改动应直接在 main）：合并后在 main 上补合并哈希。
