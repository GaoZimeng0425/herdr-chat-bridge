# 03: 账户用量（Inbox 标题行小条 + 用量页）

**What to build:** Inbox 标题行右侧常驻一个用量小条（例：「5h 47% ›」，按用量上色），点开进用量页：5 小时与 7 天两个窗口各自的已用百分比和距离重置的剩余时间；额度用完时页面顶部警告「5 小时额度已用完，几点恢复」；页面上有「额度恢复时提醒我」开关（本票只放开关与状态，提醒怎么发另议）。

来源：`.scratch/session-info/spec.md`；用量页照 `prototype/parity-wireframe.html` 的 C4，标题行小条见 `prototype/statusline-info.html?variant=A` 第一台手机。

**Blocked by:** None (can start immediately)。第一步是 spike，结论决定后面怎么做。

**Touches:** bridge（新的数据来源）；协议（账户用量）；Android Inbox 标题行与新的用量页；DESIGN.md（先登记小条与用量页）

**Status:** done（2026-12-03 合并 main 并部署，d6f32c3；Mods 0.9.0；用户 Pad 真机验收通过（2026-12-03））

- [x] **spike 先行**：5 小时 / 7 天用量与重置时间不在会话文件里。查清可靠来源并写进票面：Claude Code 给状态栏插件的输入里有没有（Mods / 状态栏钩子能否转给 bridge）、账户用量接口（需要什么凭据、频率限制）、本机缓存文件；同时看「今日花费」值不值得做（要汇总当天所有会话的 token 乘价格）。结论与用户确认后再实现
- [x] 不加定时轮询；更新时机由数据来源决定（例如随会话活动或打开 Inbox 时取一次），记进票面
- [x] 小条按用量上色（与上下文进度条同一套分档）；取不到数据时不显示小条
- [x] 用量页：两个窗口的百分比条 + 重置剩余时间；用完时警告行；提醒开关（只存设置）
- [x] 测试：bridge 侧按数据来源选最高的缝；Android 小条与用量页截图基线；全量全绿
- [ ] 真机眼验留用户：小条数字与 Mac 状态栏一致、点开看到两个窗口与重置时间

## Spike 结论（2026-12-03，用户已确认：来源 = Mods 推送；今日花费不做）

**推荐来源：Mods 的 `session.measure` 事件（Claude Code 自己推送，无需轮询）。**

| 候选 | 实测 | 结论 |
|---|---|---|
| Mods `session.measure` / `$.session.usage()` | Claude Code 2.1.334 的 Mods API 自带：`rateLimits: [{ kind: 'five_hour' \| 'seven_day' \| 'spend_limit', percentUsed: 0–100（一位小数）, resetsAt?: ISO }]`，与状态栏同一份数（来自每次 API 响应的限额头）。事件在「窗口挪动整 1 个点、窗口出现/消失、账户限额状态变化」时触发（`changed` 含 `rateLimits`），另外每轮结束测一次 | **采用**。Mods 已有回环上报通道，加一种上报即可；更新时机 = 任一会话有 API 响应时，零定时器 |
| 状态栏 stdin `rate_limits` | Claude Code 喂给状态栏命令的 JSON 里有 `five_hour/seven_day.{used_percentage, resets_at(秒)}`；claude-hud 0.11.2 就从这里取（`src/stdin.ts`） | 同源但要改用户的状态栏命令，不取 |
| 本机缓存 `~/.claude/usage-snapshot.json` | claude-hud 的 `display.externalUsageWritePath` 写出（用户自己配的，30 秒节流），内容即上面 stdin 的转写 | 第三方插件 + 用户私配，换插件就断，不依赖 |
| 账户用量接口 `/api/oauth/usage` | Claude Code 内部用，要读钥匙串里的 OAuth 令牌，未公开、有频率限制 | 碰用户凭据、不稳定，不用 |

**数据流设计**：Mods 在 `session.measure`（`changed` 含 `rateLimits`）时上报一条 `usage`（只带 rateLimits）；hello / 重新同步时也用 `$.session.usage()` 补报一次（bridge 重启后，任一开着的会话下次同步就补上）。账户级数据各会话报的是同一个账户，bridge 只留最新一份（内存，不落盘），推给手机。
- 取不到（没装 Mods / 非订阅 / bridge 刚启动还没人报）→ 不显示小条。
- `resetsAt` 已过 → 该窗口按「已重置」显示（0%），等下一次上报纠正。
- 数据来自「最后一次有会话调 API 的时刻」，长时间没会话活动时可能偏旧：用量页显示「更新于 N 分钟前」。

**今日花费：建议不做。** Mods 只给单会话累计花费（`cost.usd`，从会话首次启动算起、跨天累加，且是估算）；「今天」要按会话记零点基线、没装 Mods 的会话缺席、bridge 重启就丢——要准只能扫当天全部会话文件 × 价格表（claude-hud 的 `daily-cost.json` 就是这么算的），重且价格表要维护。

