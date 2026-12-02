# 02: 打通：打开会话时历史按新投影显示

**What to build:** 在设置里打开「新消息模型（试验）」后，打开会话看到的历史来自新的投影层：按会话文件的先后排，用户消息包括插入这一轮的排队附件，块原位、相邻 AI 块成组，任务通知 / hook 注入 / 环境信息等附件不显示。这一票不含实时（Claude 的新回复要重开才看得到）。旧路照常是默认，开关关掉一切照旧。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 01

**Touches:** 投影层（新建）；协议（新的打开会话流与整串格式，加在旧的旁边）；bridge 的会话文件读取（整读并留在内存）；手机：试验开关、按整串画

**Status:** done（2026-12-02，merge `f725df2` + `713c602`；Pad 真机眼验通过）

- [x] 投影层是纯函数为核心的独立模块：会话行序列 → 整串（每条带稳定编号与完整的显示描述）
- [x] 用户消息：普通用户行与插入的排队附件（命令模式 prompt、来源是人）都画成用户气泡，正文取附件原文；同一 `uuid` 只出现一次，附件的 `source_uuid` 对上已有用户行时以用户行为准
- [x] 块原位：同一 `message.id` 的多行各在自己的位置；只在显示上把相邻 AI 块成组，中间隔了工具结果就分组
- [x] 显示规则：任务通知、hook 注入、环境信息等附件主列表不显示；AI 正文 / 思考 / 工具照现在的样式（01 实测补充：Code Mode 的 `script_…` 结果在文件里记成 `attachment/poll_events`、`[Image: source: …]` 是 `isMeta` 用户行、会话开头有 Mods「hook 被跳过」的系统行与任务通知——都不显示；工具真结果在合成行的 `toolUseResult`，`content` 为空串）
- [x] 手机端照显示描述画，不含会话语义；试验开关只存在设置里，默认关
- [x] 主缝测试（打开会话流端到端，真实形状的会话夹具，含 steer 场景）覆盖以上各条；一致性性质测试的骨架搭好（本票只有「一次性读文件」一侧）
- [x] Swift / Android 全量测试与截图基线全绿；iOS 编译通过

## Comments

### 实施记录（2026-12-02，feature/mm-02-projected-history → main fast-forward：`dbd6eec` 主体、`f725df2` 评审返修）

**做了什么**

- 投影层 `HerdrBridgeKit/Sources/HerdrBridgeKit/Projection.swift`：`TranscriptProjection` 纯值类型，从空开始逐行 `apply`，任何时刻的 `entries` 就是到这一行为止的整串（`project(rows)` 是一次性入口）。条目 = 稳定编号（第一行的 uuid）+ 时间戳 + 种类（用户气泡原文 / AI 块列表）。03 起实时一侧接着 apply 同一个值。
- 规则：用户消息 = 字符串正文的用户行（同旧口径：剥系统标签、非 isMeta、非任务通知）、**顶层带图片块的用户行取其文字**（你粘贴了图片的那句；图片本身 08）、插进这一轮的排队附件（`queued_command`、`commandMode == prompt`、非 isMeta、`origin.kind` 为 human 或缺省，正文取 `attachment.prompt` 字符串或文字块）。同一句只出一次：用户行 uuid 与附件 `source_uuid` 记在同一张表里，**先到者占位**。AI 块（正文、思考、非外壳工具）按行在文件里的位置；相邻成一条，用户消息或带 tool_result 的行断开；工具结果回填到卡（预览同旧的 500 字截断，只读 `content`）。其余（附件、系统行、元数据行、isMeta、sidechain、打断标记）不出条目也不断组。同一 uuid 只认第一次；没有 uuid 的行不认。按文件先后，不看时间戳。
- 读取：`readProjection(path:)` 与旧 `readWholeTranscript` 共用抽出来的 `forEachTranscriptLine`（1MB 分块）；预筛 `mayBeProjectionRow` 只放过 user / assistant 与含 `queued_command` 的附件行（只是省解析，筛不筛结果一样）。
- 协议：新 RPC `ChatService.OpenProjected(OpenRequest) returns (stream ProjectedEvent)`，首条 `ProjectedList{entries, more}`，之后只有 `prompt` / `resolved`（确认卡复用旧消息类型——不带的话开关一开就收不到审批）。错误码同 Open（含 `read_transcript_failed`）。`OpenRequest.limit` 取最后几条，缺省 300（`ChatService.defaultProjectedLimit`；初版是与旧 Open 共用的 50，2026-12-02 Pad 眼验时插话落在最后 50 条之外，用户定改 300 作为 07 翻页之前的临时口径，`713c602`，按用户指示未跑测试）。旧 Open 一行未改。
- Android：设置页「试验」分组「新消息模型（试验）」（默认关，DataStore `newMessageModel`；切换时开着的会话按新开关重开）；开着时 `openProjectedSession` → `BridgeEvent.ProjectedList` → `ChatStore` 整体替换、照画（条目映射成既有 `ChatMessage` 形状，会话页渲染不改）；不进自动翻页（07）、不出「没装 Mods」提示；发送占位在请求成功即撤（spec「手机只在发送请求返回前临时显示」；本票要重开才看到那句）。设置页整页可滚、页尾留 `listClearance`。iOS 未改，只验编译。

