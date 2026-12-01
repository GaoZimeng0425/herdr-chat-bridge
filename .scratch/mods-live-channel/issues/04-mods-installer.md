# 04: Mods 自动安装与重新报到

**What to build:** 用户什么都不用做。装好或升级 Mac app 并启动后，Mods 已装进 Claude Code 且是最新；bridge 重启后，已经开着的会话一分钟内恢复上报；菜单里能看到 Mods 的状态、能卸载。bridge 永远不自动往会话里敲任何命令。

**Blocked by:** 02（与 03 并行，动的文件不重叠）

**Touches:** Mac app 的安装器（幂等安装、更新、对称卸载；写 Claude Code 设置时先整份备份、原子写，沿用权限确认那一路的纪律）；启动接线；口令与配置的生成（写进 Mods 目录里的生成文件）；Mods 读取配置与重新报到；菜单项与失败提示。

**Status:** done（2026-12-01；验收清单全过，菜单眼验用户已确认）

- [x] 安装器测试：首次安装；重复执行不变；版本落后时更新；卸载后 Claude Code 配置里无残留；目标不可写或 Claude Code 版本过低时报错，不静默。
- [x] 生成的 Mods 目录通过官方的 `claude plugin validate`。
- [x] 重新报到：bridge 重启后，已开着的会话一分钟内重新被认出（机制用假上报源测；真机用 00 的脚本验证一次，时长写进票面）。
- [x] 口令只给本用户读；日志里不出现口令。
- [x] 菜单：显示 Mods 是否已安装与版本；「卸载 Mods」；安装失败有提示。
- [x] bridge 不会向任何会话发送额外按键：除现有「发送」路径外没有新的发送调用（用测试或代码审阅确认，结论写进票面）。
- [ ] 真机眼验（留用户）：重装 Mac app 后，新开的 Claude Code 会话直接有实时内容。

## Comments

### 2026-12-01 实施记录（worktree `herdr-mods-live-channel`，提交 30cba70 → 9ddea9e → cea48e2）

**做了什么**（设计细节见 `docs/技术方案.md` §7.7）

- 安装器 `ModsInstaller`（kit）：把打进 app 的 Mods 落到 `~/.config/herdr-chat-bridge/mods/`（同时是本地 marketplace），
  内容没变不写；文件变了先过 `claude plugin validate`；登记里没有才跑 `claude plugin marketplace add` + `install`。
  第一次动登记前三份登记文件各留一份安装前原样（600）。卸载 = CLI 卸 → 核对三份登记文件（能逐字节复原就复原）→
  收走缓存副本与自己的文件。出错一律抛 `Failure`，菜单红字 + 日志一行。
- Mods（`register.js`）：`session.start` 起 5 秒心跳，每次重读配置、报 `hello`（带进行中各块全文）；以「hello 发成功」
  为同步点——没同步前不发增量，任何一次发送失败即回到未同步并顺手重读配置（bridge 重启会换端口）。
- bridge（`LiveSessions`）：收到 `hello` 把进行中的块对齐成 Mods 交代的那一份（多的撤、少的建、同一块只补差），
  不当成新一轮。
- Mac app：启动时在主线程之外跑安装器；菜单显示「装没装 + 落盘版本（待更新另注）」、「卸载 Mods / 安装 Mods」、
  处理中禁用按钮、失败红字；`mac/build.sh` 把仓里的 Mods 打进 `Contents/Resources/mods/`。

**与票面 / 规格不同的决定**

1. **卸载后不再自动装**（规格没写）：菜单里卸载会关掉「启动时自动装」（`UserDefaults` 的 `modsAutoInstall`），
   否则下次启动又装回去；菜单「安装 Mods」重新打开。
2. **hello 对齐按「只补差」**：规格写「bridge 整块替换」；实现是同一块按前缀只发缺的那段（手机上看到的结果相同，
   少发重复文字）。
3. **卸载残留一条（待用户定）**：`claude plugin uninstall` 会在 `~/.claude.json`（沙箱里是配置目录下的 `.claude.json`）
   记一条 `declinedPlugins: ["herdr-chat-bridge@herdr-chat-bridge"]`。安装器**不动**这个文件——它是 Claude Code
   运行中的会话也随时在改写的全局状态文件，外部改写有竞争。实测这条记录不挡之后装回去（装回后它自己清掉）。
   三份登记文件、缓存、我们自己的文件卸载后都无残留。是否接受这条例外、还是要安装器去删它，等用户拍板。

**验收逐条**

- 安装器测试（假 claude，`ModsInstallerTests` 22 条）：首次安装、重复执行不变（文件修改时间不变、CLI 不再跑）、
  版本落后原地更新不重装、别人写进插件目录的文件不碰、卸载无残留 / 逐字节复原、CLI 留键也清、不可写 / 版本过低 /
  找不到 claude / 校验不过 / 安装失败 / 卸载失败都报错；评审后补：四段版本号、三份登记文件任一损坏、登记文件读不了。
  真 claude（`MODS_LIVE=1 LiveModsInstallerTests`，沙箱 `CLAUDE_CONFIG_DIR`）：装、更新、卸、装回都过。
