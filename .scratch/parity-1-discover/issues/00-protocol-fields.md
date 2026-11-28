# 00: 协议字段铺路

**What to build:** 步 1 的「共享缝」。三个新字段从数据源一路到达两端客户端，在线上可见、被契约测试钉住，但没有任何界面：
**父会话**（这个会话是谁起的）、**模型**（这个会话用的模型短名）、**任务变更**（`TaskCreate` / `TaskUpdate` 两条工具调用的结构化形态）。
后面的 03（副标题）、04（子会话嵌套）、06（任务清单）都读这些字段；集中在这张票改契约，它们就不用互相等。

来源：`.scratch/parity-1-discover/spec.md` 实现决策第 3–5 条；事实依据见该文件 Further Notes。

**Blocked by:** None (can start immediately)。与 01（未读标记）触点不重叠，可并行。

**Touches:** wire 契约（proto 定义与重生成产物）；bridge 的 hc 终端解码（父会话）；bridge 读会话记录末条的那次读盘（模型名）；bridge 归一化里的任务变更提取；Swift 测试夹具目录；Swift 客户端包的字段映射；Android 的字段映射与领域模型。

**Status:** done（2026-11-28，merge `5bf4f1c`；已部署）

- [x] `Agent` 多出两个可空字段：父会话（父终端地址，没有则空）、模型（会话记录里最近一条 assistant 消息的模型名，去掉 `claude-` 前缀，取不到为空）。
      工具调用多出可选的任务变更，两种：创建（编号、标题、说明）、状态更新（编号、状态；状态原样透传）。
      全部是 additive，旧客户端不受影响。
- [x] 回环契约测试（最高缝，先例：现有进程内 gRPC 回环测试）：假 hc 快照里带 `parent` 的终端 → 客户端收到的会话带父会话；
      会话记录夹具里的模型名 → 会话模型；含 `TaskCreate` / `TaskUpdate` 的夹具 → 对应工具调用带任务变更；首份快照三样齐全。
- [x] 归一化单测（夹具放现有 Fixtures 目录，缺件大声死）：编号从结果文本解析（形如 `Task #4 created successfully`）、
      编号不连续（#1 后直接 #4）、只更新未创建、结果文本认不出来时不带字段且不报错。
- [x] hc 解码单测：快照与 `created` 事件里的 `parent` 都能解出；没有 `parent` 时为空。
- [x] Android 映射单测：三个字段「有」和「没有」两种情况都映射正确。
- [x] Swift 全量测试绿；iOS 工程仍能编译（`xcodebuild` BUILD SUCCEEDED）；Android 单测绿（5 条 Roborazzi 截图比对在 main 上本就红，
      与本票无关，见 Comments）；proto、重生成产物、三端映射在同一个提交。
- [x] 模型名的取值时机核对过并在本票 Comments 里记一笔：为状态起点读会话记录末条的那次读盘，是否覆盖所有有会话记录的会话；
      覆盖不到的情况（比如从未被读过的空闲会话）写明「模型留空」还是补一次读，由实现时按成本定。
- [x] bridge 重部署后，用现成的 dump 命令行工具对一个真实会话能看到模型名。

**Out of scope**

- 任何界面（父会话给 04 用，模型给 03 用，任务变更给 06 用）。
- iOS 的功能；iOS 只要求仍能编译（AGENTS.md「当前范围」）。
- 写已读（协议不变，在 01）。

## Comments

**2026-11-28 实施记录**（分支 `feature/parity-1-discover`；提交 818858b + 两轴评审返修）

**模型名的取值时机**（票面要求记一笔）

- HcAgentSource 每次出 Agent 视图——首份快照、每个 hc 事件后的 `updated`、`setLabel` / `refresh`——都经同一个 `agentView(_:)`，
  它读一次会话文件末尾、同时取状态起点与模型名（`deriveTranscriptTail`）。所以**凡有会话文件的会话都被覆盖**，
  不存在「从未被读过的空闲会话」，不需要补读。
- 取不到的情况一律「模型留空」：会话文件不存在；文件里还没有助手消息（刚启动，或 `/clear` 之后只有系统记录——真机 `t10m` 就是
  这个形态）；末尾只有宿主合成的助手记录（`model` 是 `<synthetic>`，即 API 出错提示或「No response requested.」，本机 69 条）。
