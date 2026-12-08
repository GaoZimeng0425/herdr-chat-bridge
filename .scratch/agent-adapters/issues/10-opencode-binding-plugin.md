# 10: opencode 对号插件

**What to build:** Mac app 自动装一个很小的 opencode 界面插件，装上即生效、不用重启会话；它只做一件事：报「这个终端里现在是哪条会话」，
切换会话时再报。bridge 的 opencode 适配器据此对号，空闲的 opencode 会话也对得上。

来源：`.scratch/agent-adapters/spec.md`（opencode 适配器的对号）。

**Blocked by:** 09（omp 提问）——安装器、上报入口分流、适配器登记处都是 omp 那几张立起来的，且用户定了先 omp 后 opencode。

**Touches:** opencode 界面插件源码；安装器（复用 omp 探头那一套）；上报入口分流；opencode 适配器的对号。

**Status:** done（2026-12-08 合并部署：ff 到 `cbd9088`——代码 `c2cda9f` + `2c9c970` + `7e4eda9` + 评审返修 `50056ee` + Android 文案 `350444d` +
评审补修 `cbd9088`；用户眼验时的日志修复 `0f9e8c9`；bridge 02:06、02:21、11:08 三次从 main 部署；插件 0.1.0；APK 02:10 从 main 出，
手机 `1bef2518` 10:40 已装、Pad 没连没装；部署租约归 main）

- [x] 插件装在 opencode 界面插件的发现位置（子目录）；卸载对称；不写 opencode 的配置 —— `~/.config/opencode/plugins/herdr-chat-bridge/`，
  真机上落盘的三个文件与仓库逐字节相同，`opencode.json` 的时间戳没动
- [x] 上报带：agent 种类、插件版本、opencode 版本、终端号、进程号、会话号；新建、恢复、切标签时再报
- [x] 实验先行：确认插件在每次切换会话时都能拿到新的会话号（结果写在票面）—— 见下面「实验结论」
- [x] 空闲的 opencode 会话也能对上号（本票的核心场景）；hc 状态里带的会话号只作核对，不一致时记日志、以插件为准
- [x] 没报到 → 手机显示 opencode 的提示；一报到自动重开（此票之后内容在 11 起才有，可见结果是提示消失）—— Mac 侧在这张票，
  Android 的自动重开是 05 做的；提示文案顺手改了（见「设计」最后一条）
- [x] 热重载：装上或升级插件后，已开着的 opencode 会话不用重启就报到 —— 真机上两种都见到了（见「真机核验」）
- [x] opencode 升级后插件仍被加载；失效时把版本与现象记在票面 —— 真机上 2.4.3、2.4.4 两个在跑的界面都加载并报到，磁盘上装的
  是 2.4.5（实验用的就是它）；三版的相关源码逐字相同
- [x] 回环用例 + 真机：对着现在那条空闲的 opencode 会话，手机上从提示变为可打开 —— 回环 31 条；真机上以手机的身份经 gRPC 打开
  两条都是「正常」（之前是「没报到」）；手机 12-08 10:40 已装上 APK，真手机上的眼验待用户

## Out of scope

- opencode 的历史（11）、实时内容（12）、审批与提问（13）：这张票对上号之后手机上还是一条空会话。
- 安装器跟着 `XDG_CONFIG_HOME` / `OPENCODE_CONFIG_DIR` 走：落点固定是默认配置目录（本机没设这两个变量）。
- 没对上就挂着的流在终端结束后要不要结束：维持与 omp 相同（不结束）。
- 「界面有没有因这个插件报错」的自动核验：opencode 界面那一半的加载不写日志文件，只能看屏幕。

## Comments

### 实验结论（先做的，2026-12-07 夜 – 12-08 凌晨；opencode 2.4.5 的真界面，隔离环境：临时 HOME + 各 XDG 目录 + `--standalone`（私有服务、随界面退出），假模型）

**换会话没有事件可订阅，只能轮询「当前路由」。** opencode 换会话——发出第一句（会话号这时才生成，`ses_` + 26 个字符）、`/new`、
`/sessions` 里选一条、切标签页、启动时的 `--continue` 与 `-s`——只改它界面内部的当前路由（`context.ui.router.current()`：首页
`{type:"home"}`，或一条带会话号的会话 `{type:"session", sessionID}`）。插件隔 300 毫秒看一眼，变了就报。

