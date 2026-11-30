# 00: 实验与前提核实

**What to build:** 用脚本驱动一个真实的交互式 Claude Code（装上探测用的 Mods，往本机一个临时 HTTP 接收端上报），把规格「第一张票要先实测的前提」逐条答清楚，证据写回本票。结论推翻规格的，改规格并在本票注明。实验脚本留在仓里，之后每次改 Mods 都要能重跑。

**Blocked by:** None (can start immediately)

**Touches:** 实验脚本（仓内新文件，不进产品构建）；临时的探测 Mods 与本机接收端（实验后清掉）；规格（只在前提被推翻时改）。

**Status:** done（2026-11-29，两轴评审三轮后通过，已合回 main；实验台在 `scripts/mods-spike/`，证据报告在 `../evidence/`）

- [x] 前提 1：Mods 报来的 `session.append.uuid` 与会话文件里对应那一行的 `uuid` 是不是同一个——有并排证据（同一条记录两边的值）。**成立**
- [x] 前提 2：`session.append` 相对 `turn.step` 的触发时机（每块写完就报、一轮结束才报、或别的），含被打断的情形。**每块写完就报**
- [x] 前提 3：会话号 → 进程 → Herdr 终端的反查在真实环境里成立，含 `/clear`、`/resume` 之后，以及同一目录里开着多个会话的情形；Claude 在会话内部用 Task 派出子代理时，有没有事件混进来、长什么样。**反查成立；子代理那一句规格写错了**
- [x] 前提 4：bridge 重启后 Mods 重新报到的可行机制（Mods 侧定时器，或上报失败后重报），实测「重启后多久重新认出」。**靠心跳成立**
- [x] 前提 5：长期安装的具体做法与对称卸载（本地 marketplace + 插件安装，或 Claude Code 设置里的插件键），含「运行中的会话要 `/reload-plugins` 才加载」的实证。**成立**（cache 里的副本卸载后要卸载器自己删）
- [x] `turn.step` 片段的频率与单轮数量级有实测数字（给 Android 端定性能预期用）。
- [x] 实验脚本可重复运行，用法写在票面；实验产生的临时会话、端口、文件已清理（先加载 herdr-core skill 再对接 hc；测试会话按内容确认后精确删除）。
- [x] 结论汇总写在 `## Comments`：每条前提一行「成立 / 不成立 / 部分成立 + 对规格的影响」。

## Comments

**2026-11-29 实施记录**

实验环境：Claude Code 2.1.332、hc 0.1.22、macOS 27.2。用户本机的设置原样生效（Opus 5.5、Code Mode 开、vim 编辑模式、
bypassPermissions、内置的 `cc-plugin-sec-default` 在加载）。测试会话跑在真实的 hc 终端里（`hc run --bg … claude
--plugin-dir <探测 Mods>`），工作目录是一个已被信任的空目录。下文括号里是证据报告（`.scratch/mods-live-channel/evidence/`），
每份都由 `analyze.py` 从那次运行的时间线原样汇总，没有手改。

### 结论（每条前提一行）

| 前提 | 结论 | 对规格的影响 |
|---|---|---|
| 1. `session.append.uuid` 与文件行的 `uuid` 是同一个 | **成立** | 不用改。按 uuid / 消息编号合并的规则照旧 |
| 2. `session.append` 相对 `turn.step` 的时机 | **成立**（每块写完就报）。另有两个新事实：会话文件要晚 0.1–8.7 秒才真写出这一行；被打断的半截会写进文件 | 改了规格「合并规则」：`commit` 用上报里的内容生成、不等文件；「被打断的半截写不写文件」从待定定下来 |
| 3. 反查（含 `/clear`、`/resume`、同目录多会话） | **成立**。但规格里「子代理的上报对不上终端」**不成立** | 改了规格「把上报对到 Herdr 终端」：子代理按 `agentId` 挡；上报带 `HC_TERMINAL_ID`；会话切换时的事件写清楚 |
| 4. bridge 重启后 Mods 重新报到 | **部分成立**：Mods 侧心跳定时器成立（空闲会话最迟一个间隔，正在输出的会话几十毫秒）；只靠「失败后重报」不成立（空闲会话没有上报可重试） | 改了规格「安装与运行」：定下「心跳 + 失败后补报」并写进实测耗时 |
| 5. 长期安装与对称卸载 | **成立**：本地 marketplace + `claude plugin install`；`/reload-plugins` 实证；登记文件逐字节复原，cache 里的副本要卸载器自己删 | 改了规格「安装与运行」：定下安装方式 |
| 片段频率 | 有数字 | 写进规格「从上报到事件的翻译」，给 Android 定预期 |

