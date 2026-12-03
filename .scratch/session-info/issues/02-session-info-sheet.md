# 02: 会话信息抽屉

**What to build:** 在会话页点标题区域，弹出「会话信息」抽屉，一次看全这个会话的状态：模型 · effort、git 分支、上下文用量（百分比 + 已用 / 窗口 token）、会话时长、缓存命中率、权限模式（跳过所有确认时标红提醒）、后台在跑的 agent 数、用过的技能。

来源：`.scratch/session-info/spec.md`（方案 A），原型 `prototype/statusline-info.html?variant=A` 中间那台手机。

**Blocked by:** 01（都改会话页头部）

**Touches:** bridge（会话时长、缓存命中、权限模式、用过的技能——从会话文件取，打开会话时算、随会话推进更新，不加定时器）；协议（新增会话信息字段或一次请求，取舍由实施者定并记票面）；Android 会话页头部（点击区域）与新抽屉件；DESIGN.md（先登记抽屉）

**Status:** done（2026-12-03 合并 main 并部署；用户 Pad 真机验收通过（2026-12-03））

- [ ] 会话时长 = 会话文件第一行到现在；缓存命中率 = 回复 usage 里缓存读占输入（含缓存写、缓存读）的比例，口径记进票面；权限模式取会话文件里最近一条权限模式记录；用过的技能 = 会话里的技能调用（去重，按首次出现）
- [ ] 上下文用量的数字与卡片进度条同一来源（已有的已用 / 窗口）
- [ ] 后台 agent 数与卡片 tools 角标同一来源
- [ ] 抽屉照 DESIGN.md 新登记的形态画，按压裁形；取不到的项不显示，不留空行
- [ ] 测试：bridge 主缝（会话文件夹具 → 真实客户端收到的会话信息）；Android 抽屉截图基线；全量全绿；iOS 编译通过
- [ ] 真机眼验留用户：点头部弹出抽屉、各项与 Mac 状态栏一致、跳过确认时标红

**Out of scope**

- 未提交改动数、未跟踪文件数；环境配置计数；在抽屉里改设置（如切模型、切权限模式）

## Comments

### 实施记录（2026-12-03）

**协议取舍：新增一元 RPC `ChatService.SessionInfo`，不加 Agent 字段。** Agent 每次 hc 事件对每个会话都重算一遍，
而技能与缓存累计要读整个会话文件（本机最大的 218MB，debug 构建整读约 7 秒）——塞进 Agent 等于每次事件都整读。
抽屉里另外四项（模型 · effort、分支、上下文、后台数）本来就在 Agent 上、随 Watch 实时更新，直接用，与卡片同源。
`SessionInfoReply` 只带会话文件才算得出的四项：`started_at_ms`、`input_tokens` + `cache_read_tokens`（比例由客户端算）、
`permission_mode`（原值，中文名与是否标红由客户端定）、`skills`。

**更新时机（无定时器）**：手机在抽屉打开时取一次；抽屉开着时这条会话的 Agent `turn` 或 `state` 变了（Watch 推来）再取一次；关着不取。
bridge 按会话文件路径记住读到哪儿（`SessionFactsScan`：累计状态 + 已读完的字节偏移，最多留 16 个文件），下次只续读新追加的完整行；
文件比上次读到的短（被截短重写）就从头重算。不盯文件。

**口径**（也写在 proto 注释里）：
- 会话时长 = 现在 − 会话文件里**第一条带 timestamp 的记录**（真实文件头几行 `mode` / `permission-mode` 没有 timestamp，票面「第一行」按此理解）；不进位到天（照原型「27 小时 35 分」）。Mac 状态栏（claude-hud）用的是 Claude Code 给的 `cost.total_duration_ms`，两者可能差几分钟。
- 缓存命中 = Σcache_read ÷ Σ(input + cache_creation + cache_read)，整个会话主线（非 sidechain）助手回复累计，同一 `message.id` 的多行逐字段取最大只算一次（同 claude-hud 的会话 token 汇总）；一位小数。Mac 状态栏的数取自 Claude Code 自己的 `prompt_cache.hit_ratio`，口径未公开，可能不完全一致。
- 权限模式 = 最近一条 `type: "permission-mode"` 记录的 `permissionMode`：default「默认（逐项确认）」/ acceptEdits「自动接受编辑」/ plan「计划模式」/ auto「自动模式」/ bypassPermissions「跳过所有确认」（err 色）；认不出的原样显示。
- 用过的技能 = 主线助手回复里 `Skill` 工具调用的 `input.skill`，去重按首次出现（REPL 里调的 Skill 也落成这种记录，一并算）；用户手打的斜杠命令不算（同 claude-hud）。
- 上下文 = Agent 的已用 / 窗口（与卡片进度条同源），「73%（730k / 1M）」；窗口未知只给「45k 已用」。
- 后台 = Agent.tools（与卡片 tools 角标同源），「N 个在跑」；**为 0 不出这一行**（与角标为 0 隐一致）。

