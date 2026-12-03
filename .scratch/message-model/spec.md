# message-model — 会话消息投影层重构

> 2026-12-02 定稿。上游：`findings.md`（调研结论 + 第六节 grill 定稿十条决定），原始报告在 `research/`。
> 范围：bridge（Swift）+ Mods + Android；协议改动三端同一个提交，iOS 只要求仍能编译（AGENTS.md「当前范围」）。

Status: done（2026-12-03 全 9 票收官，09 切新路删旧路合并 `d38d411` 并部署；06–09 用户 Pad 真机验收通过（2026-12-03））

## 工单

`.scratch/message-model/issues/`，全部 ready-for-agent，**顺序做**（几乎每张都碰投影层、协议与手机列表）：

| 票 | 内容 | 压谁 |
|---|---|---|
| 01 | spike：实测 Mods 各个门 | 无 |
| 02 | 打通：打开会话时历史按新投影显示（试验开关） | 01 |
| 03 | 实时：Mods 送来的行接在后面 | 02 |
| 04 | 冒字：进行中的块与光标 | 03 |
| 05 | 你说的话的占位 | 04 |
| 06 | 分支、压缩与提示行 | 05 |
| 07 | 翻历史 | 06 |
| 08 | 图片 | 07 |
| 09 | 切换并删除旧路 | 08 |

新路建在旧路旁边（设置里的试验开关），旧路在 09 之前一直是默认、随时可用。

## Problem Statement

从手机用户的视角：

- Claude 回复进行中我又说了一句（steer），手机上这句话一直挂在最底下，Claude 后面针对它的回应反而排在它上面，看起来顺序反了；重新打开会话后，这句话干脆不见了。
- 手机上看到的对话和 Claude Code 终端里看到的不是一回事：改写或回退过的会话，手机上还留着被放弃的那支；同一条回复中间夹着工具结果时，块的先后会乱。
- 每出一种新情况就要在三个地方各补一刀（Mods 挑哪些行报、bridge 每种行一套替换规则、手机自己的占位与去重规则），补丁之间互相假设，一个前提变了（例如 Claude Code 改成 steer 模式）就整片出错。
- Claude 看过的截图、我粘贴的图片，手机上完全看不到。

## Solution

从手机用户的视角：

- 手机上的对话和 Claude Code 终端里的一致：同样的顺序、同样只显示当前分支；我回复中途说的话出现在 Claude 实际接收它的位置，重开会话也还在。
- Claude 边说，字边出现（保留打字效果）；说完的那段与重开会话读到的完全一样。
- 我刚发的话立刻出现；回复中途说的、Claude 还没接收的那句，以灰色「等待中」挂在末尾，被接收后出现在它真正的位置。
- 图片能在对话里看到，滑到才加载。
- 往上翻历史和打开时看到的是同一份内容的延续，不会在翻页处出现重复或错位。

做法上：Mods 与 bridge 只原样搬运会话数据，所有「这行算什么、怎么排、显不显示、怎么合并」的判断集中在 bridge 里新的一层——**投影**；手机只把投影的结果画出来。会话文件是唯一真相源，排序照 Claude Code 自己的读法。

## User Stories

**顺序与真相源**

1. 作为手机用户，我想手机上的对话顺序和 Claude Code 终端里一致，这样不会因为两边不同而困惑。
2. 作为手机用户，我想回复中途说的话出现在 Claude 实际接收它的位置（工具结果之后、Claude 接下来的回应之前），这样一眼看懂 Claude 在回应什么。
3. 作为手机用户，我想重新打开会话后，回复中途说的话依然在原位，这样历史是完整的。
4. 作为手机用户，我想实时看到的内容和重开会话后看到的完全一样，这样我信得过实时显示。
5. 作为手机用户，我想改写或回退后被放弃的那一支不再显示，这样看到的是 Claude 当前真正在用的对话。
6. 作为手机用户，我想同一条回复中间夹着工具结果时，正文、工具卡按实际发生的先后排，这样读得懂过程。
7. 作为手机用户，我想并行跑的几个工具的结果都显示出来，一个都不丢，这样知道每个工具都干了什么。
8. 作为手机用户，我想上下文压缩之后，对话里出现一行「已压缩上下文」，并且压缩前后的内容都接得上，这样知道为什么 Claude 忘了早先的细节（手动 `/compact` 实时出现；自动压缩重开会话才出现——2026-12-02 用户定，Mods 侧没有自动压缩的信号）。
9. 作为手机用户，我想顺序不受时间戳影响，这样不会因为记录的时间误差把消息排错。

**你说的话（用户消息）**

