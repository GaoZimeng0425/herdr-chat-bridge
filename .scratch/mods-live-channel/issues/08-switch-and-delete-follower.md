# 08: 切换——删掉「定时看文件」

**What to build:** 老逻辑整套删掉。之后 Mac 不再为了跟进内容定时读会话文件：打开会话给一次快照，往上翻页当场查，
流上只剩确认卡事件。实时内容和「会话切换的发现」等 Mods 通道（01–07）接上，那部分在票 10。

**Blocked by:** None。原先排在 04–07 之后；用户 2026-11-29 要求提前到现在做（原话「现在就删除，不要让老逻辑影响
代码逻辑」）。接受的代价：01–07 做完之前，手机上只有历史，没有实时内容。

**Touches:** 会话数据源的打开路径；跟随器及其定时轮询、定时重新定位会话、文件变化监听，和只为它们服务的增量读取、
轮询参数；只为这些路径存在的测试；技术方案 §4.1、§4.3、§4.4、§5；交接文档。

**Status:** done（2026-11-29 做完，2026-11-30 两轴评审通过后合回 main `e59a73e`；app 还没有重新部署）

- [x] 删除清单逐项核对：规格「删除清单」里的每一项都已删；历史与翻页要用的部分保留、行为不变（翻页相关测试全绿）。
- [x] 主缝测试：打开之后会话文件变长，这条流上不再有内容事件；`/clear`、`/resume` 之后这条流上没有 `reset`，
      重新打开才看到新会话（这是没装 Mods 的会话的长期行为）。
- [x] 因删除而改写或移除的测试逐一说明去留；全量测试全绿。
- [x] 技术方案相关小节改写为新状态；交接文档同步。

## Comments

**2026-11-29 实施记录**（用户要求提前做，原排 04–07 之后）

**删了什么**（产品代码 +74 / −417 行）

- `TranscriptFollower.swift` 整个文件：跟随器、文件写事件监听、轮询参数（`pollInterval` 2 秒、`watchInterval` 500 毫秒）。
- `SessionResolver.watchSession`：定时重新定位会话（`/clear`、`/resume`、Claude 重启时同流推 `reset`）。
- `TranscriptReader` 的增量读取：记偏移、只读新增、半行缓存、截断重写、增量 diff。只剩一个一次性整读函数
  `readWholeTranscript`（按 1MB 分块、一块一池，结果带每条消息首行记录的字节偏移）。
- `HcChatSource` 里跟随器的启停与计数、私有游标事件到协议事件的翻译；`TranscriptOptions` 只剩 `claudeDir`
  （mac app 与 `PermissionApprovalTests` 的构造跟着去掉 `log` / 轮询参数）。
- 顺手补的一条（评审指出）：会话文件在却读不了（没有读权限、或读到一半失败）时，`readWholeTranscript`
  抛错、`Open` 报 `UNAVAILABLE`。原先默默返回读到的部分，会把半截会话当完整快照。
- 会话路径上没有任何定时器或文件监听了（`HcChatSource`、`TranscriptReader`、`TranscriptPager`、
  `SessionResolver`、`ChatService` 里搜过 `Task.sleep` / `DispatchSource` / `Timer`，都没有）。

**现在 Open 流是什么样**

- 打开：当场整读一次会话文件，取最后 `limit` 条作快照。整读在并发执行器上跑（`nonisolated async`），
  不挡住这个 actor 上的发送、打断和别的流。
- 之后这条流上只有确认卡事件（`prompt` / `resolved`）；流结束时退掉确认卡订阅。
- 会话文件之后变长、`/clear`、`/resume`：这条流不再有反应，重新打开才看到新内容 / 新会话。
  **手机上从这版起只有历史**，直到 Mods 通道接上（票 02–07）——用户要求并接受。
- 往上翻页（`History`）不变。

**测试的去留**

新增，都做过变异验证（改动前后各见过一次红；规格轴评审员复现了其中两处变异，规范轴评审员跑了
字节偏移的探针、没有复跑变异）：