### 各条的证据

**前提 1**（`00-p12-premise-1-2-and-chunk-frequency.md`「前提 1」）

- 一次运行里 `session.append` 报来 42 条，会话文件里带 uuid 的行 51 行。按 uuid 在文件里找到 32 条，**没有一条 uuid 相同而
  内容对不上**：28 条文字逐块相同；4 条 uuid 相同、只是文件换了种记法（3 条引擎的排队通知在事件里多包了一层
  `<system-reminder>`，1 条 Code Mode 的 REPL 结果在文件里记成 attachment）。
- 报了、文件里没有的 10 条都不是聊天内容：7 条是引擎自己的通知（文件里另有不带 uuid 的 `queue-operation` 行记同一句话），
  3 条是 `/exit` 的回显。
- **文件里的 user / assistant 行 17 行全部都报了**。没被报上来的是 19 行 `attachment`（引擎注入给模型的上下文：技能清单、
  环境、日期……），原因见下面「顺带发现」第 2 条。
- 并排样本（同一条记录两边的 uuid，完整表在报告里）：用户输入 `7e2cbaa0-4466-…`、助手思考 `24fd8e1d-b56f-…`、
  助手正文 `cf73356a-8ad6-…`、REPL 工具调用 `c8f69035-d8fa-…`、工具结果 `19a7a977-508f-…`、系统提示 `6e2beec7-944d-…`
  ——两边逐字符相同。
- 同一条助手消息跨多行时（思考一行、正文一行，文件里 `message.id` 相同）：`msg_011ChXAQiRFN9q61DHPXgJdv` →
  `24fd8e1d`(thinking)、`cf73356a`(text)。这些行的 `session.append` 到达先后和文件行序一致，所以「消息编号 = 第一行记录
  的 uuid」在事件流里同样成立（汇总脚本按数据核对，不是写死的；p5 那次有一组行没报上来，是装 Mods 之前跑的那一轮，
  报上来的行里顺序一致）。
- 形态差别：事件里的 `content` 是「请求携带的形态」——用户输入是块数组 `[{type:"text", text:…}]`，文件里是字符串；
  其余逐块相同。

**前提 2**（同一份报告「前提 2」；直接检查另见 `00-p3-…`、`00-p4-…`、`00-p5-…`）

- 顺序是「流式片段 → 块结束 → `session.append` → 这一请求结束 → 整轮结束」。最后一个片段到 `session.append`
  中位 6 毫秒（最大 23）；`session.append` 到 `turn.complete` 中位 377 毫秒（最大 5.8 秒）。判据：一块报上来
  之后它所属的模型请求还接着跑了 200 毫秒以上——这次运行里有 4 块，所以**每个块一写完就报，不是等请求结束、
  也不是等一轮结束**。思考块在正文开始流之前就报了。
- **会话文件晚写**：`session.append` 到文件里出现这一行，四份报告的中位是 150–350 毫秒，最长 8.7 秒（一个思考块等到
  整段正文输出完才写）。最直接的证据：`next(e)` 落定（「记录已留下」）的那一刻去读文件，三份报告共 123 次，
  只有 8 次文件里已经有了这一行。所以 bridge 生成 `commit` 必须用上报里的内容，不能等文件。
- **被打断**（在第一个正文片段后约 2.5 秒按 Esc）：Mods 依次报 `session.stop`（+71 毫秒）→ `session.append`
  （+81，助手正文，196 字，就是打断前流出来的全部文字）→ `session.append`（+102，引擎的一行提示
  `[Request interrupted by user]`，门是 `note`）→ `turn.complete`（+108，`isAborted: true`、`reason: aborted`）。
  文件里：那 196 字作为一条助手消息落盘了，同一条消息的思考行这时才一起写出（它在打断前 2.5 秒就报了）。
  打断那一刻在途的上报立刻以 `user-cancel` 失败（0–2 毫秒）。

**片段频率**（同一份报告「turn.step 片段的频率与数量级」）

- 正文片段：间隔中位 50 毫秒、p90 约 60、最大 481；每段中位 3 个字符、p90 7、最大 12；同一毫秒内很少并发（五份
  报告里共 2 次、每次 2 段：p4 的 S0、打断场景的 E2）。
- 各轮的速率：一轮 607 字的回复 = 198 段 / 12.1 秒（约每秒 16 段），一轮 289 字 = 76 段 / 5.7 秒（约每秒 13 段），
  合计每秒约 13 段；很短的轮次按「段数 ÷ 请求用时」算会偏低——打断场景里有一轮 22 段正文挤在最后约 1 秒里，
  但请求用时 2.8 秒（开头有一段不出正文的时间），算出来只有 8 段/秒。