10. 作为手机用户，我想我说的话一律以同样的用户气泡出现，不管它在会话文件里是普通的一行还是插进这一轮的附件，这样不用区分。
11. 作为手机用户，我想在手机上点发送后我的话立刻出现，这样不用等 Mac 那边写盘。
12. 作为手机用户，我想我发的话被 Claude 收下写盘后，原地换成正式的那条、不出两条，这样列表不重复。
13. 作为手机用户，我想用平板和手机同时看同一个会话时，在一台上刚发的话另一台也看得到（发送中），这样两台设备一致。
14. 作为手机用户，我想回复中途说的、Claude 还没接收的那句以灰色「等待中」挂在末尾，这样知道它已发出、正在等 Claude 接收。
15. 作为手机用户，我想那句被 Claude 接收后，从末尾消失、出现在它被插入的位置，这样位置是真实的。
16. 作为手机用户，我想那句如果这一轮结束都没被接收，就作为下一轮开头出现，这样不会凭空消失。
17. 作为手机用户，我想我在 Mac 上撤回了那句（按上键改掉或取消），手机上它在我按上键把它拉回输入框的那一刻消失（改完再发是新的一句），这样不会留下没发出去的话。（01 实测修订，原为「这一轮结束时消失」）
18. 作为手机用户，我想在 Mac 上敲的话和在手机上发的话走同一套显示规则，这样两种来源不会长得不一样。
19. 作为手机用户，我不想后台任务完成通知、hook 注入的内容被当成我说的话显示出来，这样对话里只有真正的对话。

**Claude 的回复**

20. 作为手机用户，我想 Claude 边说，字边在手机上出现，这样不用等一整段说完。
21. 作为手机用户，我想一段话说完后，显示的内容被换成写进会话文件的那一版，不出两遍，这样内容准确、不重复。
22. 作为手机用户，我想网络抖动或 bridge 重启漏掉几个字时，说完那段会被完整版纠正，这样不会永久缺字。
23. 作为手机用户，我想在 Claude 说到一半时打开会话，能看到这一段从开头到现在的全部内容，这样不会只看到后半截。
24. 作为手机用户，我想「思考中」、正在跑的工具卡照现在的样子出现与结束，这样实时反馈不倒退。
25. 作为手机用户，我想工具结果回来后填进对应的那张工具卡，而不是另起一行，这样工具调用和结果在一起。
26. 作为手机用户，我想子代理只显示一张子任务卡和它交回来的报告，不把它内部每一步插进主对话，这样主对话不被冲散。
27. 作为手机用户，我想被打断、API 出错时对话里有一行提示，这样知道这一轮为什么停了。
28. 作为手机用户，我想打字光标始终跟着 Claude 正在写的地方，不跑到我的话下面，这样不会误以为顺序反了。

**图片**

29. 作为手机用户，我想看到 Claude 看过的截图，这样知道它依据的是什么。
30. 作为手机用户，我想看到我自己粘贴给 Claude 的图片，这样对话是完整的。
31. 作为手机用户，我想图片滑到时才加载，这样打开长会话不会很慢、不费流量。
32. 作为手机用户，我想图片还没加载好时有一个占位框，这样列表不跳。

**打开与翻历史**

33. 作为手机用户，我想打开会话和现在一样快，这样体验不倒退。
34. 作为手机用户，我想往上翻历史时，接上的内容和打开时看到的是同一份对话的延续，翻页处不重复、不错位。
35. 作为手机用户，我想重开会话或断线重连后，列表直接是正确的样子，不需要手动刷新。
36. 作为手机用户，我想改写或回退后重开会话，看到的是当前分支，这样和终端一致。

**维护者**

37. 作为维护者，我想所有会话数据的判断与转换只在投影一处，这样 Claude Code 的格式再变时只改一处。
38. 作为维护者，我想 Mods 只原样转发它看得到的行与流式片段，不做挑选，这样 Mods 不再随功能频繁改动。
39. 作为维护者，我想投影能用真实会话夹具测试，并且「一次性读文件」与「逐条喂事件」的结果被测试钉成一致，这样实时与重开永远不会分叉。
40. 作为维护者，我想手机只执行「整串 + 四种操作」，不含任何会话语义，这样手机端的 bug 面最小、iOS 以后跟进也简单。
41. 作为维护者，我想旧的逐类行替换规则、手机端的占位替换与临时块去重、跨页合并兜底都被删掉，这样不留两套逻辑。
42. 作为 Mac 用户，我想重构后 bridge 依然没有定时器、不额外反复读文件，这样不增加 CPU 和磁盘负担。
43. 作为 iOS 用户，我想协议改动后 app 仍能编译运行，这样不会崩（新显示只做 Android）。

## Implementation Decisions

**分层（用户拍板）**