**有意的决定 / 与规格的出入**

- **整串本票不常驻内存**：spec「算出整份投影并留在内存直到会话关掉」的消费者是实时（03）与翻页（07）；本票没有消费者，算完给出末尾就放掉，留存在 03 / 07 做（评审 Spec 轴提出，注释已改诚实）。
- **去重「以用户行为准」按先到者占位实现**：spec 原文是附件的 `source_uuid` 对上已有用户行时以用户行为准——用户行先到时正是如此；附件先到、用户行后到时留附件的位置与编号（整串只追加 / 按编号改，不挪位）。本机实测这种重复只有 3 次（research C），原文相同。
- **Code Mode 工具卡结果预览为空**：合成行的 tool_result `content` 是空串、真结果只在文件行的 `toolUseResult`；Mods 事件里没有 `toolUseResult`，为了文件与实时两条路一致（spec Testing 2），预览只读 `content`，与旧路同。要显示真结果另立票（HANDOFF「工具调用详情」）。
- 打断标记（数组正文 `[Request interrupted by user]`）本票不出条目，06 票变提示行。

**测试**（每条新测试做过变异验证：Swift 18 个变异、Android 9 个，全部变红）

- 主缝 `ProjectedOpenTests`（fake hc + 进程内 bridge + 真实 gRPC 客户端）：夹具 `Tests/Fixtures/session-projection.jsonl`（Claude Code 2.1.333 真实行形状、虚构内容：hook / 环境 / 任务通知附件、系统行、元数据行、REPL 外壳 + 合成行、合成行空 content 的结果、回复中途插进来的排队附件（行时间戳 = 入队时刻，比前面的工具结果早）、同一 message.id 被工具结果隔开、重复写的一行、source_uuid 对上已有用户行的附件、isMeta 图片行、粘贴图片那句、打断标记），缺件 `fatalError`；另有编号与时间戳、limit / more、附件先到用户行后到、非人来源的排队附件、用户消息断组、没 uuid 的行、读不了的文件 → UNAVAILABLE。
- `ProjectedPromptTests`：确认卡在新流上出现、作答后撤下。
- 一致性性质测试骨架 `ProjectionConsistencyTests`：本票只有读文件一侧——会话文件逐行长出、每次重开，整串只在末尾加条目或按编号改，最后等于整份文件的整串。**03 接上「从空开始逐条喂 Mods 事件」一侧做真正的双路比对**（同一批夹具）。
- Android：`ChatStoreProjectedTest`（整串替换照画、再来一次整串不合并、别的终端不动、新模型发送成功即撤、旧模型仍留着等回声）、`ProjectedMappingTest`（条目映射、未知条目跳过、确认卡）；截图基线：新增 `SettingsNewMessageModelOnPreview`，重录设置页三张（PhoneTabsSettings600、PadShellSettings840 / 1280，差异只在新分组）。
- 全量：Swift `swift test --no-parallel` 70 + 375 全绿；Android `testDebugUnitTest` 504 条全绿 + `spotlessCheck`；iOS `xcodebuild`（generic/platform=iOS）BUILD SUCCEEDED。

**评审**（项目版 `/code-review`，两轴并行，一轮）：Standards 无硬违规（DESIGN.md 未登记开关行 → 已补；GLOSSARY 缺「整串」→ 已补；50 魔数 → 抽常量；空串当编号去重 → 没 uuid 的行不认），其余为判断题未改（`Normalize` 与投影层工具卡逻辑重复——旧路 09 票删；Open / OpenProjected 结构相似；ChatStore 的 `projected` 布尔分叉，03 起视情况收）。Spec 轴：粘贴图片那句被丢 → 已修；只能看最近 50 条 → 设置说明写明；常驻内存与去重方向见上「有意的决定」。

**部署**：合并后从 main `zsh mac/build.sh`（租约原本就归 main，续租），bridge 已在 7790 监听新版本；APK 从 main 出包并 adb 装到手机 `1bef2518`。

**真机眼验**（2026-12-02 用户在 Pad 上确认：开关打开后「/implement 规格与工单」会话里的插话在原位，没问题）。清单：

1. 设置 → 「试验」→ 点「新消息模型（试验）」变「开 ✓」。
2. 打开一个含 steer（回复中途插过话）的真实会话：插的那句是普通用户气泡、在它被 Claude 接收的位置（工具结果之后、针对它的回应之前），不在最底下；重开仍在原位。
3. 任务通知、「hook was skipped」之类不出现；工具卡、思考块样式与旧路一致；确认卡照常弹出与作答。
4. 关掉开关后一切照旧（旧路含实时冒字）。
5. 已知限制（不是 bug）：开着时没有实时内容（新回复、自己刚发的那句都要重开会话才看到），只显示最近 300 条、不能往上翻。

确认后：`zsh mac/build.sh --release`（main 上执行，释放部署租约——注意它同时挂着 16:53 那次 main 部署的验收）。
