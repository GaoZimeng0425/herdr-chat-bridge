# 05: omp 探头：装与报到

**What to build:** Mac app 启动时自动把 omp 探头装进 omp 默认配置的扩展发现目录，菜单栏能卸载（卸载过就不再自动装，与 Mods 同一个规矩）。
omp 会话一启动，探头就向 bridge 报到「这个终端里是哪条会话」并带心跳；换会话时重新报到。装了探头但还没重启的 omp 会话，手机上显示
「这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入」；重启后提示自动消失。

来源：`.scratch/agent-adapters/spec.md`（探头与上报通道、omp 适配器的对号）。

**Blocked by:** 02（手机认得出 agent——提示行）；04（中立行·实时侧——共用实时会话台与会话数据接缝的接线）。

**Touches:** omp 探头源码（报到、心跳、换会话）；Mac app 的探头安装器与菜单（把 Mods 那一套推广到多个探头）；上报入口按 agent 分流；
omp 适配器的对号与「没报到」状态；实时会话台的等待对号。

**Status:** done（2026-12-04 晚收官：代码 `b551fbf` + `324f27b` + `d42ad7a`，两轴评审各一轮、返修 `df886ad` + `5393553`，
ff 进 main；22:08 从 main 部署 bridge（探头已装进 omp、核验过）；APK 从 main 出，Pad 当时没连、没装；真机眼验留用户）

- [x] 探头装在 omp 默认配置的扩展发现目录；不写 omp 的配置文件、不碰审批设置；卸载对称（文件与入口配置都清掉）
- [x] 安装器行为测试：落盘位置、入口配置、升级、卸载、卸载过不再自动装；探头脚本做语法检查
- [x] 报到带：agent 种类、探头版本、omp 版本、终端号、进程号、会话号、会话文件路径；带心跳；`/new`、`/resume`、fork 后重新报到
- [x] 上报只走本机回环、带口令；事件回调里不等网络（Mods 票 00「片段上报不能 await」的老教训）
- [x] bridge 重启后 60 秒内，开着的 omp 会话靠心跳重新对上，不需要用户操作（真脚本回环验的；真机未验）
- [x] 没报到 → 手机显示重启提示；一报到，这条流以「会话换了」结束、手机**自动**重开、提示消失（此票之后内容仍为空，历史在 06）
      （bridge 侧回环验的；手机侧的自动重开是本票补的——见「两轴评审的返修」；真机画面留用户）
- [x] 终端号取自探头自己进程的环境；认不出终端的报到被丢弃并记日志，不影响别的会话
- [x] 回环用例：报到、心跳、换会话、没报到 → 提示；Swift 全量 `--no-parallel` 绿（531 条）、Android 全量单测绿（566 条）
- [ ] 真机：Mac app 重部署后 omp 装上探头；手机上 omp 会话的提示按上面出现与消失

## Out of scope

omp 的多套 profile、显式配置了扩展列表的 omp（spec Out of Scope）。

## Comments

### 实施记录（2026-12-04）

- **先核实的 omp 事实**（v19.4.3，包内带 TS 源码，逐条对了出处）：
  - 发现：`~/.omp/agent/extensions/` 无条件扫描，不看 config.yml 有没有 `extensions:` 键；只认 `*.{ts,js}`、`*/index.{ts,js}`、
    `*/package.json`，一层，不递归；点文件与 `.mjs` / `.cjs` 不认，`.d.ts` 不排除（会被当扩展加载、报没有工厂）；同目录里别的
    文件（`endpoint.json`）不看、不报错。所以探头放自己的子目录 `extensions/herdr-chat-bridge/`，入口配置放在同一目录。
  - 加载：Bun 原生 `import()`，与 TUI 同进程、同一个 `process.env`（`HC_TERMINAL_ID` 读得到）；工厂 = 模块本身是函数或
    `default` 是函数；处理器可以 async，抛错被 omp 接住只报运行时错误，不崩进程。
  - **延迟绑定**：只订阅事件的扩展会被推迟到界面起来之后才绑（启动后空闲 150 毫秒、最迟 1 秒），但迟到的扩展会收到补发的
    `session_start`（`runner.addExtensions` 里重放），所以启动这一声报到不丢。不需要为了让它早加载去注册快捷键之类的东西。
  - 事件：`session_start`（载荷只有 `type`，`--continue` / `--resume` 也发）、`session_switch`（`reason`：new / resume / fork，
    `/new`、`/resume`、fork 都走它）、`session_branch`（branch / fork / btw）、`session_shutdown`（预算只有 2 秒，不在里面做网络）；
    没有 `session_fork`；`/move` 不发任何会话事件。会话身份是同步方法：`getSessionId()`、`getSessionFile()`（落盘前给的是
    「已分配但不存在」的路径）。
  - 版本不在 ctx 上：`import { VERSION } from "@oh-my-pi/pi-utils"`（宿主把这个作用域改道到自带的那份）。`omp --version` 无头打印
    `omp/19.4.3`。
  - 定时器：用 `ctx.setTimeout` / `ctx.clearTimer`（omp 管的定时器：回调抛错不出进程、unref、会话关时自动清）；裸 `setInterval`
    的回调抛错会变成进程级的 `uncaughtException`。
  - 清单：omp 只认子目录 `package.json` 里的 `omp.extensions`（只声明入口，不读版本）→ 自己放一份 `probe.json` 记名字与版本。
  - 重载：没有文件监听、没有 `/reload`；已开着的会话要重启才用上新探头。
