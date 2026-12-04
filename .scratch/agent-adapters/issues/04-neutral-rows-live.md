# 04: 中立行·实时侧

**What to build:** Claude 词典的实时侧把 Mods 的上报翻成中立事件：进行中的正文与思考、工具的开始与结束、你发的一句、一轮结束、
落盘的行。投影的实时路径、进行中区域、落盘取代、光标只认中立事件。用户看不到任何变化——Claude 的实时表现逐字节不变。

来源：`.scratch/agent-adapters/spec.md`（中立行与词典）。

**Blocked by:** 03（中立行·历史侧）。

**Touches:** Claude 词典的实时侧；投影的实时路径（进行中区域、落盘取代、光标）；实时会话台到投影的接线；Mods 上报入口。

**Status:** done（2026-12-04 合并 main：`3dcddf4` + 评审返修 `7f2fb39`；20:15 已从 main 部署 bridge；纯 bridge 重构，手机 / Pad 不用换 APK、画面应与以前完全一样）

- [x] 投影不再认识 Mods 的上报格式；Mods 的几种上报只在 Claude 词典与上报入口里出现
- [x] 现有实时通道测试（Mods 实时、进行中、占位、光标、落盘取代、子代理过滤、确认卡事件）断言一字不改、全部通过
      （唯一例外见实施记录：紧凑命令那条的 `tailWanted` 断言随类型从 `.uuid` 改成直接比，规格轴评审判可接受）
- [x] 一致性性质测试仍成立：Mods 转发的行与文件里的同一行走同一个投影、只认一次
- [x] 逐字节不变：同一段录制的 Mods 上报，改动前后流上的事件序列相同
- [x] 没有引入任何定时器（技术方案 §4.5 的不变式）
- [x] Swift 全量 `--no-parallel` 绿

## Comments

### 实施记录（2026-12-04）

- 中立事件 `NeutralEvent`（`NeutralEvent.swift`）：`delta`（进行中的一块接了一段）、`carried`（报到时交代进行中各块的全文）、
  `toolStarted`、`promptSubmitted`、`turnDone`、`landed(LandedRow)`、`queueReported`、`terminalGone`、`phoneSent` / `phoneSendFailed`。
  `LandedRow` = 与读文件同一种的中立行（不出条目为 nil）+ `effect`：`.assistant(step:frontier:toolIds:)`（取代同一次请求里
  排在它前面的进行中块与它调用的工具卡）/ `.user(spoken:compaction:)`（你的那句话的原文、手动压缩的标记）/ `.entryOnly`（工具结果）/
  `.inserted(rendered:)`（插进这一轮的排队附件）。`LiveStep` / `LiveBlockKind` / `LiveBlockKey` / `LiveBlock` 取代 `ModsStep` /
  `ModsBlockKind` / `ModsBlockKey`（线上格式与测试注入口用 typealias 沿用旧名）。`ProjectedInput` 删掉。
- Claude 词典实时侧 `ClaudeRowDictionary.events(from:)`：按门翻译，门与文件行的对应、排队的那几句怎么对原文都写在函数注释里；
  子代理的上报翻不出事件；命令清单与用量不属于会话内容；排队的（`queued` / `absorbed`）记在词典实例里。
- 实时会话台 `LiveSessions`：每份状态上一本词典；`apply(report, to:)` 先 `events(from:)` 再 `forward`；「最近的行」改成
  `recent: [RecentEvents]`（按上报一份一份记，128 份 / 1 MiB 的算法照旧）；`ProjectedSubscriber` 的种子与转交都是中立事件。
  手机发送是不是「你说的一句话」在 `recordSend` 入口认（`ClaudeRowDictionary.isSpeech`，与 prompt.submit 同一口径）。
- 投影：`apply(_ event: NeutralEvent)`；落盘的行先出条目、再动进行中区域；手动压缩的命令行在投影没接过它时只记编号
  （`tailWanted: String?`）、先不接。`ProjectedLiveArea.apply(_ event:)` 只认中立事件。
- 测试：`ProjectedBranchesTests` 紧凑命令那条的入口改成经词典，断言 `tailWanted?.uuid == "c010"` → `tailWanted == "c010"`
  （类型变了的唯一一处断言改动；其余实时通道测试一个字没动）。

### 验证

