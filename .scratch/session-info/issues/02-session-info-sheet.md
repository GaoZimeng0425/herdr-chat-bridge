# 02: 会话信息抽屉

**What to build:** 在会话页点标题区域，弹出「会话信息」抽屉，一次看全这个会话的状态：模型 · effort、git 分支、上下文用量（百分比 + 已用 / 窗口 token）、会话时长、缓存命中率、权限模式（跳过所有确认时标红提醒）、后台在跑的 agent 数、用过的技能。

来源：`.scratch/session-info/spec.md`（方案 A），原型 `prototype/statusline-info.html?variant=A` 中间那台手机。

**Blocked by:** 01（都改会话页头部）

**Touches:** bridge（会话时长、缓存命中、权限模式、用过的技能——从会话文件取，打开会话时算、随会话推进更新，不加定时器）；协议（新增会话信息字段或一次请求，取舍由实施者定并记票面）；Android 会话页头部（点击区域）与新抽屉件；DESIGN.md（先登记抽屉）

**Status:** 实施中（feature/si-02-session-info-sheet），待评审 / 合并 / 真机验收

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