- **探头** `probes/omp/`（`index.js` + `probe.json`，与 `mods/` 并列，随 app 打进 `Contents/Resources/probes/omp/`）：
  只订阅四个事件（`session_start` / `session_switch` / `session_branch` / `agent_start`），每个回调把 ctx 记下、排一声报到就返回
  （不等网络）。上报串行发出，每一条轮到时才读「现在」的会话、配置（每次重读）、终端号；送到之后隔 `HEARTBEAT_MS`（15 秒）
  再报，没送到从 `RETRY_MS`（2 秒）起逐次加倍、封顶一个心跳；omp 的版本用带兜底的动态导入取，取不到当没有、不影响报到。
  线上格式写在 `ProbeHello.swift` 的头注释：`{"v":1,"agent":"omp","ev":"hello","probe":{name,version},"agentVersion":"19.4.3",
  "term","pid","sid","file","why","t"}`。
- **bridge**：
  - `ProbeHello`（探头的报到的解析）。
  - 上报入口 `ModsIngestEndpoint` 加一个按种类查表的 `probes: [String: ProbeSink]`：信封里带 `agent` 的是探头的报到，没接的种类
    422；不带的是 Mods 的上报（0.11.0 及更早都不带），照旧进实时会话台。适配器回 false（这一声没被认下）入口回 409。
  - `OmpAdapter`（`kind = "omp"`）：`ingest(_ hello:)` 认终端（在 hc 表里且 live）→ 记「终端 → 会话」；会话号变了（第一次对上、
    换会话）就把这个终端上开着的流全部以 `session_switched` 结束。`open`：对上了给「正常」的空整串，没对上给「没报到」的空整串，
    两种都挂着等。`cardFacts`：计时取 hc 的 `status_ms`，角标 0。`follow()`：终端结束时清掉对上的会话（hc 表变化里顺手做）。
  - 没有复用实时会话台的 `awaitingSession`：那张表和 Claude 的 pid 文件反查绑在一起（`resolve`、`hcChanged` 都读 `~/.claude`），
    omp 的对号状态放适配器自己手里更干净；两处的「对上就让流结束、手机重开」是同一个动作。
- **安装器** `ProbeInstaller`（目录发现式探头的通用安装器；Mods 要向 Claude Code 登记，不走它）：落点 = agent 的扩展发现目录 +
  `/herdr-chat-bridge`；只写自己的文件、内容没变不写；要写之前用 bun（`bun build --no-bundle`，只解析转译不解析依赖）给入口
  脚本过语法检查，坏了的一个字节不落盘；卸载收走自己的文件、`endpoint.json` 与空目录，别人的扩展不碰。
  `ProbeAutoInstall`：「启动时自动装」按 agent 种类各记一个键，Mods 沿用 `modsAutoInstall`。
- **Mac app**：登记 omp 适配器；上报入口的 `probes` 交给它；`follow()` 挂上 hc 变化；入口配置在 omp 探头**装着**时才写
  （没装就别在 omp 的扩展目录里凭空造子目录），运行中装上 / 升级后立刻补写；菜单把 Mods 那一组推广成按 `ProbeKind` 列表画；
  `build.sh` 把 `probes/` 打进 Resources 并校验。