- Mods：不做语义判断，原样转发它看得到的会话行与流式片段。只允许运输层的机械处理：超大内容截断或省略（图片、整文件类附带字段），并在转发内容里标明「截断 / 省略过」。现在 Mods 里的语义过滤（例如子代理请求不报、只报配得上的用户行）全部移到投影层。
- bridge 其余部分（hc、gRPC、Mods 接收、会话文件读取）：只搬运。
- **投影层**（新模块，深模块，纯函数为核心）：输入 = 会话行序列 + 进行中的块 + 待落盘的发送；输出 = 手机要画的那串内容（每条带稳定编号与「怎么画」的完整描述）及其变化。所有排序、分支选择、显示过滤、草稿换定稿、占位、光标位置都在这里。
- 手机：只执行整串与四种操作并照描述画；本地只在发送请求返回前临时显示自己刚发的那句。

**排序（照 Claude Code 的读法）**

- 当前分支：从最新的叶子顺着 `parentUuid` 往上走；补回挂在链上节点下的兄弟行（并行 / 流式工具结果、hook 行等，显示与否另由显示规则决定）；被放弃的分支不进结果；压缩边界经 `logicalParentUuid` 接到压缩前的内容。
- 顺序 = 行在会话文件里的先后。时间戳只用于显示（实测存在大量倒退）。
- 块原位：一行里的各块在该行的位置；同一 `message.id` 的多行不合并到首次出现处，只在显示上把相邻的 AI 块成组（中间隔了工具结果就分组）。
- 去重：同一 `uuid` 只出现一次（文件与 Mods 在交界处重叠时）；插入的排队附件若存在 `uuid` 等于其 `source_uuid` 的用户行，以用户行为准。

**显示规则**

| 会话里的内容 | 显示 |
|---|---|
| 用户消息（普通用户行；插入这一轮的排队附件：命令模式为 prompt、来源是人） | 用户气泡，正文取附件里的原文（不取包给模型的包装文本） |
| AI 正文、思考、工具调用与结果 | 照现在的样式（工具簇、思考块、REPL 合成行出卡规则不变） |
| 子代理 | 只显示子任务卡及其报告；侧链不进主列表 |
| 任务通知、hook 注入、环境信息等其它附件 | 主列表不显示 |
| 压缩边界 | 一行「已压缩上下文」 |
| 打断、API 出错 | 一行提示 |
| 图片（用户消息或工具结果里的） | 图片引用 + 占位框，按需加载 |

**实时（Mods 接管之后）**

- 打开会话：读一次整个会话文件，算出整份投影并留在内存直到会话关掉；之后只靠 Mods 送来的行接在后面（到达顺序 = 写盘顺序），不再读文件、不加定时器。
- Mods 送两类东西：会话行（定稿）与流式片段（草稿）。草稿以进行中的块挂在列表末尾、实时冒字；对应的行到达时由定稿取代草稿（配对沿用现有规则：哪次请求的第几块、工具调用号）。打开时 bridge 补发正在说的那段到目前为止的全文。
- Mods 看不到的行（被内置安全插件越过的门：附件中的 hook 与其它类、压缩）：压缩发生时由 bridge 去会话文件尾部补读新增的行。信号（01 实测，见「实施记录」）：手动 `/compact` 有——command 门在压缩完成那一刻送来 `<command-name>/compact</command-name>` 那一行；**自动压缩没有任何 Mods 信号**，它的「已压缩上下文」提示行只在重开会话时出现（与分支切换同一待遇）。
- 实时到达的行没有 `parentUuid`：按到达顺序接上；改写 / 回退造成的分支切换只在重开会话时体现。
- Mods 订阅的门扩成：response、tool-result、prompt、delivery（插入的排队附件走这里）、queue（入队）、command、notice，用**一个** `session.append` 钩子的数组门 `{ door: [...] }` 订（01 实测不出「hook 被跳过」）；不订会被越过的 attachment / hook-context / compaction，**也不订 `session.compact` 事件**（同样被越过，订了会在会话里多出「its session.compact hook was skipped」提示行）。

**待落盘的用户消息（发送占位与等待中）**

- 手机发送：bridge 记下「待落盘的发送」，投影层出占位（发送中），多设备一致；该句的用户消息落盘（普通用户行或插入的排队附件）后按原文对上并取代占位，同文多句按先后一一对应。
- 回复中途说的（入队信号：带本轮标识 `turnId` 的 `prompt.submit`，紧跟着一条同文的 queue 门事件）：末尾出灰色「等待中」占位；插入（delivery 门、来源 `composer` 的 `queued_command` 附件行到达，渲染文本里含这句原文）或转成下一轮（这一轮结束后 prompt 门同文的用户行到达）后由正式气泡取代；**撤回有信号**（01 实测，修订原「撤回没有信号、这一轮结束就去掉」）：在 Mac 上按上键把它拉回输入框时，queue 门再报一次同文（文件里是 `queue-operation popAll`），此时它还没被插入 → 立刻去掉占位。这一轮结束时**不**去掉占位：转成下一轮的那一行在 `turn.complete` 之后约 30 毫秒才到。

**协议（`bridge.v1`，改 proto → 重新生成 → 三端同一个提交）**