在真界面上逐项走过（正式版插件，报到打到临时的监听器上）：

| 操作 | 插件看到的路由 | 结果 |
|---|---|---|
| 启动（停在首页） | 首页 | 加载后约 50 毫秒内报到，会话号空 |
| 发出第一句 | 一条会话（新号） | 0.4 秒内报到新号 |
| `/new` | 首页 | 报空号 |
| `/sessions` 里选一条 | 那条会话 | 报所选的号 |
| 切标签页（`alt+down` / `alt+up`；`C-Tab` 在 tmux 里发不出去） | 那条会话 | 报切过去那条的号 |
| `opencode --continue` | 先占位 `dummy`、再最近一条 | 占位不当真，报最近那条 |
| `opencode -s <id>` | 那条会话 | 启动就报它 |
| 两个界面同时开着 | 各自的路由 | 各报各的终端号 |

**热重载是真的，而且比想的更勤。** opencode 监听着 `plugins/` 目录与插件目录（防抖 100 毫秒）：目录里有任何文件被写，它就卸掉旧实例
（调 `setup` 返回的收摊函数）、加载新的、再调一遍 `setup`。Bun 下本地插件的「版本」是一个自增的代数，所以每次都会重新激活。
运行中改 `tui.js` → 收摊 + 重新加载 + 立刻报到，界面上不报错；卸载即收摊、装回即报到。代价：bridge 重写 `endpoint.json` 也会触发
一次重载，所以收摊必须收干净（定时器清掉、手上的发送回来后不再续排）。

**要带一个给服务端看的空壳。** opencode 的本机后台服务扫的是同一个 `plugins/` 目录，只有界面入口（`tui.js`）的目录被它记一条
`LoadError("Plugin entrypoint not found")`（源码 `core/src/plugin/module.ts:120-124`）；界面对「新失败的服务端插件」会弹一条提示
（`tui/src/plugin/context.tsx:556-579`——这条提示我没在屏幕上抓到，失败记录是读源码实证的）。所以插件目录里带一个什么都不做的
`index.js`。

**发现位置与模块形状**（2.4.3、2.4.4、2.4.5 三版的 `packages/tui/src/plugin/{discovery,watch,context}.ts(x)`、
`packages/plugin/src/host.ts`、`core/src/plugin/module.ts` 逐字相同）：界面只扫全局配置目录（`~/.config/opencode`，设了
`XDG_CONFIG_HOME` / `OPENCODE_CONFIG_DIR` 就是那里）下 `plugins/` 的子目录，以及项目里的 `.opencode/plugins`；界面入口 `tui.*`，
服务端入口 `server.*` / `index.*`；模块 = default export `{ id: 非空字符串, setup: 函数 }`，`setup` 返回的函数是收摊。

**运行环境**：插件与界面同一个进程（原生 `import()`，没有沙箱），`process.env.HC_TERMINAL_ID`、`process.pid`、全局 `fetch` 都可用。
用户机器上两条 opencode 界面直接挂在 hc 终端的 shell 下（`HC_TERMINAL_ID=t1rm` / `t1sy`），没设 `XDG_CONFIG_HOME` /
`OPENCODE_CONFIG_DIR`。标签页默认关着（检测到 `HC_TERMINAL_ID` 时关；`cli.json` 里 `tabs.mode: "on"` 才开）。

**一次没复现的异常**：有一回启动后那一声 start 没到监听器（之后 4 次启动每次都恰好一声）。按设计 15 秒内的心跳会补上；没查明原因，
真机核验时留意 bridge 日志。

**实验手法**（下次可照搬）：临时 HOME + `XDG_CONFIG_HOME` / `XDG_DATA_HOME` / `XDG_STATE_HOME` / `XDG_CACHE_HOME` 全指到临时目录 +
`opencode --standalone`（私有服务随机端口、随界面退出）；服务发现只读 `$XDG_STATE_HOME/opencode/service.json`，绝不会连到用户那个
后台服务上；空配置目录直接进主界面；假模型 = `opencode.json` 里 `provider.opencode.options.baseURL` 指向死端口。

### 设计（据上面的结论定；实现细节见技术方案 §7.13）