- 工具调用的入参 14 段 / 60 个字符；每个模型请求另有 4–9 个不透明的 `engine` 片段和 1 个 `stop`（不用转发）。
  最长的一轮 13 秒，期间 Mods 一共上报 215 条。
- 思考片段：这台机器的 Opus 5.5 下 thinking 片段正文是空的（只有签名），落盘的思考块也是空的。

**前提 3**（`00-p3-reverse-lookup.md`「前提 3」）

- 同一目录两个会话：各有一个进程文件；实验台里的 Python 镜像和产品里的 `pids(forSession:)`（编成 `pids` 命令一起跑）
  每次结果一致；按前台进程号对到的终端，和 Mods 自己报的 `HC_TERMINAL_ID` 一致。
- `/clear`：Mods 报 `session.end`（`reason: clear`）；139 毫秒后进程文件改写成新会话号（每 50 毫秒看一次，两次改写
  读到的都是完整的新内容）；Mods 的下一次上报在 414 毫秒后带新会话号；之后 10 秒内新的 `session.start` 是 0 次。
  旧会话号立刻就查不到了。更早一次运行里这三个数是 38 毫秒和 2.2 秒——隔多久取决于离下一次上报（心跳）多远。
- `/resume <旧会话号>` 直接可用（不进选择器）：`session.end`（`reason: resume`）→ 144 毫秒后进程文件改回去 →
  下一次上报 351 毫秒后带出目标会话号。注意事件里的 `sessionId` 和 `resume.id` 是**同一个号——被离开的那个会话**
  （回来用的），`/clear` 和 `/resume` 都这样；目标会话号不在事件里。
- **子代理**：让 Claude 用 Task 派一个子代理，Mods 报 `agent.spawn`（`general-purpose`），然后这个子代理的
  `turn.start`、`turn.step`（含片段）、`session.append`（user / assistant / system 行都有）、`turn.complete` 全都报上来了
  ——`$.session.id()` 就是**主会话号**，终端也是主会话的，只是每条带一个 `agentId`（片段本身不带，是 Mods 从所属
  请求上抄的）。它的行写进 `<会话号>/subagents/agent-<id>.jsonl`（这次 253,636 字节，任务只是算 17×23），不进主会话文件。
- 同一会话两个进程：第三个终端用 `claude --resume` 打开第二个会话的会话号，不弹框；`pids(forSession:)` 返回两个
  进程，两个终端都匹配，两个 Mods 都报同一个会话号。
- 全部 `/exit` 之后进程文件消失，反查为空。

**前提 4**（`00-p4-re-report-after-restart.md`「前提 4」）

- 心跳用 `$.clock.every(5000)`：实测间隔 5001–5003 毫秒。空闲时、一轮里跑 9 秒工具时、`/clear` 之后都照常；
  `/clear` 之后心跳带的是新会话号。
- **空闲会话**：接收端（相当于 bridge）停 8 秒、同端口重启 → 1.96 秒后心跳报到（上限就是一个间隔）。停机期间
  心跳的失败是 `ECONNREFUSED`，1–2 毫秒就返回。
- **正在输出的会话**：停 4 秒 → 重启后 46 毫秒下一段就报上来了，接着补一声 `resync` 报到。停机期间 81 条片段上报
  全部丢失（每条 0–4 毫秒内失败），流式输出不受影响，也不重发。
- **换端口重启**：心跳每次都重读配置文件，3.96 秒后报到新端口——端口不必固定。
- **上报不能卡在流式路径上**：让接收端每条正文片段的上报慢 1.5 秒，「发完才放下一段过去」时每段正文都晚 1.5 秒
  （整轮 4.5 秒，正常 1.6–3.2 秒）；不等上报时片段间隔照常（89 毫秒）、整轮 1.4 秒，后台排队的 8 条在钩子返回后
  仍全部发完、没丢。

**前提 5**（`00-p5-install-and-uninstall.md`「前提 5」）

- 做法：建一个本地 marketplace 目录（`.claude-plugin/marketplace.json` + `plugins/<名字>/`），`claude plugin marketplace
  add <目录>` → `claude plugin install <名字>@<marketplace>`，都带 `--json`，非交互、不弹确认。它动了四处：
  `~/.claude/settings.json`（多 `enabledPlugins` 和 `extraKnownMarketplaces` 各一条）、`plugins/known_marketplaces.json`、
  `plugins/installed_plugins.json`、新建 `plugins/cache/<marketplace>/<名字>/<版本>/`（插件文件的一份副本）。