- **对真 omp 加载实测**（不碰用户的 `~/.omp`：临时 agent 目录 + `PI_CONFIG_DIR` + `models.yml` 里一个指向死端口的假模型，
  `omp --mode rpc --no-session`）：真 omp 19.4.3 加载仓里这份探头，四次启动每声 `start` 都到（第一次是新装的当场加载，
  后两次走「已见过、推迟绑定」，改完脚本再一次），`agentVersion` 19.4.3、`HC_TERMINAL_ID` 读到、口令带对，15 秒后的心跳也到。
  无头模式 `getSessionFile()` 给 null。做法：`models.yml` 的 provider 下 `models: [{id, name, input: [text], cost, …}]` +
  `--model <provider>/<id>`，不加的话 omp 停在选模型那一步、扩展不加载。

### 两轴评审的返修（2026-12-04 晚）

- 规范轴 P1：菜单推广成探头列表时 Mods 那一行丢了空格与后半句（「Mods未安装」）——四句恢复成与 mods-live-channel 04 逐字相同，
  omp 的句子各写整句。
- 规范轴 P2 / P3（判断题，顺手收了）：两个安装器里字段相同的 `Status` / `Outcome` 合成 `ProbeInstallStatus` /
  `ProbeInstallOutcome`，菜单层的手写转换删掉；`ProbeInstaller` 去掉纯转手的 `files(in:)` 与卸载循环里重复的一行；菜单刷新那两行
  收成 `showStatus`。`ProbeKind` 上剩下的 switch 留给票 10（加 opencode 时一起收）。
- **规格轴 P2：手机不会自动重开**。协议早就约定 `UNAVAILABLE` + `session_switched` = 客户端重发整串，但 gRPC 迁移后两端客户端
  都没实现；而且整串到过之后 `markOpenFailed()` 是空操作，所以流这样结束后旧画面（连「还没接上」的提示）停在原地，既不重开
  也不报错——Claude 的 `/clear`、`/resume` 同病。补上 Android 侧的自动重开（`df886ad`）：`isSessionSwitched`（照 `isCursorExpired`
  的写法）认出这一种结束就立刻 `openChat` 重开；`SessionSwitchReopener` 管上限——连着重开、中间连一份新整串都没送到，满 5 次按
  加载失败处理，不对着 bridge 空转。Claude 与 omp 走同一条路；iOS 不跟（技术方案第 9 节第 13 条）。
- 实测顺带发现：探头原先把整份 `probe.json`（多出 `agent`、`description`）报上去，成文格式只要 `{name, version}`——收掉。
- 没做的：「hc 不给前台进程号时以最近为准」在同一条终端上两个 omp 都活着时会每个心跳翻一次（规格轴 P3，已披露）；真机。

### 验证

- 全量 `swift test --no-parallel`：531 条绿（75 + 456；底数 505 + 本票 26 条。此前票 03 / 04 记的 498 / 506 里各含 1 条不入库的
  临时对照探针）。Android 全量单测 566 条绿（返修前只跑过 `chat` 包 223 条；返修后全跑：`ui` 162、`net` 36、小部件 25 等，
  含本票新增的 `ProtoMappingTest` 1 条与 `SessionSwitchReopenerTest` 3 条；gradle 只跑单测，没跑 connected）。
- 回环用例三组 26 条：
  - `OmpProbeLoopbackTests` 11 条（fake hc + omp 适配器 + 真上报入口 + 真实 gRPC 客户端；输入是 HTTP POST 进来的报到）：
    没报到 → 整串「没报到」且流开着等、报到结束挂着的流与重开「正常」、心跳不动流不出事件、换会话结束流、同一条终端上两个人
    在报时前台进程说了算、hc 没给前台进程号时以最近的为准、认不出的丢弃只记一次、核对版本之外不拦只提一句、终端结束清掉、
    没口令 401、按种类分流（没接的种类与别的事件 422）。
  - `ProbeInstallerTests` 9 条：落盘位置与逐字节相同、入口配置由 bridge 写（内容与 600 权限）且再装不动它、第二次什么都不写
    （文件时间不变）、新版本原地更新、坏脚本不落盘、找不到运行时如实报错、卸载回到安装前、别人的扩展不碰、自动装开关按 agent 各记。
  - `OmpProbeScriptTests` 6 条（**仓里这份真脚本**：走真安装器装进沙箱 → 实验台 `Fixtures/omp_probe_harness.mjs` 用假的 `pi`
    按 omp 的方式加载它、驱动它，它发出的上报打到真上报入口、落到 omp 适配器）：启动报到带齐终端 / 会话 / 文件 / 进程号 /
    探头与 omp 的版本 / 口令且回调同步返回、心跳、换会话与每轮开始、没有终端号什么都不发、409 后早点再报、
    bridge 停了（连接被拒 → 2 秒 → 4 秒）再起来（新端口、重写配置）后靠重读配置重新对上。
  - 变异：探头的三个变异（回调 `return report(…)` 等网络、配置只在加载时读一次、送到之后不再排下一次）都被杀；返修后加的两个
    也被杀（整份 `probe.json` 上报 → 脚本用例红；Android 的不认前缀 / 新整串不清零 → 各自的用例红）；脚本与源码都已还原。
