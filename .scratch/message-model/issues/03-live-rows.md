# 03: 实时：Mods 送来的行接在后面

**What to build:** 新路下不用重开：Claude 写进会话文件的每一行，经 Mods 原样转发后实时出现在手机上；回复中途说的话在 Claude 插入它的位置出现；工具结果填回对应的工具卡。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 02

**Touches:** Mods（扩订门、去掉语义过滤、原样转发行与机械截断）；bridge 的 Mods 接收；投影层（追加与按编号修改）；协议（历史追加、历史改一条）；手机执行这两种操作

**Status:** 实施完成、已合并部署，待真机验收（2026-12-02）

- [x] Mods 用一个 `session.append` 钩子的数组门订 prompt / response / tool-result / delivery / queue / command / notice（01 实测不出「hook 被跳过」），原样转发行（`door`、`origin`、`uuid` 一起带上）；不订 `session.compact`（被越过，订了会在会话里留提示行）；语义过滤（子代理请求不报、只报配得上的用户行等）移到投影层；机械处理：图片块的 `data` 一律省略并标明（留 `media_type` 与原长度），文字超长截断并标明
- [x] 投影层按到达顺序把行接上，同一 `uuid` 去重（打开时正在写的交界处）；子代理的行不进主列表
- [x] 协议新增「历史追加一条」「历史按编号改一条」；手机只照着改
- [x] 插入的排队附件实时出现在原位（工具结果之后、Claude 接下来的回应之前）。delivery 事件只有渲染文本（`<system-reminder>The user sent a new message while you were working:\n<原文>…`），不带 `attachment.prompt`：人说的话按 `origin.kind == "composer"` 认，正文取与之配对的入队原文（queue 门 / `prompt.submit` 的文本，与文件 `attachment.prompt` 逐字相同），保证实时与重开一致；任务通知（`origin.kind == "unclassified"`）不显示
- [x] 工具结果（01 实测）：Code Mode 下 REPL 合成行的 tool_result 成功时 `content` 为空串（文件里也是），真结果只在文件的 `toolUseResult` 与 `tool.call` 的返回值里。两条路的结果预览必须取自同一来源、同一截断规则：实时由 Mods 转发 `tool.call` 的返回值（按调用号、机械截断），重开从 `toolUseResult` 按同一规则截；做不到一致就两边都只显示空结果
- [x] 一致性性质测试转绿：同一段会话「一次性读文件」与「从空开始逐条喂 Mods 事件」得到的整串完全相同（喂的事件只含 Mods 看得到的行——夹具按 01 的「门与文件行的对应」表生成；自动压缩的提示行是已知例外）
- [x] 旧路不受影响；全量测试全绿
## Comments

### 实施记录（2026-12-02，feature/mm-03-live-rows）

**做了什么**

- Mods 0.5.0（`mods/herdr-chat-bridge/hooks/register.js`）：三个按门订的 `session.append` 钩子合成**一个**数组门钩子，订七个门；
  每行先发 `row` 上报（`door` / `origin` / `uuid` / `agentId` 原样，`message` 只做机械处理：图片 base64 的 `data` 省略、留
  `media_type` + `omitted` + 原长度；字符串超过 65536 字截断、不劈代理对；处理过的位置列进 `clipped`），再按门走旧路的
  `append`（旧路一行未改，09 删）。不挑行：子代理的行也报。检查脚本 `scripts/mods-spike/row-reports-check.mjs`（node，手动跑，
  同 `tool-reports-check.mjs` 的先例；后者改成按门触发时把 `door` 写进事件）。
- 协议：`ProjectedEvent` 加 `appended = 4`（历史追加一条；客户端已有同编号按改处理）、`updated = 5`（历史按编号改一条；没有就忽略）。
- bridge：`ModsReport.Event.row(ModsRow)`；实时会话台把行原样交给 `OpenProjected` 流的订阅（`subscribeRows`），每份状态留最近
  128 行 / 1 MiB、订阅时先补给它；旧 Open 流不看行。`ProjectedFeed`（每条流一份、跟着流留在内存）：先订阅、再读文件，期间到的行
  攒着并入首条整串；之后每行 apply、发 `takeChanges()` 的变化。终端换会话 → 流以 `UNAVAILABLE`（`session_switched`）结束。
- 投影层 `TranscriptProjection.apply(mods:)`：按门把请求形态还原成文件行再走同一个 `apply`（门与文件行的对应照 01）；queue 门
  同一句第一次 = 入队、还在等又来 = 撤回、插入之后再来 = 吸收后的移除；prompt 门来了同文的用户行 = 转成下一轮（从入队里去掉）；
  delivery 门只认 `queued_command` + `origin.kind == composer`，正文取渲染文本里含着的入队原文（几句都含着时取最长的）。
  `takeChanges()` 交出「末尾新条目 / 被改过的旧条目」。
- Android：`BridgeEvent.ProjectedAppended` / `ProjectedUpdated`；ChatStore 照做（追加排在自己刚发、还没回执的那句前面——它仍留在最底下）。
  iOS 未改，只验编译。

**有意的决定 / 与票面的出入**

- **工具结果预览两条路都只取 `tool_result.content`**（票面：实时转发 `tool.call` 返回值、重开从 `toolUseResult` 截，「做不到一致就两边都空」）。
  `tool.call` 返回值与 `toolUseResult` 的形状按工具各异、能否逐字对上没有实测，冒险做成不一致比不做更糟；`content` 两边同源、同一 500 字截断，
  一致性测试钉得住。效果：Code Mode 下成功的合成结果两边都空、失败的两边都是错误全文；不经 REPL 的环境两边都是真结果。显示真结果留给
  HANDOFF 里「工具调用详情」那张票。