- **线上格式不另起一套**：沿用 `ProbeHello` v1。只多定一条约定——**`sid` 为空串 = 这个终端现在不在任何一条有编号的会话上**
  （刚 `/new`、停在首页、`--continue` 的占位 `dummy`）。不报的话手机会一直挂着上一条会话。omp 的报到遇到空会话号照旧不认。
- **对上但还没有会话号**：算对上了，适配器状态「正常」、整串为空（它确实还没有内容）；与 omp 05 → 06 之间的做法一致。
  10 之后、11 之前，有历史的 opencode 会话在手机上也会是空会话。
- **插件怎么报**：加载时一声 `start`（`seen` 在 `setup` 里就取当前路由，启动后不会又报一声换会话）；每 300 毫秒看一眼路由，
  变了报 `switch`；每 15 秒心跳；没送到 2 / 4 / 8 秒重试、封顶 15 秒。没读到终端号、没读到 `endpoint.json` 时不发。
  等着的那一声只留一条（轮到发时读的都是「现在」的会话）；回包在路上时来的换会话另排一条。
- **对号规则只有一份**：从 `OmpAdapter` 抽出 `CheckInBook`（终端号必带、要在 hc 表里、前台进程说了算、第一次对上与换会话结束
  开着的流、丢弃的报到同一件事只记一次）。omp 的用例一条没改、串行全绿。
- **hc 的会话号只作核对**：`HcTerminal` 多带 `recordIds`（状态事件与快照里都留）。对不上记一笔日志、以插件为准；同一件事只记一次。
- **带一个 `index.js` 空壳**：理由见实验结论。真机上 opencode 的后台服务加载它 0 次失败。
- **安装器**：`ProbeInstaller` 多三个按 agent 给的参数（入口文件名、日志里的叫法、升级后的重载说明），不另写一个；落盘先
  `index.js` 后 `tui.js`、卸载倒着来。`ProbeKind` 从枚举改成一张表，Mac app 里不再每个地方 switch 一遍。
- **Android 的提示文案顺手改了**（评审规格轴也提了）：原来是「确认 opencode 的本机服务在运行，或重开这条会话」，那是靠 hc 状态
  对号那个年代的提示；现在「没报到」几乎都是插件没装。改成「在 Mac 菜单栏确认装着 opencode 插件（装上后不用重启 opencode、
  自动接入）；仍没接上就确认 opencode 的本机服务在运行」。只改文案、不加测试（用户规定）。

### 实施（2026-12-08）

- **`c2cda9f`** omp 与 opencode 共用一份对号簿记：`CheckInBook` + `OmpAdapter` 迁移 + `ProbeHello.parse` 收空会话号（omp 自己的
  `ingest` 仍拒）+ 回环测试共用的 `StreamBag` / `Seen` 挪到 `LoopbackStreams.swift`。这个提交单独检出也是好的：176 条 / 11 套件全绿。
- **`2c9c970`** opencode 对号：`probes/opencode/`（`tui.js`、`index.js`、`probe.json`）、`OpencodeAdapter`、`ProbeInstaller.opencode`、
  `HcTerminal.recordIds`、三套测试。
- **`7e4eda9`** Mac app 接线：`BridgeRuntime` 登记 `OpencodeAdapter`、上报入口分路、启动时装插件、菜单多一项；`build.sh` 打包校验。
- **`50056ee`** 评审返修（规范轴 P2）：插件 `setup` 里取当前路由的那一下没兜住。
- **`350444d`** Android 提示文案。
- **`cbd9088`** 评审补修（四条 P3）：终端结束时结束开着的流；报到的队列不堆积；等待时限的用例；`sessionId(for:)` 标明给测试看。
- **测试**（都要本机的 bun）：回环 `OpencodeProbeLoopbackTests` 16 条（真上报入口 + gRPC 客户端）；真脚本
  `OpencodeProbeScriptTests` 15 条（实验台 `opencode_probe_harness.mjs` 照 opencode 界面的方式加载仓里这份 `tui.js`：假的宿主
  上下文、定时器与网络，报到打到真入口）；安装器 `OpencodeInstallerTests` 6 条；`TerminalTableTests` 加 2 条（`recordIds`）。

### 两轴评审（合并前一次，Standards + Spec 并行；没有 P0 / P1，按规矩没另开复审）