- `HcChatSourceTests.fileGrowthAfterOpenIsNotPushed`：打开后往文件追加一句，流上只有一条快照；重开才看到新的一句。
- `HcChatSourceTests.sessionSwitchIsOnlySeenOnReopen`：`/clear` 后开着的流不 `reset`，重开是新会话。
- `StreamCleanupTests.cancellingTheOpenStreamDropsItsPromptSubscription`（替代原来的「取消后跟随器停下」）：
  断言对象换成 `HcChatSource.promptSubscriberCount`（新加的 internal 计数，业务逻辑不读）。
- `HcChatSourceTests.unreadableTranscriptFailsTheOpen`：读不了的会话文件让 `Open` 报 `UNAVAILABLE`。

改写到新接口：

- `TranscriptScaleTests.wholeReadOfAMultiChunkFileMatchesOneShotNormalization`、
  `readingLeavesNothingInTheThreadsReleaseQueue`。后者在重写时先红过一次——文件句柄建在自动释放池外面，
  整次读取包进外层池后转绿（每块的小池保留，否则 200MB 的块会堆到函数返回）。
- `HistoryCursorTests.reopenedSnapshotCarriesCursorOfNewSession`：原来等「同一条流上 `reset` 之后的新快照」，
  改为「切换后重新打开的快照」，断言不变（快照的游标能翻新会话的历史）。
- `TranscriptNormalizer.feed` 不再返回「这条记录归一化关不关心」——那是增量路径用来决定要不要 diff 的，
  现在没有调用方用。
- Live 测试（`HC_LIVE=1` 才跑，**本次没有跑**）：`liveOpenReadsTheRealSession`、`liveSendReplyShowsUpOnReopen`
  重写成「重新打开才看到」；`liveInterruptStopsWorkingSession` 只换了读取接口。

删除（只为旧逻辑存在）：

- `PrivateCursorTests.swift` 整个文件，6 条：私有游标的增量语义、半行、迟到的工具结果、截断重写、多流互不影响。
- `FollowRestartTests.swift` 整个文件，2 条：pid 变化同流 `reset`、文件出现后开始推。
- `TranscriptScaleTests` 4 条，都是 `poll` 的性质：`idlePollsDoNotRereadTheFile`、`appendingCostsOnlyTheNewLines`、
  `incrementalReadAlwaysMatchesAFreshFullRead`、`aFailedReadLeavesTheCursorAfterTheLastGoodChunk`。
  `firstReadKeepsMessagesNotTheWholeFile` 也删了：一次性函数没有读取器对象可留状态，返回值里只有消息，由类型决定。
- `NormalizeTests.taskNumberArrivesWithTheResultAsAnUpdate`（增量 `update` 的语义）；「编号要读到结果那一行才有」
  由 `taskToolsCarryStructuredChangeOnTheWire` 继续守。
- `SessionResolverTests` 里两条 `watchSession`。
- `HcChatSourceTests`：`openSnapshotLimitMoreAndLiveAppendAndHistory` 去掉实时部分，改名
  `openSnapshotLimitMoreAndHistory`；`sessionSwitchPushesResetThenFreshSnapshotOnSameStream` 由上面的新测试取代。

**验证**

- 全量：Swift 两个测试目标 236 + 65 条全绿。删除后跑了两遍——第一遍只有
  `resetSnapshotCarriesCursorOfNewSession` 红，它等的正是被删掉的「同一条流上的 reset」，改成重开后转绿。
- 没碰协议（proto 未改），没碰 Android / iOS 的客户端代码；iOS 共用的客户端库随包一起编译通过。
- 没做：对着已部署的 bridge 实测空闲 CPU（在票 10）；真机眼验（部署之后留用户）。
- 留给后面的票：proto 头部的状态码表还没加 `read_transcript_failed`（加注释要重生成、三端同一个 commit，
  并进票 01 的协议改动）；翻页（`TranscriptPager`）里同类的静默 `try?` 这次没动（「翻页行为不变」），评审建议另开票。
- 评审记录：两轴各两轮。规范轴第一轮指出旧行为的注释没清干净、整读把读失败当文件结束（已改成报错）；
  规格轴第二轮指出排障工具 `herdr-chat-dump --chat` 里新加的 `try` 落在没人接错的任务里、读不了时会
  无声挂住（已改成报错退出）。
