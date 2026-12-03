# 05: 你说的话的占位

**What to build:** 新路下：手机点发送后话立刻出现，平板与手机同时看也一致；回复中途说的、Claude 还没接收的那句以灰色「等待中」挂在末尾，被插入后出现在原位，转成下一轮的出现在下一轮开头；在 Mac 上撤回（按上键拉回输入框）的立刻消失。（01 实测修订：撤回有信号，不再靠「这一轮结束」判断。）

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 04

**Touches:** bridge 的发送接口（记录待落盘的发送）；投影层（发送中占位、等待中占位、撤回）；手机去掉本地占位替换（只保留请求返回前的临时显示）

**Status:** 实施完成、已合并，待部署与真机验收（2026-12-03）

- [x] 手机发送：bridge 记下待落盘的发送，投影层出「发送中」占位；该句的用户消息落盘（普通用户行或插入的排队附件）后按原文对上取代，同文多句按先后一一对应
- [x] 回复中途说的：带 `turnId` 的 `prompt.submit` 出末尾「等待中」占位（紧跟着的第一条同文 queue 门事件是入队本身）；delivery 门、`origin.kind == "composer"`、渲染文本含这句原文的 `queued_command` 到达 → 原位正式气泡取代（Code Mode 下入队后约 0.8 秒就会插入）；或这一轮结束后 prompt 门同文的用户行到达（转成下一轮，在 `turn.complete` 之后约 30 毫秒、没有新的 `prompt.submit`）→ 取代
- [x] 撤回：还在等待中又来一条同文的 queue 门事件（文件里是 `queue-operation popAll`）→ 立刻去掉占位；插入之后再来的同文 queue 事件是吸收后的移除，忽略。queue 门事件不带操作类型，只能按这个先后判断；也会报引擎自己的排队（任务通知、`<event kind="repl-…">`），与等待中占位对不上文本的一律忽略
- [x] 这一轮结束时**不**去掉等待中占位（转成下一轮的那行在 `turn.complete` 之后才到）；兜底：下一轮开始后仍未配上的占位去掉
- [x] 多设备：两条打开会话流看到同一个占位
- [x] 截图基线：等待中占位
- [x] 主缝测试覆盖以上各条（插入、转成下一轮、撤回三种事件序列照 01 实施记录的实测顺序造）；全量测试全绿
## Comments

### 实施记录（2026-12-03，feature/mm-05-placeholders）

**做了什么**

- 协议：`ProjectedLiveBlock` 加 `user = 5`（`ProjectedLiveUser { text, waiting }`）——占位属于进行中区域，出现 / 变等待中 / 撤掉一律走「进行中整段重设」（`live_reset`），
  首条整串的 `live` 里也带着（后开的流、另一台设备打开即见）。四端同一个提交（proto、Swift 生成码、bridge、Mods、Android；iOS 只验编译）。
- bridge：
  - 投影层进行中区域 `ProjectedLiveArea` 加 `PendingUserMessages`（新文件 `ProjectedPlaceholders.swift`，纯值类型，只按到达的信号增删）：
    发送中（`phoneSent`）→ prompt.submit 对上（`promptSubmitted`，带 turnId 变等待中；回复中途在 Mac 上敲的直接出等待中，空闲时敲的不出）→
    queue 门第一次同文 = 入队本身、还在等又来一次 = 撤回立刻去掉、插入之后再来 = 吸收后的移除忽略、对不上的（引擎自己的排队）忽略 →
    delivery（composer、渲染文本含原文，取最长）或 prompt 门同文用户行（含几句排队合成一行按换行拼）到达即撤；同文多句按先后一一对应；
    这一轮结束不撤，下一轮开始（片段 / 工具，turnActive 由假变真）时去掉仍没配上的。比原文一律去掉首尾空白。占位永远排在 AI 进行中块之后，光标不看它。
  - `TranscriptProjection.apply(mods:)` 每一行都交进行中区域（原来只有 response / prompt 门）。
  - `HcChatSource.send`：送进终端前 `LiveSessions.recordSend` 记「待落盘的发送」，失败撤回。只记在这个终端上**开着新路流**、Mods 已报到的那份状态上；
    `/` 开头的命令不记。实时会话台的 `projectedLive` 同步更新（后开的流补发）。
- Mods 0.7.0：`prompt` 上报加 `queued`（事件带 turnId = 回复进行中说的）。旧路不读它。
- Android：映射 `user` 块为 `USER_INPUT` + `waiting`；新路下占位画在列表最末尾（AI 进行中块与单独一行的光标之后，`splitPlaceholders`），旧路不拆；
  等待中 = 用户气泡整只 50% 不透明度 + 末尾一行「等待中」（DESIGN.md `components.user-bubble-waiting` 与 `Theme.kt` `C.WaitingAlpha` 同提交）；
  手机的本地那句只在发送请求返回前显示（03 起已如此），不再有按文字替换占位——同文的服务端占位在这期间由既有的 `shownLiveBlocks` 挡掉一份。
- GLOSSARY 加「占位（发送中 / 等待中）」。

**有意的决定 / 与票面的出入**

- **Mods 升 0.7.0 带 `queued`**，不靠 bridge 自己看「这一轮是否在回复」判断：Mods 手上的 turnId 是唯一确凿的信号，bridge 的 turnActive 在打开 / 重启时可能不准。
  0.6.0 的兼容：手机发的那句收到第一条 queue 门事件时同样变等待中；Mac 上回复中途敲的不出占位（`/reload-plugins` 后即有）。