- **规范轴**：无硬违规；用词对得上 GLOSSARY、与 omp 邻居的注释密度和日志口吻一致。P2（判断题）一条：`tui.js` 里
  `let seen = current()` 在 try 之外——宿主的取路由函数要是抛了，`setup` 跟着抛，opencode 会在界面上报插件失败。P3 三条：
  回包迟迟不来时换会话的报到会越排越多；`sessionId(for:)` 只给测试用却没标明；两个适配器的 `open` 有八行左右的样板
  （各 actor 一份，没动）。五项点名的核查（插件的异常路径与输出、`CheckInBook` 抽取前后等价、核对日志不刷屏、安装器的写入与
  卸载顺序、`BridgeRuntime` 的三处文案与生命周期对称）除上面那条 P2 外都没问题。
- **规格轴**：没有缺的、没有越界的（服务端空壳、共用簿记、`recordIds` 都判为必要的工程决定），测试断言是真的。P3 三条：
  终端结束时 opencode 开着的流被直接丢掉、既不结束也没交代（omp 那边会给流发「终端没了」）；Android 的提示文案与新语义对不上；
  「等回包太久当没送到」这条防线因为实验台把时限桩掉了、没有用例。
- **返修**：P2 与第一条 P3 在合并前修（P2 先写会红的用例）；其余 P3 在合并、部署之后修（用户规矩：评审过了先交付）。

### 真机核验（2026-12-08 02:06–02:25，合并部署之后；探针是临时的，用完已删）

- **装上即报到（02:06 第一次部署）**：bridge 启动后同一秒里——`opencode 安装器：已装进 opencode（插件 0.1.0）`、
  `终端 t1sy 对上了会话 ses_dbfde73a8ffeBqPAaoc6X3HfgC … opencode 2.4.4`、`终端 t1rm 对上了会话 ses_dc3e54e93ffenuUB5SMYi2A7yw … opencode 2.4.3`。
  这两条 opencode 是 12-04 16:17 与 12-03 12:50 起的，一直没重启。
- **升级也报到（02:21 第二次部署，带上评审补修）**：`opencode 安装器：插件已更新到 0.1.0（已开着的 opencode 不用重启，约一秒内重新加载）`，
  同一秒两条重新对上——bridge 刚重启、簿记是空的，这一行只能是插件重新加载后报的。
- **以手机的身份打开**（临时 gRPC 探针对已部署的 bridge，带口令开 `OpenProjected`）：`t1rm`、`t1sy` 首条整串都是
  `adapter_state = OK`、0 条、`more = false`；流开 20 秒（第一次部署后）与 40 秒（第二次部署后）都跨过心跳、没有被结束。
- **opencode 自己的日志**（`~/.local/share/opencode/log/opencode.log`）：后台服务（`serve --service`）加载
  `plugins/herdr-chat-bridge` 累计 9 次、0 次失败。两个界面进程自始至终是原来那两个进程号。
- **顺带看到的、与本票无关**：你自己装的 `~/.config/opencode/plugin/nemonotch-notify.ts` 自 11-04 起每次加载都失败
  （`Plugin must export a default definition with an id and an effect or setup function`，394 次里 394 次）。我们写 `plugins/`
  目录时它会跟着被重新加载一次，所以日志里紧挨着我们的插件有它的失败行。
- **没验的**：真手机上打开看（手机 `1bef2518` 12-08 10:40 已装上 APK：装时应用不在前台、没抢前台、应用数据保留；眼验待用户）；界面有没有因这个插件弹提示（看不到屏幕）；`/new`、`/sessions`、切标签页在真机上没按过
  （只在隔离实验里；标签页在真机上默认关着）。

### 用户在手机上试的时候看到的（2026-12-08 上午；手机 `1bef2518` 10:40 装上 APK）

- **发的话到得了 opencode**：用户在 Herdr 里新开一条 opencode（`t1yg`，2.4.5），从手机发第一句。日志：`终端 t1yg 对上了，现在
  不在任何一条有编号的会话上` → 21 秒后 `会话从（还没有编号的新会话） 换成了 ses_dac7…`（= opencode 收到了、开跑了），那一轮跑完。
  手机端日志里没有我们应用的报错。发的话走与 Claude 相同的键入路径，不经适配器——10 之前发不了只是因为「没报到」的提示页没有
  输入框。**但那句不会显示在手机的会话里**（适配器不登记「待落盘的发送」、没有历史），看起来像没发过：已补进已知边界，11 起才有。