- 没做 / 没验：**真机**（装上探头、手机上提示出现与消失、bridge 重启后的恢复）留用户——需要重启一条已开着的 omp 会话，
  我不能替 ta 重启；手机侧自动重开的接线（`AppViewModel` 那三行）没有端到端用例——Android 测试里没有假 bridge，认错与上限
  两个零件各有单元测试；iOS 客户端没改（用户规定不开发 iOS）；xcodebuild 没跑。

### 与原先设想不同的地方（有意的）

- **丢弃的报到回 409**（票面只说「丢弃并记日志」）：让探头把这一声当没送到、从 2 秒起再试。 hc 表还没跟上换了进程的终端时，
  新进程的第一声会被丢，不回 409 就要等满一个心跳（15 秒）才对得上。
- **同一条终端上两个进程在报**：票面没提。被挂起没退的前一个 omp 还在心跳，会让「终端 → 会话」来回翻、手机反复重开。
  规则：hc 给了前台进程号时以前台为准，另一个的报到丢弃（只记一次）；hc 没给时以最近的为准。
- **对号状态放在适配器里**，没有推广实时会话台的等待表（见实施记录）。票面 Touches 里写的「实时会话台的等待对号」这票没动
  实时会话台；07 接 omp 实时内容时再决定它的上报走哪条路。
- **入口配置装着才写**、装上后补写：否则第一次升级到这一版时要等下一次启动 bridge 才对得上号。

### 给后面票的话

- 06（omp 历史）：`OmpAdapter.open` 拿 `checkIns[terminal].sessionFile` 整读一次 omp 的会话 jsonl；现在两种整串都是空的。
  `sessionFile` 在落盘前是「已分配但不存在」的路径，读不到按空会话处理。
- 07（omp 实时）：探头的上报走同一个入口，`probes` 表按种类只认 `ev: hello`——实时事件要么扩 `ProbeHello` 的解析、要么在入口
  再分一次（`ev` 不是 hello 的交给另一路）；`LiveSessions` 那边的「队列 / 暂存存的是 `ModsReport`」「`recordSend` 认 Claude 的
  `isSpeech`」两处是票 04 留下的，届时一起收。
- 10（opencode 对号插件）：对号报到的形状可以照 `ProbeHello` 原样用（`agent: "opencode"`），入口的 `probes` 表加一项、
  安装器加一个落点即可；`ProbeKind` 加一项菜单就多一组。
- omp 升级后先核这几样有没有变（`src/extensibility/extensions/{runner,loader,startup-deferral,types}.ts`、
  `src/extensibility/shared-events.ts`）：扩展发现规则、`session_start` 的补发、`session_switch` / `session_branch` 的名字、
  `ctx.setTimeout` / `ctx.clearTimer`、`@oh-my-pi/pi-utils` 的 `VERSION`。
- 测试夹具的坑：开着的服务端流（后台任务里的 OpenProjected）不在用例收尾时取消，关 gRPC 客户端会等它们到调用超时
  （每条 15 秒）——`OmpProbeLoopbackTests.StreamBag` 在 `client` 的 body 返回后统一取消。
- Android 测试的坑：`io.grpc.StatusRuntimeException` 与 `io.grpc.StatusException` 是兄弟类不是父子；grpc-kotlin 客户端抛的是
  后者（`ClientCalls$rpcImpl` 用 `Status.asException`），认状态码照 `is StatusException` 写。
- 以后要让 Android 端有端到端用例，得先有一个假 bridge（现在的单测里没有，Swift 那边是 `fake_hc.py` + 真服务端）。