- **Mods 目录是原地加载的**：会话里 `$.plugin.root` 指向 marketplace 下的源目录，不是 cache。改了源文件之后新开的
  会话立刻是新版本（不用重装、不用 `claude plugin update`），已经开着的会话要 `/reload-plugins`。
- **运行中的会话要 `/reload-plugins` 才加载**：装之前就开着的会话，装完先跑一轮——Mods 零上报；敲 `/reload-plugins`
  后 1.4 秒报到（`session.start` 那一声）。装之后新开的会话不带任何参数就加载。
- **卸载**：`claude plugin uninstall` 再 `claude plugin marketplace remove`，之后三个登记文件和实验前**逐字节相同**，
  卸载后新开的会话不再上报。但 **cache 里那份副本不当场删**：盯 10 秒仍在，只是多了个 `.orphaned_at` 标记
  （先 uninstall 再 remove、只跑 remove，两种都一样；更早一次运行里它当场就没了）。卸载器得自己删这个目录。
- 另一种做法也量了：只往 `settings.json` 的 `env` 里写 `CLAUDE_CODE_PLUGIN_DIRS`，同样能加载、同样逐字节复原。
  它按 `--plugin-dir` 的方式加载（官方口径：目录原地加载、改动热重载），不如 marketplace 正规，没选它。
- **「某某 mod 的 session.append hook was skipped」那行提示能避开**：Claude Code 会在会话里显示并写进记录
  「herdr-spike-probe: its session.append hook was skipped…」。把 `session.append` 改成按门匹配着订阅
  （`prompt` / `response` / `tool-result` / `queue` / `delivery` / `command` / `notice` 七个钩子）之后，同一轮里
  这类提示从 4 条降到 0 条，聊天内容照常都报。

### 顺带发现（不在本票范围，由用户决定要不要开票）

1. **手机上的「打断」在 vim 编辑模式下第一次点很可能没反应**（`00-esc-interrupt-in-vim-mode.md`）。用户设置是
   `editorMode: vim`，一轮回复从 INSERT 模式开始时，按一次 Esc 只退出 INSERT、不打断——入库的复现场景 `esc` 里：
   `hc interrupt` 一次，回答 `still_working`，Mods 没收到 `session.stop`，输入框上的 `-- INSERT --` 消失；单次
   `hc keys esc` 同样没停；连按两次一次就停（`isAborted: true`）。此前用临时脚本试的 5 个会话结论相同。
   bridge 的 `Interrupt` 走的是 `HcChatSource.swift` 的 `terminal.interrupt`（单次 Esc）。实验台里打断一律按两次。
   **用户 2026-11-30 决定不处理**（原话「部署，除了 vim 模式」）：bridge 的 `Interrupt` 保持单次 Esc，不另开票。
2. **内置的 `cc-plugin-sec-default` 会让 Mods 看不到一部分行**。它排在所有用户装的 Mods 前面，`attachment`、
   `hook-context`、`compaction`、`tool-message`（Skill 工具的结果）这几种门的 `session.append` 被它越过，后面的
   Mods 收不到（它的 README 写明了这是设计）。对聊天内容的影响只有一条：Skill 工具调用的结果预览在实时里缺，
   重开或重连后由历史补上。已写进规格。
3. `session.append` 在会话启动时就先为几条元记录触发，**早于 `session.start`**——Mods 读配置不能只在 `session.start`
   里做一次，要能懒加载（探测 Mods 第一版就在这里漏了 5 条）。
4. `turn.step` 的片段本身不带 `agentId` / `turnId`，只有每个请求开头的 `turn.step` 事件上有；Mods 得从那里抄到
   每个片段的上报上。
5. `$.http.fetch` 没有超时选项（只有内置 30 秒上限）；另有 `socketPath` 选项可以走 Unix 域套接字（和现有的权限确认
   hook 同一种通道），02 如果想免端口可以考虑，本票没试。
6. `$.session.info()` 直接给出 `transcriptPath`；`$.env.get('HC_TERMINAL_ID')` 能读到所在 hc 终端号。

### 用法与清理

- 用法（细节在 `scripts/mods-spike/README.md`）：

  ```sh
  python3 scripts/mods-spike/spike.py run <场景> --cwd <已被 Claude Code 信任的目录> [--hello-ms 5000]
  python3 scripts/mods-spike/analyze.py "$TMPDIR/herdr-mods-spike-<时间>" --out 报告.md
  python3 scripts/mods-spike/spike.py cleanup "$TMPDIR/herdr-mods-spike-<时间>" [--yes]   # 先只列，确认后加 --yes
  ```

  场景：`plumbing`（只验管路）、`p12`（前提 1、2 与片段频率）、`p3`（前提 3）、`p4`（前提 4，要带
  `--hello-ms 5000`）、`p5`（前提 5）、`esc`（打断那个附带发现的复现）。只用 Python 标准库。每改一次 Mods，至少重跑
  `p12` 和 `p5`。