## 实施情况（2026-12-03）

提交：`d28ce38` feat（proto + Swift 生成码 + bridge + Mods + Android + iOS 编译补丁同一提交）、`8221243` 评审返修、`d6f32c3` 同步 main（只 `AppViewModel.kt` import 一处文本冲突，proto 与字体档位 / 会话分支自动合并，重生成 Swift 产物无差异）。

- **链路**：Mods 0.9.0 每次 `session.measure` 都过一遍 rateLimits——窗口挪了立刻报，没挪最多每 60 秒重报一次（只为刷新测得时刻，手机上「N 分钟前更新」不把数据说旧）；会话启动 / 换会话 / bridge 换地址后用 `$.session.usage()` 补报一次；rateLimits 为空（非订阅、还没 API 响应）不报、也不让心跳反复读。bridge `ModsRouting` 把 `usage` 只送 `AccountUsageBoard`（内存只留最新一份，拒收更旧的读数），Watch 流在快照 + 状态之后补发当前读数、之后有新读数就推 `AgentEvent.usage`。
- **Android**：Inbox 标题行小条（取 5 小时，没有取 7 天；重置时刻已过按 0%；本地钟每 30 秒重算）、用量页（两窗口 + 重置剩余、用完警告带恢复时刻、提醒开关只存 DataStore、测得时刻一行）；每条新 Watch 流的快照先清掉旧读数（bridge 重启后不挂旧小条）。进度条收成标准件 `UsageBar`（会话卡上下文条一并复用，像素不变）。DESIGN 总规矩 5 补用量条 / 用完警告的状态色例外，用量页注明是 C4 的子集（整页推，不做刷新钮 / 套餐行 / 各会话上下文余量）。
- **iOS**：`ProtoMapping` 跳过 `usage`，只保证编译。
- **测试**：bridge 7 条（解析 / 拒收 / 看板最新与推送 / 路由 / Watch 补发与推送）+ Mods 契约 1 条；Android 模型 6 + 行为 7 + ChatStore 2 + ProtoMapping 1 + 3 张截图基线。每条新测试都做过变异验证（删掉对应实现即变红）。全量：`swift test` 427 / Android `testDebugUnitTest` + `spotlessCheck` / iOS `xcodebuild` 全绿。
- **评审**（项目版 code-review 两轴）：Spec 轴 4 条（旧小条残留、测得时刻只在变化时走、空读数心跳重读、小条不随重置翻 0）、Standards 轴（状态色白名单、glyph 收口、进度条三份重复、同步状态重置四处重复等）都已返修；未改：小条不加玻璃材质（标题行信息件，DESIGN 已登记形态）、`merged` 留在 AgentsService、`kind` 字符串透传（proto 有意为之）。
- **Mods 生效**：Claude Code 直接从 marketplace 目录 `~/.config/herdr-chat-bridge/mods/plugins/herdr-chat-bridge` 读插件（`claude plugin list` 报 0.9.0；`installed_plugins.json` 里的 0.8.0 只是登记没跟着改）。**已开着的会话要在它自己的终端里 `/reload-plugins` 才会上报用量**；新开的会话直接是 0.9.0。
- JS 侧无运行时测试：上报节奏（每分钟刷新、空读数不重读）靠契约测试 + 真机看「N 分钟前更新」核。

## 2026-12-20 补记：小条「时有时无」（已修，main `fa41a8a`）

- **现象**：用户问「首页 5 小时和一周额度为什么有时有有时没有」。
- **根因**：本票的「每条新 Watch 流的快照先清掉旧读数」实现成了「每条 `snapshot` 事件都清」（`ChatStore.onEvent`）；而 bridge 在空间聚合变化（会话开关、开始 / 结束一轮）和 hc 重建时都会重推 snapshot，读数却只在流开头（快照、status 之后）发过一次，重推后不补。小条因此消失，要等下一次 Mods 上报才回来，快照晚于那次上报就一直没有。
- **修法**：改在 bridge 侧——流上每条 snapshot 之后，手上有读数就紧跟一条 `usage`（`AgentsService.merged`，经 `AccountUsageBoard.withCurrent` 在用量板上取并发出，与 `record` 排同一条队）；没有读数不发。Android「收到快照就清」保持不变（它钉着「bridge 重启后不挂旧小条」），已装的包不用换。契约见 proto `Watch` 的注释与技术方案 §5.3 第 4 条。
- **没改的**：bridge 重启后用量板是空的，要等任一会话报一次才有（沿用本票「不落盘」）。用户问过「哪怕不发送，不是应该也显示之前的吗」——两种做法的差别（重启后显示旧数还是空着、要不要换包）说明之后，用户选了 bridge 补发这条路。
- 验证与待用户的事记在 HANDOFF「下一步」。