- **日志误报（已修，`0f9e8c9`，11:08 第三次部署）**：同一时刻日志记了 `hc 报终端 t1rm 在忙 / 等人的会话是 ses_dac7…，插件报的
  当前会话是 ses_dc3e…，对不上` 与 `t1sy` 的一行——那条会话明明在 `t1yg` 上。原因：opencode 的界面共用一个后台服务，一条会话在忙，
  每个界面终端的 hc 记录里都会列它。修法：列的恰好是别的终端对上的会话时不算对不上，只有谁都没对上的会话才记。先写会红的回环用例
  （`aBusySessionFromAnotherTerminalIsNotAMismatch`，修复前记两笔）再修；定向回归 205 条 / 14 套件绿。功能本来就不受影响（以插件为准）。
  这次没另开评审：改动约十行、只影响一行日志，用例先红后绿。
- **第三次重启重新对上用了 5–8 秒**（前两次同一秒）：`endpoint.json` 11:08:16 重写；opencode 日志里三个界面 16.4–16.8 秒就做完了
  插件重载；报到的「对上了」却记在 21 秒（`t1yg`）与 24 秒（`t1sy`、`t1rm`）。差值像「第一声 2 秒超时、隔 2 秒重试」。适配器取终端
  读的是本地表（不发 hc 请求），所以慢的不在那一步；多半是 bridge 刚起来那一两秒两头都忙（Mods 集中重报、界面刚做完重载）。
  没深究——重试起作用了，最坏还有 15 秒心跳兜底。技术方案里原先「bridge 每次重启都立刻重新对上」的说法已改准。

### 收尾验证（2026-12-08，定稿代码 `cbd9088` 上）

- **Swift 全量** `swift test --no-parallel`：75 + 665 = **740 条全绿**（86 个套件，`exit=0`）。比 09 收官时的 701 条多 39 条，
  都是这张票的（回环 16、真脚本 15、安装器 6、终端表 2）。
- **Android**：只改了一句提示文案；Kotlin 编译过、`:app:assembleDebug` 出包（02:10）。没跑 Android 全量（文案改动不加测试，用户规定）。
- **变异 4 条全部被杀**（评审补修的四条新用例各对着一条）：终端结束时流不结束；队列堆到两条以上；路上来的换会话被吞；
  去掉报到自带的等待时限。第一条的脚本错报过一次「存活」（见下面的失误）。
- **定向回归**（评审补修之后）：`Omp|Opencode|ProbeInstaller|TerminalTableTests|AdapterDispatchLoopbackTests|ModsIngest`
  241 条 / 16 套件全绿。
- 真机（协议层）的结果与没验的见上一节。

### 这张票里的失误（都当场发现并改正，记下来免得再犯）

- **新用例的基线数错**：「旧实例在路上的那条回来后不续排」那条用例数的是实验台记下的全部「排定时器」事件，旧实例启动时那条本来
  就在账上。同时暴露出实验台的 `hold` 是全局开关——重新加载后新实例的报到也被攥住，用例白等 5 秒才往下走。改成「只攥下一条」。
- **场景写错**：「断线期间报到不堆积」的第一版用「bridge 连不上」当背景——那种情况请求是立刻失败的，每次换会话都是入队即发，
  队列根本不会堆。先跑红才看清真正会堆的是「一条报到的回包迟迟不来」那个窗口，用例重写。
- **真实落点没有用例钉**：安装器的用例都在沙箱的假 home 里验，产品工厂里写死的那条 `~/.config/opencode/plugins/…` 没人断言
  （omp 的也一样）。自查发现后补了一条只读用例。
- **zsh 变量不分词**：`G="git -c user.name=… -c user.email=…"; $G add …` 把整串当成一个命令名，三个提交一个都没成；而后面的
  `git log` 照常输出，差一点没看出来。带参数的命令要用函数（`G() { git -c … "$@"; }`），不能用变量。
- **变异脚本报了一条假「存活」**：第四条的锚点缩进写错，变异没应用、跑的是原代码。脚本要在应用变异时打印一句确认，
  看到「存活」先核对变异到底改上了没有。