**有意的决定**：
- 「用过的技能」全部列出、可折到 3 行，没照原型截成「tdd · diagnosing-bugs · +2」——抽屉里点不开，截了就看不到。
- bridge 那几项还在取、或取失败时只显示 Agent 已有的几行，不出加载 / 错误态（DESIGN 已登记）。
- 头部标题区整块可点（不止副标题），末尾一枚 12dp 下箭头提示；pad 右栏同样可点。
- 抽屉用 M3 `ModalBottomSheet` 承载（下滑 / 点遮罩 / 返回键关），外形同确认卡（Sheet 底 + 26dp 顶圆角）。

### 验证与评审

- 测试：bridge 主缝 `SessionInfoLoopbackTests`（fake hc + 临时会话文件 → 真实 gRPC 客户端：起点 / 缓存两数 / 权限模式 / 技能、同一回复多行只算一次、sidechain 不算、续读追加行 / 截短重写从头算、未知终端 NOT_FOUND、无记录全空）；
  Android 行规则纯函数 `SessionInfoRowsTest`、映射 `ProtoMappingTest`、行为 `ChatScreenSessionInfoTest`（点头部弹出、抽屉开着时 turn / 状态变化再取而关着不取、取失败仍出 Agent 那几行）、截图基线 `SessionInfoFull` / `SessionInfoAgentOnly` 两张新增；
  头部加下箭头后重录 ChatHeader 4 张、会话页预览 7 张、PadShell 3 张（逐张看过对比图，差异只在下箭头）。
- 变异：bridge 5 个（不按 id 去重、sidechain 也算、技能不去重、权限取第一条、截短不重算）+ Android 4 个（不随 turn 重取、头部不可点、跳过确认不标红、抽屉丢 bridge 项），**9 个全杀**。
- 性能：218MB 会话 debug 构建整读约 7 秒、31MB 约 0.85 秒——所以做了按文件续读；之后每次只读新追加的部分。
- 全量（合并 main 后、返修后）：Swift `--no-parallel` 70 + 440 全绿；Android `testDebugUnitTest` 590 条 + `spotlessCheck` 全绿；iOS `xcodebuild` BUILD SUCCEEDED。
- 评审（项目版 code-review 两轴，整块一次）：Standards REQUEST-CHANGES / Spec REQUEST-CHANGES——同一处实漏：手机单栏（`MainActivity`）的会话页没传取数函数，手机抽屉只出 Agent 那几行（行为测试直接注入，测不到）。
  返修：`loadSessionInfo` 改成必传参数（以后漏接编译即报）、取数与抽屉状态抽成 `SessionInfoDrawer`、技能折行由 `InfoRow.maxLines` 定（不再在 UI 里比较标签字符串）、VM 注释归位且取数失败记日志、缓存逐出注释说清。复审 APPROVE-WITH-NITS。
  未改：`ChatScreen.kt` 仍超 800 行（既有，本票净减）；`sessionDuration` 与用量页剩余时长措辞不同（「分」/「分钟」，照各自原型）；预览里 `maxLines = 3` 写死。

### 真机验收清单（待用户）

1. 手机与 Pad 上点会话页标题区（标题或副标题，末尾有小下箭头）→ 底部弹出「会话信息」抽屉；下滑 / 点遮罩 / 返回键能关。
2. 抽屉各行与 Mac 上该会话的状态栏对得上：模型 · effort、分支、上下文「N%（已用 / 窗口）」、会话时长、缓存命中、权限模式、后台在跑数（为 0 不出）、用过的技能。
   时长与缓存命中口径见上（状态栏的数来自 Claude Code 自己，可能差几分钟 / 零点几个百分点）。
3. 以 `--dangerously-skip-permissions`（bypass）开的会话，权限模式一行是红字「跳过所有确认」；普通会话是「默认（逐项确认）」。
4. 抽屉开着时让那条会话跑一轮（发一句话），结束后抽屉里的缓存命中 / 技能跟着变；第一次在大会话上打开时 bridge 那几行可能晚一两秒出现。