- 打开会话：一次整串（每条 = 稳定编号 + 完整的显示描述）。
- 之后四种操作：历史追加一条；历史按编号改一条（工具结果回填等）；进行中接字（往某条进行中的块接文本）；进行中整段重设（草稿被定稿取代、占位被换掉时）。没有插到中间、删历史——分支切换只在重开时体现，重开 = 重发整串。
- 光标：投影层给出「是否在回复」与光标锚定的条目，手机不再自行推断。
- 翻页：给定当前最上面那条的编号，返回它之前的 50 条（纯函数，取自内存中的整份投影）。
- 图片：列表里只有引用（哪一行、第几张、大小、格式）；新增按引用取图的请求，bridge 从会话文件读出发送。
- 旧的追加 / 覆盖 / 进行中块事件与 history 游标在新协议落地后删除；`LiveBlockStarted.queued` 已废弃（编号 5 保留）。iOS 跟着改到能编译，界面不跟。

**删除的旧逻辑**

- bridge：按行类别各自转换的归一化、实时会话台里逐类行的落盘取代规则、倒读翻页器与不透明游标。
- Android：消息列表的追加 / 覆盖归并、占位按文字替换、临时块去重、光标推断、跨页合并兜底（含 history-keep-view 分支带进来的那部分）。交互层（滑到顶自动加载、视口保持、加载提示）保留。
- Mods：语义过滤。

**第一张票是 spike**（2026-12-02 已做，结论见文末「实施记录」）：插入的排队附件是否每次都走 delivery 门、事件里有哪些字段（`uuid` 是否与文件行一致、正文形态）；数组 matcher 能否一次订多个门且不出「hook 被跳过」提示；入队与插入能否对上；压缩发生时 Mods 侧有什么可用信号。

## Testing Decisions

好的测试只断言外部行为：从缝的一头喂输入，在另一头看输出；不断言内部调用与数据结构。每条新测试做变异验证（把被守的行为改坏，测试必须变红）。投影层的内部函数不单独测。

1. **主缝：bridge 打开会话流端到端**（先例：Mods 实时通道测试世界——喂会话文件夹具与假的 Mods 上报，用真实 gRPC 客户端看收到什么；回环契约测试）。覆盖：当前分支与被放弃分支、兄弟工具结果补回、压缩衔接与补读、块原位与成组、插入的排队附件在原位、去重、显示规则全表、草稿换定稿与打开时补发、发送占位与等待中占位的出现 / 取代 / 撤回、光标锚定、翻页取更早 50 条、图片引用与按引用取图。夹具用本机真实会话的形状、内容虚构，放现有测试夹具目录，缺件大声死。
2. **一致性性质测试（同一条缝）**：同一段会话，「打开时一次性读文件」与「从空开始逐条喂 Mods 事件」最终得到的整串完全相同。例外（01 实测）：自动压缩的「已压缩上下文」行 Mods 看不到，含自动压缩的夹具只比对其余部分；工具结果预览两条路取自同一份截断规则（见实施记录「工具结果」）。
3. **手机：应用整串与四种操作**（先例：ChatStore 的实时事件归约测试）：喂整串与操作序列，看最终列表；外加截图基线（先例：Roborazzi 标准件预览）覆盖新显示——已压缩提示、打断 / 出错提示、等待中占位、图片占位与加载后。
4. 真机眼验（留用户）：steer 场景（回复中途说话 → 等待中 → 原位出现 → 重开仍在）、改写后重开、图片、翻历史、长会话打开速度。

## Out of Scope

- 查看子代理内部步骤、查看 hook 注入内容（以后单独做，例如点开子任务卡）。
- 实时体现分支切换（只在重开时体现）。
- iOS 的任何界面改动（只保证编译）；小部件。
- 演示模式（parity-1-discover 02，排在最后）。
- 图片的编辑、保存、全屏手势之外的交互。
- Mods 能力之外的信号的实时显示：自动压缩的「已压缩上下文」行（01 实测没有信号，重开才出现）。

## Further Notes

- 调研依据：Claude Code 2.1.333 二进制内嵌代码（会话加载 = 从叶子顺 `parentUuid` 走链；附件是消息、queue-operation 被忽略；插入的排队附件与普通用户消息同组件渲染、不带排队标；远程客户端过滤规则；内置更新日志修过「重开后排队消息顺序颠倒」）；本机 15 个会话 73,659 行实测；开源客户端以 Heeler 为最佳参考（照 Claude Code 读法选分支、补兄弟、按字节偏移排），herdrchat 修过同一个 bug（#77）。
- GLOSSARY 已随 grill 更新：「排队」（steer 模式下回复中途就被插入）、「用户消息」、「投影」。「落盘取代」「实时会话台」「进行中的块」等条目在本线落地后按新实现复核。
- 风险：Claude Code 会话格式与 Mods 门的划分是外部行为，可能随版本变；投影层集中处理正是为此，夹具应注明采样的 Claude Code 版本。
- 今天已撤回的排队光标 / 小标补丁（merge `7942fe3`）不要带回来；history-keep-view 分支正在另一个 tab 收尾合回 main，其数据层兜底在本线删除。

