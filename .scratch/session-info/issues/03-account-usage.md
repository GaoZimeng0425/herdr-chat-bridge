# 03: 账户用量（Inbox 标题行小条 + 用量页）

**What to build:** Inbox 标题行右侧常驻一个用量小条（例：「5h 47% ›」，按用量上色），点开进用量页：5 小时与 7 天两个窗口各自的已用百分比和距离重置的剩余时间；额度用完时页面顶部警告「5 小时额度已用完，几点恢复」；页面上有「额度恢复时提醒我」开关（本票只放开关与状态，提醒怎么发另议）。

来源：`.scratch/session-info/spec.md`；用量页照 `prototype/parity-wireframe.html` 的 C4，标题行小条见 `prototype/statusline-info.html?variant=A` 第一台手机。

**Blocked by:** None (can start immediately)。第一步是 spike，结论决定后面怎么做。

**Touches:** bridge（新的数据来源）；协议（账户用量）；Android Inbox 标题行与新的用量页；DESIGN.md（先登记小条与用量页）

**Status:** in-progress（spike 结论 2026-12-03 用户确认：Mods 推送、今日花费不做）

- [ ] **spike 先行**：5 小时 / 7 天用量与重置时间不在会话文件里。查清可靠来源并写进票面：Claude Code 给状态栏插件的输入里有没有（Mods / 状态栏钩子能否转给 bridge）、账户用量接口（需要什么凭据、频率限制）、本机缓存文件；同时看「今日花费」值不值得做（要汇总当天所有会话的 token 乘价格）。结论与用户确认后再实现
- [ ] 不加定时轮询；更新时机由数据来源决定（例如随会话活动或打开 Inbox 时取一次），记进票面
- [ ] 小条按用量上色（与上下文进度条同一套分档）；取不到数据时不显示小条
- [ ] 用量页：两个窗口的百分比条 + 重置剩余时间；用完时警告行；提醒开关（只存设置）
- [ ] 测试：bridge 侧按数据来源选最高的缝；Android 小条与用量页截图基线；全量全绿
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