- 清理记录（当时的现场核对，原始时间线没入库、事后无法重验；要重验就再跑一遍 `plumbing` 加 `cleanup`）：hc 里
  52 个 `spike00-*` 终端（各次运行时间线里的启动记录之和）全部退出并删除；接收端只绑 `127.0.0.1` 的随机端口，
  都已关闭；60 个测试会话留下的 228 个文件 / 目录（会话记录、`session-env`、草稿目录、claude-mem 的标记）按会话号
  精确删除，删后按会话号在 `~/.claude` 和 `/private/tmp/claude-501` 下复查为零，会话目录与实验前逐项一致；临时
  工作目录已删；`settings.json`
  和两个插件登记文件与实验前逐字节相同；p5 留在 cache 里的副本由实验台自己删掉。
- 留下的两处痕迹，都没动：`~/.claude/history.jsonl` 里有测试时敲的提示（136 行，带测试会话号；正在运行的 Claude Code
  会话在往这个文件里追加，改写它有风险，而且这些行只在已删除的临时目录里按上箭头才会出现）；
  `~/.claude.json` 里那个临时目录的条目本来就有，只是更新时间被刷新了。

### 给后面几张票的输入

- **01（协议）**：Mods → bridge 的上报至少带会话号、终端号（`HC_TERMINAL_ID`）、`agentId`（没有就不带）、事件名；
  报到（hello）带会话号、工作目录、加载位置。
- **02（bridge 端到端）**：`commit` 用上报里的内容生成；用户输入的 `content` 是块数组；带 `agentId` 的上报丢弃；
  会话切换靠 `session.end` 加「上报的会话号变了」（事件里没有目标会话号）；门是 `note` 的
  `[Request interrupted by user]` 不显示成用户发言；片段按固定节流转发（间隔由 02 定）。
- **04（安装器与 Mods）**：本地 marketplace 放在 bridge 配置目录下；装 = `marketplace add` + `install`，卸载 =
  `uninstall` + `marketplace remove`，然后把 cache 里剩下的副本目录删掉；心跳间隔定了就能算出重启后最迟多久认出，
  bridge 也可以凭「连续几个间隔没心跳」判断 Mods 掉线；片段上报不等待；`session.append` 按门匹配；配置懒加载，
  且每次心跳重读（换端口不用重装）；重新报到时带上进行中各块的全文。
- **05（思考与用户消息）**：Opus 5.5 下思考片段是空的，界面上要有「没有思考内容」时的样子；用户输入的
  `prompt.submit` 比那行记录的 `session.append` 早约 120 毫秒。
- **07（光标与被打断）**：`session.stop` 到 `turn.complete` 约 40 毫秒；打断后正式消息取代进行中的块，文字不变。

### 评审记录

项目版 `/code-review` 两轴（规范轴、规格轴）各跑三轮才通过，评审员的发现都已返修：

- 第一轮（均 COMMENT）：规范轴指出汇总脚本的结论句写死、清理命令不校验会话号（空串会按通配删整棵 `~/.claude`）、
  退出兜底调了不存在的方法、前提 5 的收尾不先卸载且原设置只在内存里；规格轴指出票面把 `/resume` 的 `resume.id`
  写反了、规格新旧两句矛盾、几处数字在证据里查不到。其中最要紧的一条是**「进程文件改写那一瞬是 0 字节」**——
  那是汇总脚本读了不存在的字段得出的假事实，重跑后的结论是读到的都是完整的新内容。
- 第二轮（均 COMMENT）：规范轴指出返修里新带进一个错误（前提 5 场景里第四个会话退出时调错了变量）和两处仍写死
  的结论；规格轴指出打断报告把后两个被打断的回合配到了第一个的停止事件上、几处数字的口径不对。
- 第三轮（均 APPROVE）：剩余的小项（判据按「请求结束」比、清扫只认非仓库目录、一句自相矛盾的话）顺手改掉。

留给后面几张票的做法：票面里每个数字都要能在证据报告里找到那一行；结论句由数据比较得出，不写死；
「模拟故障」要先证明故障真的发生了（模拟 bridge 停机时没掐掉长连接，整组数字作废过一次）。