## 实施记录

### 09 切换并删除旧路（2026-12-03）

新路成为唯一的路，详见票 09「实施记录」。要点：

- 协议删掉 `Open` / `History` 与旧事件（ChatEvent 一族、ChatMessage、Role、HistoryRequest / Reply），`OpenProjected` / `HistoryProjected` / `ImageProjected` 名字不变。
- bridge 删掉旧归一化、倒读翻页器、旧块状态机；`LiveSessions` 只搬运（`landedTools` 与「是不是你说的话」的判断收进 `ProjectedLiveArea`）。
- Mods 0.11.0 不再挑内容：子代理的片段 / 工具 / 输入与 `/` 开头的输入照报、带 `agentId`，由投影层过滤（用户确认在本票做完）。
- Android 删开关与旧路分支；本地占位与投影层同文「发送中」块的去重保留但只在发送请求返回前（`Sending`）生效——那一两秒投影层的块可能先到，删了会出两个气泡。
- 打开时还对不上会话（进程文件没写出来）的流按终端挂着等，对上时以 `session_switched` 结束（旧路有的行为，删旧路时补回）。
- 05 说的「`queued / absorbed` 与 `PendingUserMessages` 的先后判断可合一」没做：前者是整读时插入条目取原文、后者是实时占位的先后，一致性性质测试钉着两边各自的读法，合一的收益只是少几十行，留着。

**核对：没有定时器、不反复读文件。** 会话路径上读文件只在打开时一次（`readProjectionRead`）与手动压缩后的有限次补读尾部；翻页取常驻投影、取图按偏移读一行。仍在跑的定时器都不在消息链路上：hc 心跳、审批挂起期间看 tool_result 与离开 blocked 的宽限。

**长会话打开耗时与内存（2026-12-03 实测，本机最大的几个会话文件，release 构建，读 + 投影 + 取最后 50 条）**

| 文件 | 行数 | 条目 | 耗时 | 进程常驻内存 |
|---|---|---|---|---|
| 208 MB | 32,703 | 4,156 | 5.2–6.7 秒 | 40 → 72–78 MB（峰值 79 MB） |
| 113 MB | 17,987 | 1,673 | 2.7–3.4 秒 | 峰值内未再涨 |
| 70 MB | — | 987 | 0.74 秒 | 同上 |

约 30 MB/秒，时间花在逐行解析 JSON（大行是工具输出与图片），不是磁盘。读在 actor 外，发送、打断、别的流不被挡；
打开超大会话时手机上转圈几秒。要再快，方向是解析前按字节跳过不显示的大行，另开票。

### 05 你说的话的占位（2026-12-03）

占位在投影层进行中区域里（`ProjectedLiveArea.pending`，值类型 `PendingUserMessages`，`ProjectedPlaceholders.swift`），协议上是 `ProjectedLiveBlock.user`，
出现 / 变化 / 撤掉一律走 `live_reset`。详见票 05 Comments。后续票要知道的：

- 新路输入多了 `phoneSent` / `phoneSendFailed`（`HcChatSource.send` → `LiveSessions.recordSend`，只记在开着新路流的状态上）与 `promptSubmitted`（Mods 0.7.0 的 `prompt` 上报带 `queued`）。
- 每一行 Mods 转发的行现在都交进行中区域（queue / delivery / prompt 门配占位）。
- 09 删旧路时：`TranscriptProjection` 的 `queued / absorbed`（插入条目取原文）与 `PendingUserMessages` 的先后判断可合一；Mods 的 `prompt` 上报只剩 `queued` 有新路用。
- bridge 中途重启不重放等待中的那句（Mods hello 里排队输入的状态不可靠），见票 05「有意的决定」。

### 04 冒字：进行中的块与光标（2026-12-03，ff `7b560c0`）

进行中区域收进投影层的值类型 `ProjectedLiveArea`，`TranscriptProjection.apply(_ input:)` 是新路统一入口；`liveSnapshot` = 可见块 + 光标，
`takeLiveChange()` 与上次做差决定发 `live_delta`（纯接字）还是 `live_reset`。首条整串自带 `live`（打开即补发全文）。详见票 04 Comments。后续票要知道的：

- 新路的输入是 `ProjectedInput`（row / delta / tool / hello / turnDone / terminalGone），实时会话台只搬运；`LiveSessions` 每份状态另留
  `projectedLive` 快照给后来打开的流补发。