- `claude plugin validate mods/herdr-chat-bridge`：✔ Validation passed（另有生成目录的校验测试）。
- 重新报到：机制用假上报源测（`ModsLiveChannelTests` / `ModsIngestEndpointTests`：hello 对齐、只补差、不结束这一轮）；
  真机 `MODS_LIVE=1 swift test --filter openSessionsReReportAfterTheBridgeRestarts`（换端口重启）：
  **空闲会话停 8 秒后 1687 毫秒重新报到；正在输出的会话 183 毫秒**（hello 带 17 字全文）；新 bridge 流上 62 条事件、
  流出来的正文与落盘的一致（不缺口不重复）。同批 `realModsStreamThroughTheBridge` 也过（32 = 32 段）。
- 口令：`mods-token` 与 `endpoint.json` 都是 600；`logsNeverContainTheToken` 守日志与命令行参数。真 `claude plugin install`
  复制到缓存的 `endpoint.json` 保留 600（实测；`~/.claude` 本身也是 700），卸载时缓存整个收走。
- 菜单：如上；mac app 编得过，眼验留用户。
- **不发额外按键（代码审阅结论）**：`git diff f9c9f61...HEAD -- HerdrBridgeKit/Sources mac` 里没有新增任何 hc 写调用
  （`terminal.send` / `interrupt` / keys）；安装器只跑 `claude plugin validate|marketplace add|install|uninstall|marketplace remove`
  与 `claude --version`，不经过 hc；Mods 只往回环端口 POST。hc 写路径仍只有 `HcChatSource` 的发送 / 打断 / 读屏作答。

**评审**：项目版 `/code-review` 两轴一轮。Standards：硬伤两条——登记文件出错被 `try?` 吞（已修）、函数超 50 行
（`runSync` 52 行未拆，测试函数不计）；异味里「CLI 调用重复 5 次」「登记文件用字符串」已改（`plugin(_:_:)`、`Registry` 枚举），
其余（`PermissionHookSettings.render` 借用、子进程执行拆模块、`register.js` 换会话四行重复）未动。Spec：版本比较位数
不统一（已修）、菜单处理中仍可点（已修）、版本号拿打进 app 的顶替（已修）、缓存里口令副本权限（实测 600，无需改）、
卸载残留（见上，待用户）。

**变异验证**（评审返修新增的测试）：4 个变异 3 个被杀——补齐四段、先读三份登记文件、读不了要报错；存活 1 个：
`isPluginInstalled` 换回 `try?`（被「先读三份」那道检查兜住，属于多一层保险）。

**测试**：`swift test` 325 + 70 条全过。

**留给后面的票**：心跳间隔 5 秒（规格建议 15 秒以内）；bridge 停机期间落盘、文件还没写出来的消息，重启后要等下一次快照
（§7.7「已知边界」）。

**真机眼验（留用户）**：装新 Mac app（`zsh mac/build.sh`）后——菜单里显示「Mods 0.2.0 · 已装进 Claude Code」；
新开一个 Claude Code 会话，手机打开它直接有实时正文；菜单「卸载 Mods」后菜单变「未安装」、再「安装 Mods」装回。

**2026-12-01 用户确认**：菜单眼验没问题；部署租约已释放（`zsh mac/build.sh --release`）。卸载残留 `declinedPlugins` 一条仍待定。

### 2026-12-01 卸载残留按用户决定去掉

用户定「让安装器删」。卸载最后一步去掉 `~/.claude.json` 的 `declinedPlugins` 里我们那一条（`ModsInstaller+Decline.swift`）：
这个文件约 400KB、运行中的每个会话都在写，所以不整份重写——只在原文里去掉那个元素（原来分行照缩进分行、只剩空写 `[]`），
其余字节与权限不动；写前核对「结果 == 原文去掉这一条」，并再读一次确认这期间没人改过（改过重来，最多 3 次，仍不行报错）。
测试：假 claude 照真机行为在卸载时记这一条、装回时去掉；`uninstallAlsoForgetsTheDeclineClaudeCodeRecords`（逐字节 + 权限 600）、
`declineIsRemovedFromTheTextWithoutTouchingAnythingElse`（单行 / 多行 / 只剩它 / 删中间 / 没有它）。真 claude
（`MODS_LIVE=1 LiveModsInstallerTests`）：卸载后配置目录里提到我们的文件 = []，`declinedPlugins` 空，装回照常。
变异 4 个：初版 1 杀 3 活——活下来的两处是多余代码（Foundation 原子写本就保留权限、合法 JSON 不会有空元素），已删；
分隔符那处补了「删中间」用例后被杀。「再读一次」与「等价核对」是防竞争 / 防认错格式的保险，没有构造测试。
全量 `swift test` 327 + 70 条全过。