- **bridge 中途重启后，还在等的那句不重放**（Spec 评审提出，GLOSSARY「进行中的块」说重连要整块重放）：Mods hello 里的排队输入不知道插入与撤回
  （旧路只在落盘时撤），每 5 秒一次心跳会把撤回 / 已插入的那句又带回来。与 03「对不上入队原文的插话实时不出」同一待遇：下一个信号（插入 / 转成下一轮）到时正式气泡照常出现。
- **只开着旧路流时发送不记占位**：没人看得到，也免得在旧路的状态上多挂东西（评审提出的「旧路不动」）。新路流在发送之后才开的，看不到那一句的发送中（它几百毫秒内就落盘）。
- 兜底的「下一轮开始」认片段 / 工具（与 04 清上一轮半截同一个入口），不认 prompt 门：转成下一轮的那行本身就是 prompt 门。
- 手机与 Mac 几乎同时发同一句时，按到达先后配对（规格的「同文多句按先后一一对应」），手机的占位可能先被 Mac 那句撤掉、正式气泡稍后出现。
- 投影层里有两套 queue 先后判断：`TranscriptProjection` 的 `queued / absorbed`（给插入条目取原文）与 `PendingUserMessages`（占位）。前者按原文全等、后者去首尾空白，同一句的先后判断结论相同；09 删旧路时可合一。

**测试**（每条新测试做过变异验证：bridge 27 个、Mods 2 个、Android 6 个，全部变红；首轮 M4 / M10 / M25 三个存活——断言时机被后续事件掩盖——收紧断言后杀掉）

- 主缝 `ProjectedPlaceholderTests`（15 条，Mods 上报 + gRPC Send → 实时会话台 → 进程内 bridge → 真实 gRPC 客户端的 OpenProjected 流）：手机发送两条流都出发送中、落盘即换；
  同文两次一一对应（含末尾换行）；发送失败撤回；Mods 未报到不记；命令不记；只开旧路不记；后开的流整串里带着；插入（01 实测顺序，含吸收后的移除不影响、光标仍贴正文）；
  手机回复中途发的 发送中 → 等待中 → 插入；同文第二句不被第一句的吸收后移除误撤；转成下一轮（turn_done 后仍在、prompt 门行到即换）；几句合成一行一起撤；
  撤回立刻去掉；下一轮开始兜底去掉；引擎自己的排队与空闲时敲的不出占位。
- Mods：`row-reports-check.mjs` 加 prompt.submit 带 / 不带 turnId 的 `queued` 断言。`ModsInstallerTests` 跟 0.7.0。
- Android：`ProjectedMappingTest`（占位映射）、`ChatStoreProjectedTest`（请求返回前临时显示、之后照服务端占位画、不按文字替换）、`LiveBlocksShownTest`（新路占位排最后、旧路不拆）；
  截图基线 `ChatPlaceholderPreviewsKt.ChatProjectedWaitingPreview`（等待中占位在正文与光标之后）。
- 全量：Swift `swift test --no-parallel` 70 + 418 全绿；Android `testDebugUnitTest` 517 条 + `spotlessCheck` 全绿（一次与 Swift 并行跑时 `StatusWidgetTest` 偶发红，单跑与重跑都绿，与本票无关）；
  iOS `xcodebuild`（generic/platform=iOS）BUILD SUCCEEDED；Mods JS 两个检查脚本 OK。

**评审**（项目版 `/code-review`，两轴并行，一轮）：Standards——APPROVE-WITH-NITS：修了 `send` 绕开 `forwardToHc`、ChatScreen 里两段相同的进行中列表项（抽 `liveItems`）、
`ProjectedInput` 改名 `phoneSent / phoneSendFailed / promptSubmitted`、空闲时敲的那句白占一个块编号、GLOSSARY 补「占位」、token 从 typography 段挪到 components 段、
新预览挪出超长的 ChatScreen.kt（新文件 `ChatPlaceholderPreviews.kt`）；未改：ChatScreen.kt / LiveSessions.swift 本就超 800 行（旧账，09 删旧路时收）、门名字符串重复（同 03 / 04 留 09）。
Spec——REQUEST-CHANGES：修了「旧路受影响」（只在开着新路流时记、send 不再读会话文件）、手机发的 `/` 命令占位挂住、几句排队合成一行对不上；
bridge 重启不重放等待中、手机与 Mac 同文、两套 queue 判断——见上「有意的决定」。返修后新增 3 条测试与 3 个变异（全杀），全量重跑全绿；未重开评审轮。

**真机验收清单**（设置 → 试验 →「新消息模型（试验）」打开；Mods 升到 **0.7.0**，已开着的 Claude 会话先 `/reload-plugins`）：

1. Claude 空闲时在手机上发一句：点发送立刻出现，片刻后（写盘）变成正式气泡，不出两条。
2. 手机和平板同时开着同一个会话，在手机上发一句：平板上也立刻出现这句（发送中），写盘后两边一起变正式。
3. Claude 回复进行中（最好在跑工具时）在手机上再发一句：末尾出现灰色「等待中」气泡（在 Claude 正在写的字与光标下面）；被 Claude 接收后它从末尾消失、
   出现在被插入的位置；重开会话仍在原位。
4. 同 3，但在 Mac 终端里敲（不经手机）：手机上同样出现「等待中」并在插入后归位。
5. Claude 纯文字长回复（不调工具）时插一句，等它说完：这一轮结束时「等待中」还在，紧接着成为下一轮开头的正式气泡。
6. 回复中途插一句后，在 Mac 上按上键把它拉回输入框：手机上的「等待中」立刻消失。
7. 已知限制：bridge 中途重启时还在等的那句不显示，等它被插入 / 转成下一轮时正式气泡照常出现；只显示最近 300 条、不能往上翻（07）。

验收后：`zsh mac/build.sh --release`。