- `ModsRow.step` 只在主会话非合成 response 门行上有值（Mods 0.6.0 带的），投影层按「哪次请求的第几块」撤掉被落盘行取代的进行中的块；
  工具卡按调用号；`projectedLandedTools` 挡住先落盘后到的 `tool.call`。
- 光标锚定 `ProjectedCursor`：`replying` + `entry_id` / `live_block_id` / `standalone` / 不设（思考块、工具卡自带微光）。手机只做编号 → 渲染项的对应。
- **进行中的状态机是旧路 `LiveSessions` 的同形副本**（两路并存到 09）。09 删旧路时 `Block` / `alignBlocks` / `finishTurn` / `land` 整片删，
  `ProjectedLiveArea` 成为唯一一份；Standards 轴留下的去重意见（同一 row 两套入口、`landedTools` 外挂、`ProjectedLiveBlockValue` 命名）一并在 09 收。
- 05 的「等待中」占位：`liveSnapshot` 目前只出正文 / 思考 / 工具卡（`userInput` 在 `visibleBlocks` 里是 nil），占位从 `queued` 出时要在这里加一种块。

### 03 实时：Mods 送来的行接在后面（2026-12-02）

Mods 0.5.0 一个数组门钩子原样转发行（`row` 上报）→ 实时会话台交给开着 `OpenProjected` 的流 → 每条流一份常驻的整投影（`ProjectedFeed`）
apply、发 `appended` / `updated`。详见票 03 Comments。后续票要知道的：

- 实时一侧的入口是 `TranscriptProjection.apply(mods:)`：按门把请求形态还原成文件行、再走同一个 `apply`；queue / delivery 两门的配对状态
  （`queued` / `absorbed`）也在投影值里——05 的「等待中」占位从 `queued` 出即可。
- 整串变化只有「末尾加一条」「按编号改一条」（`takeChanges()`）；04 的进行中的块（接字 / 整段重设）另加事件。
- 工具结果预览两边都只取 `content`（不是票面写的 `tool.call` 返回值 / `toolUseResult`），见票 03「有意的决定」。
- 为两条路一致改了 02 的两条规则：调用号没出现过的工具结果不断组；caveat 与打断标记不算用户消息（06 把打断变提示行时从这里接）。
- 一致性性质测试的 Mods 一侧由 `ModsDoorSimulator`（`ProjectionConsistencyTests.swift`）按 01 的「门与文件行的对应」生成；新夹具加进
  `fixtures` 即受约束。
- 终端换会话时 OpenProjected 流以 `UNAVAILABLE`（`session_switched`）结束、手机重开；整份投影随流放掉。07 翻页从 `ProjectedFeed` 手上的投影取。

### 02 打通：打开会话时历史按新投影显示（2026-12-02，merge `f725df2`）

投影层 `Projection.swift`（`TranscriptProjection`，逐行 apply 的纯值类型）+ 新 RPC `OpenProjected`（首条整串 `ProjectedList`，之后只有确认卡事件）+ Android 设置「新消息模型（试验）」。详见票 02 Comments。后续票要知道的：

- 整串条目编号 = 第一行 uuid；AI 条目由「相邻 AI 块」组成，用户消息或带 tool_result 的行断开——实时一侧（03）照同一规则 apply 即可。
- 本票整份投影算完即放；**03 要让它跟着流留在内存**（实时接着 apply），07 从里面取更早的。
- 去重是「先到者占位」（用户行与附件的 source_uuid 共用一张表），见票面「有意的决定」。
- 工具结果预览只读 `content`（与 Mods 事件同源）；没有 uuid 的行不认。
- 一致性性质测试骨架 `ProjectionConsistencyTests` 目前只有读文件一侧（逐行长出只追加 / 按编号改），03 补逐条喂 Mods 事件的一侧。

### 01 spike：实测 Mods 各个门（2026-12-02）

环境：Claude Code 2.1.333、hc 0.1.23、用户本机设置原样生效（Opus 5.5、Code Mode 开、vim 编辑模式、bypassPermissions、内置 `cc-plugin-sec-default` 与 claude-mem 在加载）。做法沿用 mods-live-channel 票 00 的实验台（`scripts/mods-spike/spike.py` 的 `Rig`：真实 hc 终端里的 claude + 探测 Mods + 本机接收端 + 会话文件逐行监视，全部按到达时刻记一条时间线），在一次性分支上加了一个可逐步驱动的场景与一个探测 Mods 变体（单个 `session.append` 钩子用数组门订七门、每条带块级体积摘要；不报流式片段）。两个测试会话：A 只订七门，跑了插话被插入 / 插话被撤回 / 插话转下一轮 / 工具与图片 / 粘贴图片 / 手动 `/compact` 六段；B 是对照组，数组门里多加 attachment / hook-context / compaction，并用 `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=4` 逼出两次自动压缩。实验会话、终端、图片按会话号清理完毕（`~/.claude/history.jsonl` 留 19 行测试提示，同票 00 的理由不动）；实验分支与 worktree 已删，原始时间线没入库。