- **为了两条路一致，改了 02 文件一侧的两条规则**：① 工具结果行只有对得上出现过的调用号才断开成组（Code Mode 的 `script_…` 结果在文件里是
  附件、在 Mods 那边是工具结果行）；② 剥过标签后以 `<local-command-caveat>` 开头、或是打断标记 `[Request interrupted by user…]` 的用户行
  不算用户消息（文件里 caveat 是 isMeta，Mods 的 command 门不带 isMeta）。02 的主缝测试照旧全绿。
- **配对用「渲染文本含着原文」而不是全等**（spec 01 记录说配对只认完全相同的文本——那是指入队原文与文件 `attachment.prompt` 相同；delivery
  事件只有渲染文本，全等无从比）。渲染格式没有逐字实测，不去抠；含着几句时取最长的（「好」/「好的」，评审 Spec 轴提出，已加测试）。
- **对不上入队原文的插话（bridge 中途重启漏了入队、或入队那条被挤出最近 128 行）实时不出**，重开才看到；不拿渲染文本凑。
- **同一句的附件 `source_uuid` 去重只在文件一侧有**：delivery 事件不带 `source_uuid`；本机实测这种重复 3 次（research C），实时一侧可能出两条、重开即正。
- **Mods 不知道手机开没开试验开关**，所以不论开关都转发行；bridge 每份状态多留最近 128 行 / 1 MiB。
- 时间戳：实时一侧条目取 Mods 的钟（上报的 `t`），文件一侧取行的 `timestamp`，只用于显示；一致性比对不比它。
- 超过 65536 字被截的正文：实时显示截断版、重开显示全文（一致性的已知例外）。

**测试**（每条新测试做过变异验证：bridge 21 个、Mods 7 个、Android 7 个，全部变红；有一个变异「转成下一轮不从入队里去掉」一致性测试杀不掉，由 `steerThatBecameTheNextTurnIsNotPairedAgain` 杀）

- 主缝 `ProjectedLiveTests`（Mods `row` 上报 → 实时会话台 → 进程内 bridge → 真实 gRPC 客户端的 OpenProjected 流）：新回复追加；同一段回复长出的块与
  工具结果按编号改；文件里已有的行不重复；文件还没写出的行在首条整串里；插话在原位、正文是入队原文、吸收后的移除无影响；撤回的不配、来源不是人的不显示；
  同一句插话两次；转成下一轮后再插同一句；「好」/「好的」配对；子代理的行、打断标记、caveat 不出条目，script 结果不断组；粘贴图片 data 省略照出文字；
  终端换会话流以 UNAVAILABLE 结束；旧 Open 流不收行。
- 一致性性质测试 `ProjectionConsistencyTests.liveFeedEndsWhereTheFileDoes`：两份夹具（`session-projection.jsonl`、新加的 `session-live-doors.jsonl`——
  script 结果夹在两段 AI 之间、撤回的插话、转成下一轮的插话、命令行与 caveat、notice），`ModsDoorSimulator` 按 01 的「门与文件行的对应」把文件行变成
  Mods 事件（吸收后的 remove 排在 delivery 之后，同实测），实时整串与读文件整串相同（不比时间戳）。
- `ModsContractTests` 加 `row` 事件与 `door` / `origin` / `clipped` 字段；`ModsInstallerTests` 跟版本 0.5.0。
- Android：`ChatStoreProjectedTest`（追加 / 按编号改 / 没有就忽略 / 同编号追加按改 / 别的终端不动 / 本地发送中的那句留在最底下）、`ProjectedMappingTest`。
- 全量：Swift `swift test --no-parallel` 70 + 389 全绿；Android `testDebugUnitTest` 508 条 + `spotlessCheck` 全绿；iOS `xcodebuild`（generic/platform=iOS）BUILD SUCCEEDED。

**评审**（项目版 `/code-review`，两轴并行，一轮）：Standards——硬违规只有「协议与三端不在同一个提交」（wip 提交合并时压成一个）；判断题里修了 JS 文件尾换行与多余空行、
`promptContent` 复用 `plainText`；门名 enum、JS 检查进 CI、空 catch（「不挡会话」是硬要求）、值类型上的 mutating 未改。Spec——修了「含着原文」配对被短句抢走（取最长）、
截断劈开代理对（整条上报会被拒）、最近行缓冲只按条数限（加 1 MiB）、一致性测试固定等待（改成等到相等）；工具结果预览的来源、`clipped` 只给排查看、改了 02 的两条规则、
不随开关转发——见上「有意的决定」。

**真机验收清单**（设置 → 试验 →「新消息模型（试验）」打开；已经开着、装 0.5.0 之前起的 Claude 会话先在终端里敲 `/reload-plugins`）：

1. 打开一个会话，在 Mac 上给 Claude 发一句：Claude 的新回复不用重开就出现，工具卡的结果回填到卡上（Code Mode 下成功的结果预览本来就是空的）。
2. Claude 回复进行中（最好在跑工具时）再说一句：被 Claude 接收后，这句出现在它被插入的位置（工具结果之后、针对它的回应之前），不在最底下；重开会话仍在原位。
3. 手机上发一句：发送成功后本地那句消失，片刻后（Claude 写盘时）以正式气泡出现。
4. 已知限制（04–07 才做）：没有逐字冒字与光标、没有「等待中」占位、只显示最近 300 条、不能往上翻。

验收后：`zsh mac/build.sh --release`。