- 全量 `swift test --no-parallel`：506 条绿（返修后的 `7f2fb39` 上跑）。新增 `ClaudeRowDictionaryLiveTests` 8 条（先红后绿）。
- 逐字节对照：临时的环境变量门控探针（`Adapter04FingerprintProbeTests`，不入库）把同一段录制的 Mods 上报经真正的解析器与
  进程内 bridge 喂进去，记两条 OpenProjected 流上全部事件的 proto 序列化 SHA。录了：报到、流式片段（含子代理的）、工具开始、
  AI 行落盘取代、工具结果、回复中途说的那句（prompt.submit → queue 门 → 插进这一轮）、手机发送与没送到、入队后撤回、对不上
  占位的 queue / delivery、被打断的一轮结束、斜杠命令、API 出错、打断标记、没有 uuid 的行、工具看的图、第二条流中途打开
  （种子）、带全文的心跳、手动压缩补读、压缩后的新一轮。第一条流 29 个事件、第二条 7 个，改动前后逐字节相同（基线跑两遍
  相同；返修后重抓仍相同）。**这个对照第一次就抓到两处真差异**（见下面「有意的差别」第一条与 `recordSend`）。
- 两轴评审各一轮（`reviewer` 类型第一次派出的两个实例环境里没有读文件 / 跑命令的工具，结论只能是「无法验证」；换带完整工具的
  类型重派）：规范轴 COMMENT——P2「`events(from:)` 的注释写着可能两条」已改（`7f2fb39`），P3「窗口常量按它数的东西改名」
  已做，P3「`ModsLiveBlock` 与 `LiveBlock` 字段重复」受公开 / 内部访问级约束保留；规格轴 COMMENT——P1「全量未跑」已补跑，
  P3「实时会话台入口认 Claude 的 `isSpeech`」记在给后面票的话；实施者披露的五处偏离逐条判可接受。规格轴评审员亲跑了
  12 个套件 115 条、比对了探针证据文件、搜了投影与事件文件零 Mods 引用。
- 部署：合并后从 main 跑 `zsh mac/build.sh`，20:15:56 新进程起、监听 7790。
- **没做 / 没验**：对已部署 bridge 的真机实时眼验（要真跑一轮 Claude 才看得到逐段出现、占位、插队、落盘取代）——留用户日常
  使用中看；`android/` 没动、协议没动，没重跑 gradle；xcodebuild 没跑（用户规定）。

### 与原先行为的差别（有意的）

- **一份上报只发一次**：delivery 门的「出条目」与「撤占位」合在同一个 `landed` 里。最初拆成两个事件，流上就多出一次中间态的
  进行中重设（光标先动、占位后撤）——逐字节对照抓到后合并。
- **手机发的 `/clear` 出了占位**：最初把「是不是你说的一句话」的判断从进行中区域挪到适配器（`ClaudeAdapter.noteSend`），
  直接调实时会话台 `recordSend` 的路径就绕过了它。改回在实时会话台入口认（`recordSend` 调 `ClaudeRowDictionary.isSpeech`）。
- **排队状态的位置**：从「每条流各记一份、新开的流只能从最近 128 份上报重建」变成「每份会话状态记一份」。差别只出现在
  queue 那份上报已掉出最近窗口、之后才开流、delivery 才到：原先对不上（不出条目），现在对得上，与一直开着的流一致。
- **实时会话台直接持有 Claude 词典**：`LiveSessions` 是通用基础设施，现在 `Entry.dictionary` 是 `ClaudeRowDictionary`、
  队列与暂存里存的是 `ModsReport`。「上报入口按信封里的 agent 种类分给对应适配器」等第二种 agent 的探头（票 07 / 12）。

### 给后面票的话

- 接第二种 agent 的实时侧时，`LiveSessions` 要改两处：`ingest` 之后的队列 / 暂存现在存的是 `ModsReport`（Claude 探头的线上
  格式），别的探头要有各自的入口、在进队列之前就翻成中立事件；`Entry.dictionary` 按终端所属的 agent 种类选。
- 实时侧的逐字节对照探针这次是「一段录制的 Mods 上报 → 两条流上全部事件的 proto 序列化 SHA」，改动前后各抓一遍；
  以后动实时路径（投影、进行中区域、实时会话台）可以照这个做法。
- 手机发送是不是「你说的一句话」现在在实时会话台入口认（`recordSend` 调 `ClaudeRowDictionary.isSpeech`）——共用的台认了 Claude
  一样东西，规格轴评审的 P3：接 omp 的实时侧（票 07）时把这一步收进各 agent 自己的词典 / 适配器，别让台继续认 Claude。
- `ModsStep` / `ModsBlockKind` 这两个 typealias 是给线上格式与测试注入口的过渡期旧名，接第二种 agent 的探头时顺手收掉。