**结论一览**

| 项 | 结论 | 对规格 / 票的影响 |
|---|---|---|
| 插入的排队附件走 delivery 门 | **成立**：两次插话各一条 delivery 事件，`uuid` 与文件行相同 | 无 |
| delivery 事件的字段与正文 | **与规格设想不同**：事件只有 `message{type:"attachment", name:"queued_command", role, content}` + `door/origin/uuid`；`content` 是包给模型的渲染文本，**不带原文 `attachment.prompt`、`source_uuid`、`commandMode`** | 改 03 / 05：实时一侧的气泡正文取等待中占位的原文（入队文本，与文件 `attachment.prompt` 逐字相同）；人说的话靠 `origin.kind == "composer"` 认（任务通知是 `unclassified`） |
| 数组门不出「hook 被跳过」 | **成立**：A 整个会话 141 条上报，会话文件里一次「herdr-spike-probe: its session.append hook was skipped」都没有；对照组 B 把越过的门放进数组后立刻出现 7 次 | 无；03 照此订 |
| 入队与插入对上 / 撤回有无信号 | **对得上；撤回有信号（推翻原规格）**：见下 | 改规格「待落盘的用户消息」与 05 |
| 压缩时的信号 | **手动有、自动没有**：见下 | 改规格「实时」与 06；自动压缩的提示行降级为「重开才出现」 |
| 工具结果、图片的形态体积 | 见下；Code Mode 下真结果不在 `session.append` 里 | 改 03 / 08 |

**用户消息与排队（A 会话）**

- 回复中途说一句：`prompt.submit`（带 `turnId`）→ +150 毫秒 queue 门事件（`origin.kind:"engine"`，正文 = 原文，`uuid` 不在文件里，文件此刻写 `queue-operation enqueue`）→ 被插入时 delivery 门事件（`queued_command`，`origin.kind:"composer"`）→ +20 毫秒 queue 门**再报一次同文**（文件是 `queue-operation remove`，`reason: absorbed_mid_turn`）。Code Mode 下模型频繁 Poll，插入发生得很快：两次都在入队后约 0.8 秒。
- **撤回**（纯文本长回复中途说一句，在 Mac 上按上键拉回输入框，再清掉）：按键那一刻 queue 门再报一次同文，文件写 `queue-operation popAll`；之后没有 delivery、没有用户行。queue 门事件**不带操作类型**（入队、吸收后的移除、撤回长得一样），只能按先后区分：同一句第一次 = 入队；还在等待中又来一次 = 撤回；插入之后再来 = 吸收后的移除，忽略。
- **转成下一轮**（纯文本长回复、不调工具，插话一直没被插入）：文件写 `queue-operation dequeue`（不带正文），**没有 queue 门事件**；`turn.complete` 之后约 30 毫秒 prompt 门来一条同文的普通用户行（文件里带 `promptSource:"queued"`），没有新的 `prompt.submit`。
- queue 门同样报引擎自己的排队：任务通知（含 Mods「被跳过」提示的 `<task-notification>`）、Code Mode 的 `<event kind="repl-status|repl-eval">`——一律 `origin.kind:"engine"`。任务通知被插入时走 delivery 门，`origin.kind:"unclassified"`，文件里 `commandMode:"task-notification"`、`isMeta:true`。
- 正文原样：从一个 hc 终端里 `hc send` 过去的文字会被包成 `<hc from="t…">…</hc>`，这层包装在 `prompt.submit`、queue 门、`attachment.prompt`、用户行里一模一样（包着的 `/compact` 也因此不被当成命令）。bridge 不在 hc 终端里发送，是否带包装没测；配对只认「完全相同的文本」即可，不依赖有没有包装。

**门与文件行的对应（A 会话，141 条 `session.append`）**

| 门 | 文件里那一行 | 条数 |
|---|---|---|
| prompt | `user`（普通用户行，含粘贴的图） | 9 |
| response | `assistant`（含 `origin.model == "<synthetic>"` 的 REPL 合成行） | 41 |
| tool-result | `user`（tool_result）；另有 3 条是 Code Mode 的 `script_…` 结果，文件里记成 `attachment/poll_events` | 28 + 3 |
| delivery | `attachment/queued_command`（4）、`attachment/poll_events`（8，正文为空） | 12 |
| notice | `system`：`informational` / `stop_hook_summary` / `turn_duration` | 21 |
| command | `user`：`<local-command-caveat>` 与 `<command-name>/compact</command-name>` | 2 |
| queue | 不在文件里（25 条） | 25 |