- 代价：`/model` 切换之后，模型名要到**下一个终端事件**（发下一条消息、状态变化）才刷新，不是即时的。
- 成本：没有新增读盘。working 的扫描本来就要走回上一条用户输入；其余状态原先扫到末条即停，现在多越过末尾几条非助手记录。
  量了本机 600 个真实会话：末条助手消息离文件尾 p50 = 6 行 / 12.6KB，p90 = 13 行 / 22.8KB，p99 = 40 行 / 267KB，最大 320KB；
  约 7% 多读一个 64KB 块。另加了回看上限 512KB（覆盖全部实测）：防的是模型名字段将来认不出时，每次出视图都把整个文件读穿。

**任务变更的两条实现取舍**

- `TaskUpdate` 的编号与状态入参里就有，调用一出现就带，不等结果。本机 126 条 `TaskUpdate` 结果无一失败，所以没做
  「结果报错就撤回」；真遇到失败的更新，清单上会显示成已改。
- `TaskCreate` 的编号只在结果文本里：结果到达才带（经 `update` 事件补上）。分页切点把调用和结果分开时，结果行夹在两条消息之间、
  随更早一页连同调用一起重读，所以**加载更早后编号会补上**（`taskNumberSurvivesPageCutBetweenCallAndResult` 钉住，06 可依赖）。

**验证**

- Swift 全量 294 条全绿（230 + 64）；xcodebuild（generic/platform=iOS）BUILD SUCCEEDED；Android ProtoMappingTest 10 条绿、spotlessCheck 过。
- 变异验证：故意改坏三处实现（parent 解码、去前缀、编号解析）→ 10 处断言红。
- Android 全量 237/242：红的 5 条是 Roborazzi 截图比对（MarkdownGallery / UserBubbles / QueuedBubble / PadShellSelected840 /
  PadShellSelected1280）。把本票的 Android 改动暂存后在 main 代码上重跑，同样红——来自 3acceaa（气泡留白、行内代码色，
  按指示未跑测试），对比图里差的正是气泡下移几像素与行内代码变亮。与本票无关，**待单独重录基线**。
- 真实会话：dump 对 `t1hg`、`t1g9` 显示 `model=opus-5-5`；`t10m`（`/clear` 后无助手消息）为空。
- 两轴评审均 APPROVE-WITH-NITS、无 P0/P1。规范轴已全部处理：`intValue` 复用 `int64` 并补数字 / 小数用例、`toAgent` 的
  `model` 改必填、夹具与期望收成 `TasksFixture`、模型回看上限。规格轴已处理：`<synthetic>` 不算模型、「结果到达后经 update
  补上编号」与「翻页切点」各补一条用例；其余为记录性（取值时机与 `/model` 刷新延迟，见上）。

**顺手修（与本票无关，但「Swift 全量测试绿」离不开它）**：main 的 `HerdrBridgeKitTests` 此前编译不过——222350c 补的用例断言
内部函数 `messageGroupKey`，测试文件却是普通 `import`。`NormalizeTests` 改成 `@testable import`。

**部署与线上核对**

- 从 main 增量构建部署（26 秒，22:19 上线，签名校验过）。部署租约续在 main 名下、**没有释放**——真机验收完由持有者
  执行 `zsh mac/build.sh --release`。
- dump 对 `t1hg` / `t1g9` 显示 `model=opus-5-5`。
- live 对拍（新增 `LiveClientTests.snapshotCarriesModelAndParent`，`APP_LIVE=1 swift test --filter LiveClientTests`，
  经真客户端栈连已部署的 bridge）：8 个会话里 7 个带 `model=opus-5-5`，`t10m` 为空。旧 bridge 配新客户端时这条会红。
- 非空的 `parent` 没在真机上见到（当时没有子会话在跑）：形状以 hc schema 为准（字符串地址或 `null`，与 `Agent.terminal`
  同形），有用例覆盖；留给 04 的真机眼验。
- 顺带的真实例子（给 01 用）：`t1g9`「完成」、`turn=15`、`seen=14`——完成了一轮还没看，正是未读规则要标的那种会话。

**给在飞的 `fix/transcript-poll-perf`**：那张票的「同病第二处」正是本次改的读会话末尾函数（`deriveStateSince` →
`deriveTranscriptTail`，`lastTimestamp` → `scanBack`）。本票没有增加读盘次数；那边合并时请在新函数上做优化。