除 queue 门外，每条上报的 `uuid` 都在文件里找得到；正文逐块与文件相同（78 / 80，差的 2 条是探测 Mods 自己把图片截到 2 万字）。Mods 看不到的行：`attachment` 的 hook_success / hook_additional_context / environment / skill_listing / file / date… 各类、`[Image: source: …]` 那条 isMeta 用户行、`compact_boundary`、压缩摘要用户行、`/compact` 的 `<local-command-stdout>Compacted…` 用户行——全部是规格显示规则里本来就不显示的，或是压缩相关。

**压缩**

- **手动 `/compact`**（A）：执行的 24 秒里 Mods 什么也收不到；压缩完成时 command 门连来两行 `<local-command-caveat>…` 与 `<command-name>/compact</command-name>`（`origin.kind:"unclassified"`），时刻与文件里 `compact_boundary` 行的时间戳相差约 20 毫秒。文件此后依次是：边界行（`parentUuid: null`、`logicalParentUuid` = 压缩前最后一行、`compactMetadata{trigger:"manual", preservedSegment{headUuid, anchorUuid, tailUuid}, preservedMessages}`）→ 摘要行（`isCompactSummary`）→ 两行命令 → `Compacted` 回显 → 十几条附件。
- **自动压缩**（B，两次，`trigger:"auto"`）：发生在一轮的 `turn.start` 与第一个 `turn.step` 之间（那一轮的空档 12.9 秒），七个门上**一条相关的事件都没有**；这一轮的用户行在文件里排在边界行**之前**，经 `logicalParentUuid` 才接得上。`session.measure` 在压缩后报了一次，但上下文 token 数没降（压得太低，摘要与重新注入的附件差不多大），不能当信号。
- 订 `session.compact` 事件无用：它同样被 `cc-plugin-sec-default` 越过，每次都在会话里留一行「its session.compact hook was skipped」（系统行 + 一条排队的任务通知）。**Mods 不订它。**
- 推论（写进 06）：手动压缩以 command 门的 `/compact` 那一行为信号，bridge 等文件写出后去尾部补读；自动压缩没有实时信号，「已压缩上下文」提示行只在重开时出现。与 User Story 8 的「对话里出现一行」只部分相符（自动压缩要重开才看到）——**2026-12-02 用户确认接受**，不为此在一轮结束时补读文件。

**工具结果与图片**

- 用户环境是 Code Mode：模型调的是 `REPL` / `Poll`。`REPL` 的 tool_result 只有 `(dispatched #N)`；脚本里真正的每次调用由引擎补一对合成行（`tool_use` 号 `repl_…`，`origin.model == "<synthetic>"`），**成功时合成 tool_result 的 `content` 是空串——事件和文件里都是**，真结果只在文件行的 `toolUseResult` 里，事件里没有；失败时 `content` 是错误全文、`is_error: true`（例：`Exit code 1\nls: …: No such file or directory`，68 字）。`tool.call` 钩子 `next(e)` 的返回值里有完整结果（Bash 的 stdout、Read 的文件内容）。
- 文字体积：Poll 的 tool_result 正文 0.3–1 KB；`seq 1 300000` 的大输出被引擎落到 `<会话号>/tool-results/*.txt`，模型再分 18 次 Read 读回——事件里没有这份大输出。
- **图片（工具看的）**：Read 一张 375 KB 的 PNG（600×400）→ 图片出现在 **Poll 的 tool_result** 里：`content: [{type:"text"}, {type:"image", source:{type:"base64", media_type:"image/png", data}}]`，`data` 499,532 字，整条事件 500,563 字；Read 的合成 tool_result 是空串。文件那一行相同，另带 `toolUseResult.media`。
- **图片（你粘贴的）**：剪贴板粘贴 + 一句话 → prompt 门的用户行 `content: [{type:"text", text:"[Image #1]…"}, {type:"image", source:{base64, image/png}}]`，`data` 571,576 字（重新编码过），整条事件 571,887 字；`prompt.submit` 只带 `attachments:[{type:"image", mediaType, filename:"Pasted image", id}]`，不带数据。文件那一行相同，外加一条 `isMeta` 的 `[Image: source: <临时路径>]` 用户行（Mods 看不到，本来也不显示）。
- 推论：图片在两种位置——用户行的顶层块、tool_result 里的内层块；引用要能写成「行 `uuid` + 块下标（+ tool_result 内层下标）」，两边 `uuid` 相同，按引用取图从文件读即可。Mods 的机械处理：图片块的 `data` 一律省略并标明（留 `media_type` 与原长度），文字照旧截断。

**顺带发现**

- 用户环境里 claude-mem 自己的 `classic.SessionStart` 与 `session.append` 钩子也被越过，每个会话开头都有两条「claude-mem: its … hook was skipped」系统行 + 两条任务通知（排队后被插入）——是会话里真实存在的行，显示规则照「任务通知、系统提示不显示」处理即可。
- `session.append` 的 `next(e)` 结果（「已留下」的那一行）不带 `door` 与 `origin`，要用就在调用 `next` 之前取。
