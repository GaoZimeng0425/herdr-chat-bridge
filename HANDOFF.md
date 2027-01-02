# HANDOFF — herdr-chat-bridge

> 交接文档：新会话从这里开始。写于 2026-11-20（步骤 ①②③④ 完成当天），实现细节以 `docs/` 为准。
> 环境要点与长期纪律见 `AGENTS.md`（会话入口先读它，再看本页的「现状/下一步」）。
>
> **cutover 速览（2026-11-23，迁移票 08）**：bun/TS bridge 与 WS 协议层已删，仓库构建只剩
> SwiftPM + gradle 两条链（Xcode 只管 iOS；2026-11-25 起 mac app 也由 SwiftPM 构建）。现行架构 = 单进程纯 Swift：`HerdrBridgeKit/`（SPM 三个库 target：服务端/
> proto 契约/客户端，另含 mac app 可执行 target；gRPC `bridge.v1` 在 `Protos/bridge/v1/bridge.proto`，单一源）→ `mac/` 菜单栏
> app 内嵌服务端（`zsh mac/build.sh` 构建即部署）→ Android（grpc-kotlin，proto 符号链接）+
> iOS（共用 kit 生成码）。下表 `bridge/`/`protocol/` 行为历史记录；协议看 proto 头注释。

## 项目一句话

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code：Mac 常驻（**菜单栏 app**，`mac/`）
纯 Swift bridge（hc 协议 + Claude jsonl → gRPC `bridge.v1`），Android/iOS 双端在本机当前所在的网
（Tailscale，或飞连 / 局域网）里连 bridge 的 7790 端口（明文 h2c）。（zcode 第二来源已于 2026-11-23 整体移除，见下方注记。）

## 现状

| 端 | 已有 | 验证 |
|---|---|---|
| `bridge/` | **（已删，cutover 08）** 能力全部迁入 `HerdrBridgeKit/`（hcClient/ChatHub/transcriptReader/normalize + zcode 全链路）；契约在 proto | 迁移 01-08 票记录在 `.scratch/swift-grpc-bridge/` |
| 确认流程 | **stateless-bridge 10–12 全 done（2026-11-24）**：PermissionRequest hook 为主（工具权限、选择题 AskUserQuestion，手机/平板/电脑先答者生效），hook 覆盖不到的终端弹框（信任文件夹等）与 hook 失效时**读屏兜底**（屏幕原文 + 解析出的选项，作答服务端重读核对后按键）；`ReadScreen` 已实装；详见技术方案 §6 | 三票各自真机验收过（工单 `.scratch/stateless-bridge/issues/10–12`） |
| `mac/` | **HerdrChatBridge.app**（SwiftUI MenuBarExtra，LSUIElement）：状态图标（**C·herd 自绘剪影三态** `StatusBarGlyph.swift`：素形=hc 通/感叹号角标=hc 未通/斜杠=未运行）、启停 bridge、SMAppService 登录项开关、打开日志、退出；**「显示配对二维码」小窗**（R9，2026-11-21：`PairQrView` + kit `QrCode`，内容由 `remote-link` 的 `PairingCode` 编）；单进程（05 票收编，多进程体系下线）；`build.sh` 一键构建 | SwiftPM 构建 + 组包脚本 27 项行为测试；换构建链后的部署核对（2026-11-25：进程路径/签名者/登录项/7790 均对上）；菜单栏图标真机验证（2026-11-21）；QR golden+往返测试；**新构建链的真机眼验留用户**（图标三态、配对二维码、登录项开关、手机回连） |
| `android/` | **UI v2（定稿 B·Grok 风）已装机**：底部三 Tab Inbox/Spaces/设置；Inbox=需要你→置顶→回复中→空闲→完成(折叠)（看板 chips 已于 2026-12-01 删除）；**会话卡片 v2（session-card-v2，2026-12-01）**：左中右三栏全部单行（头像 / 标题 · 空间 `#tab` · 模型 · effort / 时间 · 四态状态标记（兼未读）· 浅橘 tools 角标）+ 底部上下文用量进度条 + 圆角竖折的单层子会话（agent 与普通程序都挂在父卡下，普通程序点开是只读终端画面）；Spaces 一列+空间内列表；会话页 AI 无气泡（secondary 色文本流，弃 CLAUDE 标）+工具段跨消息合成一簇+markdown 样式（码块底/链接 tint）+确认面板覆盖 Composer+滑到顶加载更早（HistoryProjected）；**实时内容（message-model 09 起只走新路：照投影层的整串与四种操作画）**：逐段正文、思考中、工具卡开始就出现、你说的话的占位（发送中 / 等待中）、打字光标（投影层定位）、图片按引用取；**首启引导=扫码配对主按钮（手输兜底）+ 设置「重新配对」**（R9：CameraX+zxing，旋转/解码在 `net/QrDecode.kt` 带 6 测试；断开连接=解配对回引导页，两端同语义）；**C·herd 自定义 launcher 图标**；**搜索 / 跳转（parity-1-discover 04，2026-12-02）**：Inbox 标题下常驻搜索框，搜索页按标题 / 空间 / 标签页 / 目录末段 / 子会话名过滤，结果 = 会话卡片 + 空间行两组，pad 占左栏；**新建会话（new-space-and-session，2026-12-06）**：列表页右下角浮动「+」→ 新建会话面板（放进哪 / 新空间的目录与名字 / 可选第一句），建完直接进会话；空间按身份寻址（`spaceKey`），标准件 `Fab` / `GhostField` / `CreateSessionEntry`；**长按会话卡片**：置顶 / 关闭标签页（先确认）、**会话页左缘指示条**：一句你说过的话一条，点了跳过去（session-actions，2026-12-26，已装机） | `testDebugUnitTest` 全绿（spotless+截图 verify 机器门槛）；扫码配对真机眼验过（2026-11-21） |
| `ios/` | xcodegen 工程 + SwiftUI（07 票最小闭环：Inbox/聊天/设置）；**扫码配对 sheet**（R9：AVFoundation，引导/设置双入口；`NSCameraUsageDescription` 已声明；`DEVELOPMENT_TEAM` 收编 project.yml）；**message-model 09 起客户端库只走 OpenProjected**：发送成功即撤本地那句，而 iOS 不画进行中区域——那句话要等落盘才重新出现（回复中途说的会消失一整轮），按「iOS 暂缓」不修 | xcodebuild BUILD SUCCEEDED；扫码 sheet **真机眼验留用户**（Xcode 连机 Run） |
| `protocol/` | **（已删，cutover 08）** WS fixtures 体系随旧层退役；Swift 测试输入在 `HerdrBridgeKit/Tests/Fixtures/` | — |

hcClient 要点：两条 `hc connect` 子进程（事件订阅 / 普通请求）各自监督，心跳 45s 判死、退避 1s→30s、重连重订阅；事件形状全部抓包验证（`foreground` data 扁平、`labels` 嵌套、`status` 事件不带 status_ms；详见 `test/hc/*.test.ts` 与上轮记录）。

transcript/session 要点：

- `resolveSession(pid)`：`sessions/<pid>.json` → sessionId → `projects/` 目录 glob `<sessionId>.jsonl`（不拼目录名）。每次打开会话现查一遍；不盯 pid 文件。`/clear`、`/resume` 之后 Mods 为新会话报到（或 hc 表变化时读到进程文件已换号）→ 开着的 OpenProjected 流以 `UNAVAILABLE`（`session_switched`）结束，手机重开拿新会话的整串；两样都没有时重新打开才看到新会话。
- **投影层**（`Projection.swift` `TranscriptProjection`，message-model；agent-adapters 03 起只吃中立行）：画法规矩唯一的一处、所有 agent 共用——中立行 → 整串：相邻 AI 块成一条、用户消息 / 结果行 / 提示行断开，工具结果回填到卡，同一句只出一次（`spokenId`），同一编号只认一次。这一行算什么、显不显示归各 agent 的词典（中立行 `NeutralRow` + `ClaudeRowDictionary`，ADR 0001）：Claude 会话文件的行分类（用户输入 / 斜杠命令 / 排队附件 / 工具结果 / AI 内容块 / 压缩边界 / 打断 / API 出错）、工具摘要、任务变更、图片引用、只取当前分支（`ProjectedBranch` 是它的会话树）都在词典里，不该显示的行词典丢弃。实时一侧（agent-adapters 04）：Claude 词典的实时侧把 Mods 的上报翻成中立事件（`NeutralEvent`），投影的实时路径、进行中区域、落盘取代、光标只认中立事件；落盘的行就是同一种中立行、走同一个 `apply`（一致性性质测试钉）；排队的那几句记在词典里（实时会话台每份会话状态一本）。按行类别转换的旧归一化（`normalizeRecords` / `TranscriptNormalizer`）已随 message-model 09 删除，`Normalize.swift` 只剩几样共用读法（工具摘要、结果预览、「你说的话」口径、正文文本、模型 / effort / 上下文用量）。规则见 `docs/技术方案.md` §4.2。
- **会话文件只在打开会话时整读一次**：`readProjectionRead` 按 1MB 分块、一块一池逐行经 Claude 词典翻成中立行、喂投影层，整份投影跟着这条 OpenProjected 流留在内存（`ProjectedFeed`）；翻页（`HistoryProjected`）从这份投影里取、不读文件，取图（`ImageProjected`）只按记下的偏移读那一行，手动压缩后补读文件尾部（`CompactionTailReader`，有限几次）。倒读翻页器 `TranscriptPager` 与不透明游标已随 message-model 09 删除。会话路径上没有任何定时器。解析前按字节预筛行类型（`TranscriptLinePeek`）。设计见 `docs/技术方案.md` §4.3 / §4.4。
- **实时内容**：Claude Code 里的 Mods（`mods/herdr-chat-bridge/`，0.11.0，Mac app 启动时自动安装）把每一行会话记录原样转发（`row`），另报流式正文与思考（`delta`）、工具开始（`tool`）、你发的一句（`prompt`）、一轮结束（`turn_done`）、报到心跳（`hello`）与命令清单 / 用量；实时会话台（`LiveSessions`）自己不判断内容：每份上报先经那份状态上的 Claude 词典翻成中立事件（agent-adapters 04），再原样转交给开着那条会话的 OpenProjected 流，由流手上的投影层算出「末尾加一条 / 按编号改一条 / 进行中接字 / 进行中整段重设」。没有任何定时器。已经开着、装（或升级）Mods 之前起的会话要用户自己 `/reload-plugins`。设计、口令与配置文件位置见 `docs/技术方案.md` §4.5 / §7.3 / §7.7。
- **omp 的对号（agent-adapters 05）**：omp 的探头（`probes/omp/`，0.3.1，Mac app 启动时自动装进 `~/.omp/agent/extensions/herdr-chat-bridge/`，
  菜单能卸载）报「这个 hc 终端里是哪条 omp 会话」（报到：启动一次、每 15 秒心跳、换会话与清上下文立刻报）与实时内容（07）、审批（08），
  走与 Mods
  同一个上报入口、按信封里的 `agent` 分给 `OmpAdapter`；它记「终端 → 会话」，没报到的终端在手机上提示重启 omp，一报到开着的流以
  `session_switched` 结束、Android 自动重开（这一步 05 才补：gRPC 迁移后两端客户端都没做）。
- **omp 的历史（agent-adapters 06）**：对上号后打开会话，bridge 把报到里那条会话文件整读一次，经 omp 词典
  （`OmpRowDictionary`）翻成中立行、只取当前分支（`OmpSessionTree`，照 omp 自己的读法：叶子、`/clear` 的重置边界），
  整份投影跟着流留在内存，加载更早从内存里取；没落盘按空会话、读不下去按 `read_transcript_failed`。设计见 `docs/技术方案.md` §7.9。
- **omp 的实时内容（agent-adapters 07，2026-12-06 合并部署）**：探头在报到之外多报 `live`——流式片段、omp 会话管理器里新出现的记录（原样带 omp 的编号，
  AI 的记录配上它对应的请求；每个事件上对一遍，不盯会话文件）、工具调用的起止与后台调用的进度、一次运行结束带 omp 的结束原因；
  只认主会话；先进先出成批发，没送到原样重发（bridge 按序号只认第一次），409 先补报到再送、413 / 422 丢掉不重发。
  `OmpAdapter` 每个终端一份实时状态（最近落盘的事件、进行中区域的快照、正在跑的工具、探头的序号），上报经 omp 词典的实时侧翻成
  中立事件后整批转交给开着这个终端的流；新开的流先拿它当种子再读文件；手机发的那句出「发送中」占位、omp 记进会话后落到原位
  （回复的第一段到来时撤）；omp 的 `/clear` 与在会话树里换节点（`/tree`）同样以 `session_switched` 结束流；角标数 bash 与 task。
  bridge 侧没有任何定时器。设计见 `docs/技术方案.md` §7.10。
- **omp 的审批（agent-adapters 08，2026-12-07 合并部署）**：omp 要审批一次工具调用时，探头把这条审批作为一个**一直不回的请求**挂在
  上报入口上（一轮运行期间每 250 毫秒看一眼 omp 的待审批清单——不订 omp 的审批事件，订了 omp 就不再提前启动子代理）；bridge 把它放进
  与 Claude 的 hook **同一张挂起审批表**（`PendingApprovals.hold`），手机上出确认卡（工具名 + omp 给的提示）；手机批准 / 拒绝 →
  作答经那条挂着的请求回给探头 → 探头调 omp 的代答接口（`ctx.resolveToolApproval`，omp 19.4.4 起），Mac 上的原生框随之收掉，
  **谁先答谁算**。结束信号：Mac 上答了（在别处答了）、被打断带走（被打断）、换会话 / 清上下文 / 换节点 / 换进程 / 终端没了（被打断）、
  hc 离开「需要你」兜底；没有超时。作答送不到 omp（探头的请求真丢了）→ `answer_undelivered`，手机现成的「作答没送达，请重试」、
  卡不撤。omp 是 yolo（不问审批）时没有卡。手机端没改。bridge 侧没有任何定时器。设计见 `docs/技术方案.md` §7.11。
- **opencode 的对号（agent-adapters 10，2026-12-08 合并部署）**：空闲的 opencode 会话也认得出了。Mac app 启动时装一个很小的 opencode
  界面插件（`probes/opencode/`，0.1.0，落 `~/.config/opencode/plugins/herdr-chat-bridge/`，菜单能卸载），它报「这个 hc 终端里现在是
  哪条 opencode 会话」（加载时、每 15 秒心跳、换会话后至多 300 毫秒——换会话没有事件，插件轮询界面路由），走与 Mods、omp 同一个
  上报入口、按 `agent` 分给 `OpencodeAdapter`；对号规则与 omp 共用 `CheckInBook`。**opencode 会热重载插件**：装上、升级之后已开着
  的 opencode 不用重启，一秒内就报到（omp 要重启）。`/new` 之后没有会话号，报空串 = 对上了、还没有内容。hc 状态里的会话号只作核对。
  历史在 11、实时在 12，所以现在手机上打开是一条空会话。设计见 `docs/技术方案.md` §7.13。
- **2026-11-29 修掉「客户端取消流后服务端不清理」**（merge `bca0b30`）：Open / Watch 流被取消（手机断开、
  或 bridge 停机）即退订，并以 `UNAVAILABLE`（`stream_cancelled`）收尾——两端客户端都把会话流的
  「正常结束」当终态，按 OK 收尾会让 bridge 停机后会话流不再重开。转发与收尾在 `CancellableEventStream.relay`，
  契约见 proto 头部状态码表与 `docs/技术方案.md` §5。（今天的会话流是 OpenProjected；Open 已删。）
- `herdr-chat-dump`（`HerdrBridgeKit/Sources/herdr-chat-dump/`，bun 时代 `--chat` 的对应物）：hc 表查终端 → `HcChatSource.openProjected(limit: 0)` → 打印投影层算出的整串（手机照它画的那串）。

**完成标准验证记录**：

- 步骤 ①（hcClient）：真 hc 实测 `blocked → idle → working → done`、turn、标题全部实时渲染（2026-11-20 12:22，t17g）。
- 步骤 ②（sessionResolver+transcriptReader）：`--chat t17h` 对真会话打印，用户消息原文、Bash 工具行（description 摘要+结果）、assistant 总结全文与 Claude 界面一致（2026-11-20，含 tool_use→tool_result→text 完整链路）。
- 步骤 ③（wsServer+鉴权）：真 bridge + 真 claude 终端，客户端四步 `auth → agents.list → chat.open → chat.send` 全走通：ack ok → 同文本 user 回声 `chat.append` → assistant 回复「收到」实时 `chat.append`；websocat 冒烟：对 token 得 `auth.ok`（hcVersion 0.1.21），错 token 得 `close 4401 "bad token"`（2026-11-20，t17j）。
- 步骤 ④（常驻，app 形态替代 launchd）：`open HerdrChatBridge.app` → bridge-bin 子进程起、监听 100.119.43.15:7790、websocat `auth.ok`、日志实时写；`kill -9` 子进程 → 1s 内自愈重启（pid 换新）；quit app → 子进程带走、端口释放。INT→退出 0.05s。**「重启 Mac 自动连上」待用户在菜单勾选登录项后自然验证**（SMAppService，未替用户重启机器）。

wsServer 要点（历史：bun/TS 时代的实现，代码已随 cutover 08 删除；现行对应物见 `docs/技术方案.md` §5）：

- `src/ws/frame.ts`：protocol.md v1 全帧集 zod（ClientFrame/ServerFrame 判别联合），改协议先改这里 + protocol.md + fixtures + 三端同 commit。
- `src/ws/server.ts`：第一帧必须 auth（10s 超时/错 token → 4401）；连接级只存 auth 状态 + 打开的 terminal；hc onChange → `agent.update`/`agent.gone`（snapshot → 全量 `agents`）；chat.open 同时建 hub 订阅；chat.send/interrupt/prompt.answer 透传 hc；screen.read 按协议回 bad_request 占位（步骤⑥做读屏）。
- `src/ws/chatHub.ts`：per-terminal reader/watchSession/fs.watch+轮询，最后一个订阅者退订时拆资源；`hasTranscript(pid)` 是 Agent 视图的数据源。
- `src/ws/whois.ts`：`tailscale whois` 人读格式解析（User.Name），loopback 放行、失败抛错按 4403 拒；`checkListenHost`：非 loopback 监听必须等于 `tailscale ip -4`，对不上拒绝启动。
- `src/token.ts`：`~/.config/herdr-chat-bridge/token`，首次生成 32B hex（600，目录自动创建）。
- config 新增可选 `tailnetUser`（whois 登录名精确匹配）。

## 本轮新踩的坑

- **重录截图基线时只核了「差异是不是都来自新按钮」，没问「新按钮该不该出现在这一页」（2026-12-06）**：Pad 左栏的搜索页本来
  不该有浮动「+」，我重录基线时看到按钮、只确认了「差异就是按钮」，规格轴评审员才在基线里看出它盖着搜索结果、还挡末行。
  重录基线要逐张对着规格问一遍「这一页该有这个新元素吗」，别只做差分归因。
- **评审员看的是分支的检出，看不到只提交在 main 上的文档**：spec 与术语表词条在 main（文档改动直接在 main），功能分支是从更早
  的点拉出来的——规范轴评审员因此把「ADR 指向的术语表词条不存在」报成了 P2。派评审前先把 main 并进分支，或在说明里点明。
- Swift 一次性子进程的超时只发 SIGTERM 不够：吞了它的子进程会让等它的线程一直挂着——温和终止后 2 秒仍不退要强杀
  （`HerdrAppSessionCreator.runSync`，有用例钉）。给带口令的 gRPC 一元调用写辅助函数别写成泛型（`Message: Sendable` 约束不够，
  编译器只说「failed to produce diagnostic」）；调用要带 `request:` 标签才走得到带元数据的那个重载。
- 临时汇总脚本的参数单位写错（把秒标成分钟），差点把「0 条」当成测试结果——数字要有出处：结果文件的条数与新旧要一起看。

- **Mac app 升级 Mods 后，开着的 Claude 会话带着旧版继续跑，而且是无声的半残（2026-12-05 用户报 bug 才发现，已存在两天）**：
  旧版的流式片段格式没变所以回复照常冒字，落盘行的上报（`append`）却被 422 拒掉——用户看到的是「自己发的话消失」，
  日志里是每条一行的 422 刷屏。排查口径：手机实时内容不对，先看 `~/Library/Logs/herdr-chat-bridge.log` 里的
  「Mods 已报到（…@版本）」与「认不出的上报已跳过」。`/reload-plugins` 确实有效（从 marketplace 目录原地重读）。现在这类会话
  首条整串报「版本旧」、手机进会话 Toast；Mac app 以后再升 Mods，这类会话照样要用户自己 reload，只是不再无声。
- **文档说「手机重开」，客户端其实没做（2026-12-04，agent-adapters 05 规格轴评审发现）**：协议注释写着 `session_switched` →
  客户端重发整串，Android 的 `AppViewModel.openChat` 从 gRPC 迁移起一律 `markOpenFailed()`，而它在整串到过之后是空操作——
  流这样结束后旧画面停在原地、不报错（Claude 的 `/clear`、`/resume` 同病，一直没人发现）。已补：认出这一种结束就自动重开，
  连着 5 次没有新整串才认失败。教训：文档里「客户端会怎样」的句子要拿客户端代码对一遍，别只信协议注释。
- **omp 扩展的加载**（omp 19.4.3）：只订阅事件的扩展会被推迟到界面起来之后才绑定，但 omp 会把错过的 `session_start` 补发给它，
  启动时报到不丢；第一次见到（或文件变过）的扩展当场加载。要拿真 omp 无头跑一遍加载扩展，`models.yml` 里得有一个能解析的
  模型（指向死端口的假 provider 即可）+ `--model <provider>/<id>`，否则它停在选模型那一步、扩展根本不加载。
- **Android 测试里没有假 bridge**：`AppViewModel` 的流处理没法端到端测，只能把认错 / 上限这类判断抽成小类单测；
  `io.grpc.StatusRuntimeException` 与 `io.grpc.StatusException` 是兄弟类，grpc-kotlin 客户端抛的是后者。
- Swift 测试里开着的服务端流（后台任务里的 OpenProjected）不在收尾时取消，关 gRPC 客户端会等满调用超时（每条 15 秒）；
  `HerdrBridgeKit/Tests/Fixtures/` 是仓库原有的夹具目录，测试 target 的夹具放 `Tests/HerdrBridgeKitTests/Fixtures/`；
  全量底数此前记的 498 / 506 里各含 1 条不入库的临时探针，真实底数 505，现在 531。
- **「已连接但点开 session 空白」（2026-11-20 晚修，深夜补全）**：第一轮根因是 Tailscale 断流后手机 socket 半死（bridge 回包黑洞，logcat 证明 chat.messages 从未到达），叠加三个 app 端 bug：①`BridgeClient` 换 socket 不关旧的（断网风暴后 3 条并发 authed 连接、广播帧 ×3 重复、僵尸在 bridge 占订阅）；②重连自动重开硬编码 rid=2，与 store 自增 openRid 对不上时快照被静默丢弃；③ChatStore/UI 无 loading/失败态。修法：generation 令牌作废旧 socket 回调 + open() 先 cancel；onAuthed 回调上移到 AppViewModel 用新 rid 重开。**当晚只落了 Store/ViewModel 半边，ChatScreen 三态没真正落地，且真主因漏了**：`vm.openChat(terminal)` 直接写在组合体里（无 LaunchedEffect），任何 snapshot 变化都重跑 → `open()` 清空 messages → 桥回新快照 → 再重组再重开，无限循环（logcat 实证 rid 77→83 每 2-8s 一条快照）；同轮白底：chat/space 路由不画背景 + window 主题 `Theme.Material.Light` → 白底透出、近白正文不可见。补修真机验证过（点开会话恰一条快照、20s 无新增、背景 #000000）：openChat 移进 `LaunchedEffect(terminal)`；NavHost 外包 `Box(C.Bg)`；ChatScreen 三态（失败重试/转圈/空会话）+ `onReopen=vm::reopenChat`。logcat 取证路径：`adb logcat -s BridgeClient:V` + bridge 日志 `~/Library/Logs/herdr-chat-bridge.log` 的 `hub: <t> 会话` 行。
- claude 信任弹窗默认选中 **「No, exit」**，接受要 `keys down enter`（§6 确认卡片同款语义）；本仓库目录已信任。`claude -p` 不上报 OSC 状态，触发状态事件要交互模式；claude 在 `~/.bun/bin/claude`。
- （已过时：bun 层已删）开发 shell 的 PATH 没有 `~/.local/bin`，跑 main 要 `PATH="$HOME/.local/bin:$PATH" bun run src/main.ts`（或 config 里 hcCommand 写绝对路径）。
- bridge 类型检查 `bunx tsc --noEmit`（devDep `@types/bun`、`@types/ws`；注意要在 `bridge/` 目录下跑）。
- `node:http` 的 `listen(port, undefined, cb)` 会把 cb 挤掉（undefined 占了 hostname 位），promise 永不 resolve——host 为空时只传 (port, cb)。
- 修过 HcClient.stop 竞态：请求连接要 spawn 即登记 + 停止闸门，否则 stop 抢在 hello 前会悬挂（曾表现为 afterEach 5s 超时 + dangling process）。

## 新会话必读（按序）

1. `AGENTS.md` — 环境要点、纪律、matt skills 流程
2. `docs/技术方案.md` — 总设计；做双端 UI 前读 §5（协议）、§3（状态判定）、§6（确认卡片）
3. `HerdrBridgeKit/Protos/bridge/v1/bridge.proto` — 现行契约（改协议先改这里；`docs/protocol.md` 是 WS 时代的归档）

## 下一步

- **指示条照 Vela、打字光标换「思考中」、状态行托盘（2027-01-02；只改 Android）**：指示条手势与外观照 Vela（按住滑过后被系统收走也跳）；打字光标撤掉，空档统一一行「思考中」（`showThinkingRow`）；状态行改成贴在输入框下沿的稍窄托盘，键盘弹着时不再收起。规格 `.scratch/rail-and-thinking/spec.md`。
  - 验证：相关定向测试、截图基线、`spotlessCheck` 过；Android 全量没跑。`ChatScreenThinkingRowTest` 有过 1 次首跑失败、重跑即过，原因没查。
  - **还差（没上过真机，装机前要问用户）**：锤子手机按久后弹「大爆炸」时指示条能否跳；系统返回手势排除；托盘与键盘起落时是否还晃（软键盘反复弹的问题可能与原来状态行收起有关，未证实）。
  - 已知取舍：一段正文落盘后、下一块出现前，页面没有任何动效（按「字在长就是反馈」做的，等用户看）。
- **聊天页通屏 + 毛玻璃（2027-01-02；只改 Android，Mac 不用重新部署）**：应用开全屏绘制；会话页消息列表铺到两条系统栏底下，顶栏通栏磨砂、输入坞与状态行是浮起的磨砂胶囊（`ui/Frost.kt`，规格 `.scratch/frosted-chat/spec.md`、`DESIGN.md` 的 `chat-page`），输入区变高时停在末尾的列表继续贴底；其余整页用 `safeDrawingPadding` 留在系统栏之内——**新加整页路由要记得套 `InsideBars`**。
  - 验证：会话页、指示条、横幅的定向测试、截图基线、`spotlessCheck` 过；Android 全量没跑。两轴评审无 P1。`StartupBehaviorTest` 仍偶发卡住（本次 1 次卡满 200 秒，随后强制重跑 8 次全过），原因没查。
  - **还差（没上过真机，装机前要问用户）**：毛玻璃在 Android 11 上的实际模糊与帧率；两条系统栏与横屏两侧；键盘升起时跟底与状态行；四个底部抽屉和对话框的系统栏 / 键盘留白（独立窗口，本次没改）；Android 15 以上的设备。
  - **另一件在查**：用户报「发送以后软键盘会反复弹几下」。只读代码没找到原因（发送只收键盘，主动叫键盘的只有「+」和搜索页），要 USB 接手机复现时抓 `dumpsys input_method` / logcat，没抓到证据前不改。
- **底部抽屉换成开源组件 dokar3/sheets（2027-01-02；到 `4781482`，只改 Android，Mac 不用重新部署）**：用户嫌 M3 的抽屉手感差（下滑再上滑还是收起：它松手不认往上甩、离开原位 56dp 就关，没有参数可改），要求直接用开源库。四个抽屉都走 `ui/AppSheet.kt`（只套配色、圆角、高度参数），带列表的用同文件的 `SheetFrame`（标题与底部按钮固定、中间滚），规格见 `DESIGN.md` 的 `app-sheet`。用户定：**手势、动画、遮罩库什么样就什么样，不自己加手势，也不给库写测试**。
  - 版本钉在 0.7.0：它把 Compose 从 1.9.3 带到 1.10.0、activity-compose 到 1.12.2；0.7.6 起要 Kotlin 2.4，升工具链时再换。没选 Compose Unstyled：它自带的弹窗外壳在抽屉升起途中碰一下就会关掉。
  - 库把整个抽屉做成一个可点的节点：测试找抽屉里的东西要加 `useUnmergedTree = true`；读屏会把里面的纯文字连成一段念。
  - 验证：相关界面测试、截图基线、`spotlessCheck` 过，全量没跑；换成这个库之后没再单独评审。
  - **还差**：手机 01-02 17:10 已装，没真机看过。看：四个抽屉的手感与外观、键盘弹出时「创建」在键盘上面、底部系统导航条颜色。

- **加载两种、报错有报错卡、空白有空白卡**（2027-01-02 用户定，已合 main、已装手机，**待用户真机看效果**）：加载只有骨架屏与浮动提示，整页转圈没了；报错一律 `ErrorCard`、空白一律 `EmptyCard`（`ui/StatusCard.kt`，各有整区大卡与嵌在面板里的横条），规矩在 `DESIGN.md` 总规矩 8，「选文件夹」页也照此换过。例外：动作的状态跟着动作走（按钮里「正在关…」、没发出去的气泡、图片框里的碎图、`AppToast`）；桌面小部件不动。
- **冷启动首页不再先闪「未连接」（2027-01-02 用户报，已合 main、已装手机，待真机看）**：真去连在后台线程起，「正在连」迟到、还会被「已连接」盖掉，首页拿初始的「未连接」画了报错卡。现在 `GrpcBridgeClient.connect` 当场就报「正在连」，`StartupBehaviorTest` 守着第一帧。没修：Mac 端 bridge 自己刚启动、hc 还没连上的那一小会儿，手机仍会先显示「hc 未连接」（bridge 分不出「首次正在连」和「真断开」）。
- **新建空间能浏览 Mac 上的文件夹（2027-01-02；到 `11b2d07`，两端都已部署装机）**：用户要「加一个选择文件夹的功能」。面板「目录」一节多一行「浏览 Mac 上的文件夹…」，同一个抽屉里换成选择页（`ui/FolderPicker.kt`，逻辑在 `chat/FolderBrowser.kt`）；协议加一元请求 `AgentsService.ListFolders`（`FolderLister.swift`）。规格 `.scratch/folder-picker/spec.md`。
  - 系统第一次让 bridge 看「文稿」「桌面」「下载」时会在 Mac 上弹窗，答之前读目录卡住：bridge 8 秒到点就回，手机提示去 Mac 上看一眼。
  - 验证：Swift `FolderListerTests` 8 条、Android 定向测试与 `spotlessCheck` 过，两端全量没跑；两轴评审无 P1，P2 已改。部署后直接请求线上 bridge，能列出个人文件夹。
  - **还差**：手机 15:36 已装，没真机点过。看：能一级级点进去并选定；系统返回键回到面板而不是关掉它（本机验过）。
  - 已知：名字以空格结尾的文件夹选了建不对（提交时去首尾空白）；`/Volumes` 被系统标成隐藏，外接盘只能手输。
  - 另见：`TabCloserLoopbackTests` 的两条 `timedOutClose…` 单独跑也时过时不过（5 次里 2 次红，限时 1.5 秒偏紧），与本次无关，没修。
- **点进会话不再先闪文字 + 新建面板「创建」一直在屏上（2027-01-02；到 `69fb368`，只改 Android）**：
  ① 用户报「点进会话先闪一下文字再显示骨架屏」：`openChat` 在 `LaunchedEffect` 里，要等第一帧画完才跑，那一帧的快照还是上一条会话（或一条都没有），于是先画出上一条的正文 /「空会话」/ 上次的「会话加载失败」。会话页改吃 `Snapshot.forChat(目标会话)`（`ui/ChatSnapshot.kt`），手机与 pad 右栏同用。给 `Snapshot` 加会话级字段时，这里也要跟着清。
  ② 用户报「新建面板要下滑才看到按钮」：只有中间滚，标题与「创建」固定，溢出侧渐隐。
  - 验证：`SnapshotForChatTest` 先红后绿，会话页 / 面板 / pad 行为测试、截图、`spotlessCheck` 过；Android 全量没跑。评审无 P1，P2 已改。有一次连着 `StartupBehaviorTest` 一起跑时卡满 9 分钟、没出结果，分开跑都过，原因没查（像下面记过的那次偶发）。
  - **还差**：01-02 15:18 已装手机，没真机看过。看三处：点进会话直接是骨架屏；空间多时「创建」不用滑就在；在「第一句」里打字时键盘不挡按钮。手机横屏弹键盘时中间剩得很少，没处理。
- **等内容一律用骨架屏（2027-01-02；到 `91cd61d`，只动 Android，Mac 不用重新部署）**：用户定「能用骨架屏的地方尽量用骨架屏」，立进 DESIGN.md 总规矩 8（含三种不用的情形）。标准件 `ui/Skeleton.kt`；会话列表（Inbox / 搜索页 / 空间内页）、空间列表、命令面板、终端读屏、工具详情、内联改动、会话信息抽屉、关标签页前的查询都换了。转圈加文字只剩「正在启动 Claude Code…」与会话页顶部胶囊。
  顺带改的行为：列表等连接最多摆 10 秒骨架（`chat/ListWait.kt`，全 app 一只表），到点写「还没连上 Mac，正在重试…」；空间页没连上时不再误报「暂无空间」；正在关标签页时两键换成一颗「正在关…」。
  - 验证：`ui` 与 `chat` 两组测试、`StartupBehaviorTest`、截图、`spotlessCheck` 过；全量没跑。两轴评审无 P1，P2 / P3 全改。手机 01-02 15:18 已装（`874bd22` 的包，下面两条也都在里面），冷启动后列表正常；骨架屏本身**没真机看过**（连得太快没截到）。
- **输入框下面的状态行 + 两处读数修复（2027-01-01；到 `fdd610c`，Mac 端已部署）**：
  ① 用户定：头部第二行只留「项目 · 分支」，模型 / effort / 上下文短条挪到输入框下面，右边加 5 小时 / 7 天额度（显示 80% 起标红）；点它开会话信息，键盘弹着时收起（`ui/chat/ComposerStatusLine.kt`，DESIGN.md `composer-status`，取代 12-20 的 `session-status-line`）。会话信息抽屉加项目 / 总 token / 压缩次数 / 缓存到期（`SessionInfoReply` 6–8 号字段）。用户明确不加：上一轮 token、输出速度、未提交改动、rules / MCP / hooks 数量、工具次数。
  ② 修「模型和用量时有时无」：读图的结果一行就上 MB，原来 512KB 的回看够不着末条助手消息；现在最多 32MB、最多 40 条助手消息（`StateSince.swift`）。下面那条「头部第二行没有模型与用量条」就是它。
  ③ 修「项目与分支显示错」：会话目录改取 `~/.claude/sessions/<pid>.json` 的 cwd，没有才用 hc 终端登记的（`CardFacts.cwd`）。
  - 验证：两端定向测试、截图、`spotlessCheck` 过，新测试先红后绿；两端全量没跑。评审无 P1 / P2。
  - **还差**：01-02 15:18 已装手机，没真机看过。要看：输入框下面那行、键盘弹起时收起、头部写的是 herdr-chat-bridge · main。
- **指示条列出整段会话 + 骨架屏 + 翻历史的固定提示（2027-01-01；到 `30980a2`，两端都已部署装机）**：
  ① 用户问「为什么指示器只显示了当前展示出来的 message」：整串（`ProjectedList`）加 `earlier_said`——没发出去的那些里你说过的每一句（编号 + 开头 60 字），指示条一打开就列全；点到还没载入的那句，用 `HistoryProjected`（每页 200 条）一次补到它再跳。等的时候自己滑开 / 回了底部 / 发了话就不跳；正重开着先等新整串，补到一半断线重连接着补。翻历史从 `AppViewModel` 抽成 `chat/HistoryPaging.kt`（+ `HistoryReach.kt`）。新旧两端互配照常，旧 Mac 只列已载入的。
  ② 第一次打开会话用骨架屏（`ui/chat/ChatSkeleton.kt`，DESIGN.md `chat-skeleton`）；新建会话等启动仍写「正在启动 Claude Code…」。
  ③ 加载历史时消息区顶部固定出「正在加载历史消息…」，从出现起至少 0.8 秒（`HistoryLoadingBadge`）。
  - 验证：定向测试（Swift 翻页 / loopback / 客户端 171 条，Android 指示条 / 翻页 / 重开 / 会话页各类）、截图与 `spotlessCheck` 过，变异验证对应用例都会红；两端全量没跑。评审无 P1，P2 全改。真机（手机 `1bef2518`，16:23）：13 句列出 13 条，点第一句跳到，提示与骨架屏都截到图。
  - 已知：`StartupBehaviorTest`「已配对时直达 Main」和别的测试类一起跑时卡死过一次（6 遍里 1 遍，卡在测试自己的 `bridgePrefs.edit`），单独跑与重跑都过，原因没查。
  - 真机会话页头部第二行当时没有模型与用量条：已查明并修好（见上一条 ②）。
- **设置页换控件 + 5.6 会话的上下文环不再全灰（2027-01-01；到 `630440b`）**：
  ① 用户问「为什么工具调用没有用切换组件」：设置页「工具调用」改成与「字体大小」同一种分段钮，档名缩短为 全部 / 精简 / 隐藏 / 仅回答，灰字只说明选中的那一档（已存的选择不丢）；「保持屏幕常亮」「额度恢复时提醒我」改用新标准件滑动开关（`Common.ToggleSwitch` + `SwitchRow`，DESIGN.md `toggle-switch`，瞬切无动画）。
  ② 用户问「Inbox 上下文进度为什么全是灰的」：bridge 的 `contextWindowTokens(forModel:)` 逐个列型号，没有 opus-5-6 / sonnet-5-6，窗口回 0，环与会话页头用量条都不画。改成 5 系整体认 1,000,000（官方模型页核过 5.6 两款）；没见过的大版本仍回 0——**出 6 系时要来补**。
  - 验证：窗口表用例先红后绿；预览截图重录（变 6 张、新 1 张）与相关 Android 定向测试、`spotlessCheck` 过；两边全量都没跑。评审无 P1，P2 已处理（360dp 窄屏下分段钮换行 / 极端字号截断记成已知边界，写在 DESIGN.md）。
  - **待用户**：①已装机的是评审返修前的包（差别只有长标签折行）；② Mac app 已于 2027-01-01 15:38 从 `0127137` 部署，三个地址在监听、hc 连接就绪；这是换统一证书后第一次装机（用户确认后加 `KIT_ACCEPT_NEW_IDENTITY=1`），以后部署不用再加。手机 Inbox 的环已看到颜色和百分比（16:23 截图）。还差：菜单栏看一眼「开机自动启动」还勾着没有；看完 `zsh mac/build.sh --release` 释放部署租约。

- **对标 Moshi 第一批（01–07）已合回 main（2027-01-01；用户拿来 https://getmoshi.app/ 说「查看功能与 UI 上的不同，开始全面抄袭」；ff 到 `80c8629`；只改 Android，bridge / 协议 / iOS 没动；spec 与工单在 `.scratch/moshi-parity/`，样稿与截图页 `prototype/moshi-parity.html`——七张票各自改前 / 改后，真截图冻结拷贝在 `prototype/moshi-parity/`，截图拍不到的状态用 HTML/CSS 仿画并标明）**：
  ① 抄录边界：第一批 = 纯 Android、协议数据已有的七件；08 语音输入 / 09 后台本地通知挪到第三批（要新开基础设施）；不抄 SSH / Mosh 终端、外网推送中继、Live Activity / Watch、浏览器预览、内嵌 HTML、主题字体图标定制、手势绑定（理由见 spec 差异表）。
  ② 七件事：设置页「屏幕 / 保持屏幕常亮」开关（开着时列表页与会话页 `keepScreenOn`，偏好 `keepScreenOnKey`）· 会话页不在底部时右下浮出「跳到底部」钮（`FloatingGlassButton`，`TailFollower.returnToTail`）· 长按 AI 正文 / 气泡文字复制原文（挂在 markdown 段落上：`MarkdownContent.longPressCopyText`；按在链接上不复制）· 会话卡左侧空间头像换成上下文环（`ContextRing`，环心写**已用**），底部横条撤掉，身份色挪到第二行行首 8dp 小点 · Inbox「完成」拆成「完成」与「已归档」（完成超 10 分钟且已读才沉，`chat/Grouping.kt` `isArchived`；已归档默认收起，标题行带条数与箭头）· Edit / Write 类工具行点开原地展开红绿 diff（`InlineDiff`，限高内滚，末行「完整详情 ›」）· 会话页头部活动 pill「N 个在跑」+ 底部面板「在跑的事」（`chat/SessionActivity.kt` `activityFor`）。规则都在 DESIGN.md 对应条目，token 与 `Theme.kt` 同 commit。
  ③ **替用户定的两处**（已汇报，想改说一声）：环写「已用」不写「剩余」（全 app 口径一致）；头像撤掉换环、身份色挪小点。
  ④ 长按复制踩的坑：最初挂在外层 Box 上，带链接的段落整段不响应——`Text` 自带 `LinkAnnotation` 的点按处理会先把整段的按下消费掉。改成段落级 + `awaitFirstDown(requireUnconsumed = false)` + 超时判定；探针又发现长按在链接上会同时复制并打开链接，加 `skipAt`（用 `TextLayoutResult.getOffsetForPosition` + `getLinkAnnotations` 查按下位置在不在链接范围里）。一次性探针核过六种情形后删掉，按「样式不加测试」不入库。
  ⑤ 评审与合并：两轴均 APPROVE-WITH-NITS（无 P0/P1），小项全部返修。合并时 main 已被另一会话推进（下面「重开不清屏」那批）：5 个文件两边都改，文本自动合并无冲突，只补了一处语义——`returnToTail` 置 `untouched = false`，与左缘指示条的跳转同口径；合并后没有重新派评审。
  ⑥ 验证：定向 38 条（Grouping 11 / ToolPresentation 16 / Activity 3 / 另一会话的 ChatScreenReopen 8）+ 合并后交叉面 134 条（17 类：UserRail / ChatScreen* / ChatVisibility / ui.chat.* / 气泡 / 工具详情 / 翻页）全绿；预览截图重录 83 张 0 失败——变 10 张（全是带「已归档」标题行的页面：条数挪到行末）、新 2 张（整页设置 390×1500、聊天头带活动 pill，之前没有任何预览拍得到 01 的开关行和 07 的 pill），其余 71 张字节不变。**Android 全量套件 + `spotlessCheck` + `assembleRelease` 没跑**（机器整段被别的会话占满，按「交付优先」放到出包之后）。
  - **待用户**：① 真机眼验——**包已装**：2027-01-01 12:53 另一会话从 main 出包并装机（手机 `1bef2518`，debug 50.9 MB；main 当时 `640a00d`，含这批），用户说「停下吧，已经装了」，moshi-parity 这边没再出包；② 眼验清单：环的读数与会话页头部第二行对得上 · 完成超 10 分钟的会话沉进「已归档」、点开能展开 · 翻上去出「跳到底部」钮、点了回底并恢复跟底 · 长按正文出「已复制」、长按链接不复制 · 改文件的工具行点开见红绿 diff · 有子会话在跑时头部出 pill、点开面板 · 常亮开关开着不锁屏；③ 全量套件等机器空了跑一次。
  - 候补（不阻塞、未开票）：RetryLabel 与 SectionHeader 两处度量小重复；`FloatingGlassButton` 没有 Preview；InlineDiff 几处间距未入 token；长按链接松手会打开链接（改动前就有）。
- **手机重开同一条会话不再清屏、不丢滚动位置（2027-01-01，用户报「重新进入老是 loading，看到一半锁屏回来又重新加载」；ff 到 `bc887d0`；只改 Android，bridge / 协议 / iOS 没动）**：
  ① 根因：退到后台会主动关会话流（不变），回来 `ChatStore.open` 先清空消息再等整串，列表连同滚动状态被拆掉重建；断线重连同一条路。
  ② 现在同一条会话重开时画面留着（`refreshing`），新整串到了按编号接上（翻出来的更早消息也留着）；离开时停在底部才跟到最新，其余原地不动；从列表点进来的落在最新一条。超过 1 秒没更新成才出顶部「更新中…」，失败是「没更新成 · 点按重试」。规则在 DESIGN.md「重开不丢画面」与 `ui/chat/TailFollow.kt`。
  ③ 重开时整串要 200 条（`ChatStore.REOPEN_LIMIT`，第一次打开仍是 50）；离开期间新增超过 200 条、或 `/clear` 了才重新落到末尾。顺带：后台里重连成功不再把流开起来。
  - 验证：`ChatStoreReopenTest` / `ChatScreenReopenTest` 与相关定向测试、`spotlessCheck` 过；全量与截图比对没跑。两轴评审无 P1，三条 P2 已返修（返修后没再评）。
  - **待用户**：装机后真机眼验。已知边界：app 进程在后台被系统杀掉后再进来，仍是重新加载、落到末尾。
  - `feature/moshi-parity` 也改了 `ChatScreen.kt` / `TailFollow.kt` / `AppViewModel.kt`，它合回来前要先并 main。

- **「每次提交就推送」进了 AGENTS.md；推送被 Mimosa 的 Git 门禁拦下，等用户调门禁后再推（2026-12-28）**：用户拍板「每次提交就推送，写在 AGENTS.md 里」——落在 AGENTS.md「硬规则」（commit 完立刻 push 所在分支；被门禁拦下就停下说明，不绕过、不改门禁配置；用户选了只写本仓库、不写全局）。第一次推送就被 ZCode 的 Mimosa 插件拦下：它在 `git push` 前做深度扫描，报 21 个高危（= 11 处 sink + 10 条依附其上的「可达链路」告警），强制拒绝。查明的事实：① **这条规则等于「Python 里凡内置 `open(..., "w")` 一律报路径穿越高危」**——拿它的标准输入扫描实测：字面量路径、加了 realpath + startswith / commonpath / 拒绝 `..` 的校验、`basename`、`pathlib.relative_to`、自写校验函数，全都照样报；读模式、追加模式、`io.open`、`os.open`、`tempfile`、`Path.write_text` 不报。② 被报的 11 处全在旧的开发脚本与测试夹具里（`scripts/mods-spike/spike.py` ×6、`analyze.py` ×1、`HerdrBridgeKit/Tests/HerdrBridgeKitTests/Fixtures/fake_claude.py` ×2、`HerdrBridgeKit/scripts/record-omp-fixtures.py` ×2），当天的提交没碰过。③ 项目安全策略（`mimosa policy init` → `.mimosa/security-policy.json` 的 `threatModel.exclusions`，字符串数组）试过精确路径 / 通配符 / 规则名 / CWE 号，审计结果纹丝不动——管不到这条规则；实验文件已删（模板里带 `blockPrivateNetworks`、`forbidShell` 等开关，这个 app 本来就连内网地址，留着可能多出告警）。④ 台账（ledger）与 backlog 只记录、不驳回。⑤ 门禁只拦经 ZCode 工具发起的 push：仓库里没有原生 git 钩子（`core.hooksPath` 未设），终端里手动 `git push` 是通的。插件规则包与钩子脚本都是加密打包的，以上全是实测得出。
  - 处置：用户先选「我来修 21 处」「策略文件里记排除」，两条都走不通后如实回报；最终选「用户自己把门禁调成 `MIMOSA_GIT_GATE_MODE=warn`，我再推」。**这个变量要设进 ZCode 应用进程的环境**（钩子由 ZCode 直接拉起；ZCode 是 launchd 起的 GUI 进程，`~/.zshrc` 里设没用——要 `launchctl setenv MIMOSA_GIT_GATE_MODE warn` 后重启 ZCode，或从设了变量的终端启动 ZCode）；`~/.zcode/cli/config.json` 没有 `env` 配置项。
  - **待用户**：① 设好变量后说一声，我推 main（本地领先 origin 8 个提交：浮动「+」的 5 个 + AGENTS.md 的 + 本条）；等不及可先在终端手动 `git push origin main`。② 门禁调好之前，新写或改 Python 只要出现 `open(..., "w")`，经 ZCode 的推送就会被拦。
- **列表页的浮动「+」放大到 40dp、外面加 48dp 触达层（2026-12-28，用户报「新增会话的 + 按钮有点小了，这个 float 的添加按钮是常见的设计方案吗」，在选项里选定「40dp 视觉 + 48dp 透明触达层」；ff 到 `2b02425` = `293f990` + 评审返修 `2b02425`，随后按用户拍板删掉测试 `9caa7ea`；只改 Android，bridge / 协议 / iOS 没动）**：
  ① 形态不变——右下角悬浮按钮就是 Material 的 FAB，聊天类 app 的常见放法（Telegram / Slack / Google Messages）；只改尺寸：视觉圆 28dp → **40dp**（里面的「+」14 → 20dp，与输入栏的 + 同大），外面一圈透明的 **48dp 触达层**。视觉圆在屏幕上的位置没变（右缘 16dp、底边离底 88dp：`Fab` 里用 `offset` 把触达层多出的 4dp 推回去），带按钮的列表底部留白 130 → 142dp，触达层离悬浮胶囊顶还有 10dp。
  ② **触达层必须是一个真占位的可点节点**：Compose 的命中测试里，普通 `clickable` 自带的 48dp 兜底（`minimumInteractiveComponentSize()`、Material 的 `IconButton` 也一样）只在那个位置没有别的东西被直接点中时才生效——按钮底下是滚动的列表行，圈里的点按就归那一行。所以 `Fab`（Common.kt）改成两层：外层 48dp `clickable`（`indication = null`），内层 40dp 视觉圆经共用的 `InteractionSource` 画主题的按压反馈、裁进圆。这是拿一次性探针在「底下垫一层可点的东西」的场景里量出来的：单链写法（哪怕加了 `minimumInteractiveComponentSize()`）在视觉圆外 1–12dp 全归底板，外层 48dp 可点的写法圈内归按钮。
  - 规范在 DESIGN.md（`spacing.fab*` / `list-clearance-with-fab` / `components.fab`，与 Theme.kt 同 commit）。**一开始跟用户说「点击区域就是 28dp 的圆」是错的**（Compose 有兜底），当场在对话里更正过；准确说法见 ②。
  - 验证：开发时写过行为测试 `FabTouchTargetTest` 两条（底下垫着可点的一层时，触达层内归按钮、层外归底下那层）：先红后绿，变异验证（把 `clickable` 挪回视觉圆）第一条红——**这对用例后来按用户拍板删了（见下），触达行为现在没有测试钉**。按压反馈用一次性像素探针看过：按在圆心或触达圈里，视觉圆内进入按压态、触达圈的透明部分不变色（探针已删，没入库——样式不加测试）。截图基线：先对全部 80 张跑 verify，恰好 14 张变（都是左栏为列表页的页面：手机 Inbox / Spaces / 空态，pad 六种 × 两个宽度），只重录这 14 张，其余 66 张字节相同；不该有「+」的手机设置页与 pad 搜索页逐像素没变。带着那两条用例时的全量 663 条 0 失败（含截图比对）+ `spotlessCheck`；返修后只重跑了定向 93 条（含 80 张截图比对），全量没有重跑。两轴评审均 APPROVE-WITH-NITS：规范轴 2 条 P3（变量改名、注释）已返修；规格轴 1 条 P2 = 新增测试与「样式 / 文案改动不加测试」拍板的张力——**问了用户，用户拍板删掉**（`9caa7ea`：删测试，DESIGN.md 的 `fab` 条目改注「没有测试钉」；删后 `spotlessCheck` 与测试代码编译过，全量没有重跑，main 上回到 661 条）；1 条 P3（48 取主题缺省值、没另立 token）与 DESIGN.md 措辞一致，没改。
  - **待用户**：① APK 从 main `2b02425` 出（`android/app/build/outputs/apk/debug/app-debug.apk`，12-28 14:27，49.5 MB），**14:36 已装到手机 `1bef2518`**（出包时 app 正在前台，问过用户「现在装吗」、用户选「现在装」；装完把 app 拉回前台。之后 main 只删了一个测试文件，app 代码没变，包不用重出），Pad 没装；② 真机眼验：列表页「+」的大小与位置，点它的边缘好不好点，按压时反馈只在圆里；③ 还嫌大或嫌小，改 `S.fab` / `S.fabGlyph` 两个 token 即可（与 DESIGN.md 同 commit）。
  - 已知边界：40dp 的按钮会盖住列表末项右下角的一点内容（悬浮按钮压在滚动的列表上本来就这样，滚到底时有 142dp 留白保证末项完整滚出来）；触达层 48dp 取的是 Material 的缺省值，主题里没人改它。
- **手机上的四件事收官：已合回 main，Mac 与手机都已更新，用户说「没问题了」（2026-12-27；用户 12-26 报「没法新建会话、没法关 tab、没法改置顶、子代理的会话跑进用户那一栏、没有 User Message 指示」；ff 到 `c24f17e`；bridge、协议、Android 都改了，iOS 只保证能编译，Mods 没动；spec 在 `.scratch/session-actions/`）**：
  ① **新建会话报错**：Mac 上其实建成了，是手机立刻打开时 Claude Code 还没启动完、hc 还没把它认成 agent，bridge 当场回 `not_an_agent`。现在 bridge 记着刚建出来的终端（`FreshSessions`），打开时等它就绪，最多 45 秒；停在「信任这个文件夹」、启动后就退出了立刻说，都带原因（`session_not_ready`）；手机退出会话页就停等。
  ② **长按会话卡片**：置顶 / 取消置顶（写 `herdr.pinned`，点了立刻生效、失败退回）、关闭标签页（先问清里面有几个终端、谁在回复、几个子任务、会不会连空间一起关，确认了才关）。关走 `herdr-app do tab.close`，**永远带标签页 id**（省了会关掉 Mac 上当前那个）；关之前重查一遍，标签页、里面是哪几个终端、是否连空间一起关有一样变了就不关；关的命令没等到回复再查一遍，说不准就说「不确定关没关」。
  ③ **队友 / 别的会话发来的消息不再进你的气泡**：改成一行居中的「<谁> 发来消息」，历史与实时同一口径，整条都是那个固定结构才算（你自己贴一段再接着说不受影响）；它开启的一轮，「正在回复」的计时从它算起。
  ④ **会话页左缘指示条**（`user-rail`）：一句你说过的话一条短横线，点一条跳到那句，按住上下滑先看开头再松手跳。当时只列已经载进来的，2027-01-01 起列出整段会话（见「下一步」第一条）。
  - 验证：Swift 全量 77 + 764 条、Android 全量 676 条（含截图比对）+ `spotlessCheck` + `assembleRelease`、iOS `xcodebuild` 都过；Android 那次在 `0cecfaf` 上跑，之后只改了 bridge 一处判断与文档。两轴评审第一轮都打回（最重一条：关之前只比终端数目，换了一个终端照样会关），返修后都通过。关键几处把修复拿掉重跑过，用例都会红。
  - **部署与合并**：Mac 2026-12-27 00:42 装，手机 `DT2002C` 的包 00:45 经 RemoteSync 发过去、用户自己装。当时 Mac 上跑的是还没合并的 `feature/remote-link`，所以先把两边合成一条分支 `feature/actions-link` 再装；用户试过之后整条快进合回 main，**remote-link 随它一起进了 main**，部署租约已释放。在跑的 app 就是现在 main 的代码。
  - 给了用户一张五条的清单（新建、长按关标签页、置顶、指示条、切换网络），用户回的是一句「没问题了」，没有逐条说；空间里最后一个标签页连空间一起关、一个标签页里有多个终端这两种没单独确认过。
  - 合并后的验证：Swift 全量 72 + 712 条、Android 661 条 + `spotlessCheck` + `assembleRelease`、iOS `xcodebuild` 都过；两边各自评审过，合起来没另开评审。部署后新进程在 Tailscale、飞连、局域网三个地址都在听，`LiveAppTests`（新加一条只读的：每条会话都查得到自己的标签页）对三个地址各跑一遍全过，10 条会话都找到。
  - 顺带修了一处闪退（`acb0f42`，早就有的毛病，不是这次带来的）：偏好已经在内存里时（小部件刚在同一个进程里刷新过），`AppViewModel` 构造到一半就收到它、用到还没初始化的字段，打开 app 就崩；概率很低，加压反复构造才稳定复现。
- **首页额度小条「时有时无」已修并部署（2026-12-20，用户问「首页 5 小时和一周额度为什么有时有有时没有」；ff 到 `fa41a8a`：`37e21cb` + 评审返修 `fa41a8a`；只改 bridge、测试与文档，Android / Mods / iOS 没动，手机和 Pad 不用换包；03:55 从 main 部署，部署租约归 main）**：根因 = Android 把每条 Watch `snapshot` 当全量替换、清掉读数（session-info 03 为了「bridge 重启后不挂旧小条」定的），而 bridge 在空间聚合变化（会话开关、开始 / 结束一轮）与 hc 重建时都会重推 snapshot，读数却只在流开头发过一次——重推后小条消失，要等下一次 Mods 上报才回来，快照晚于那次上报就一直没有。修法 = 流上每条 snapshot 之后手上有读数就紧跟一条 `usage`（`AgentsService.merged`，经 `AccountUsageBoard.withCurrent` 在用量板上取并发出，与 `record` 排同一条队、不会拿旧的盖新的）；没有读数不发。契约写进 proto `Watch` 注释与技术方案 §5.3。
  - 验证：回归 3 条（重推后有读数 / 没读数不发 / 普通增量后不重发），修复前第一条红（序列 `[snapshot, status, usage, snapshot, gone]`）；变异 4 个全杀；全量 `--no-parallel` 816 条绿（77 + 739，在 `37e21cb` 上），返修 `fa41a8a` 之后只跑了定向 24 条（全量没有重跑）；两轴评审一轮，都是 APPROVE-WITH-NITS（规范轴 P3 ×2：参数同名已改、理由句重复未改；规格轴 P3 ×1：补发与新读数交错，已修；返修增量规范轴复核通过，规格轴复核没跑完）。部署后对真实 bridge：新进程 03:55 起、两个地址在听、日志有新的启动行。iOS 编译没跑（用户规矩）、Android 没改没跑。
  - **待用户**：真机眼验——开关会话、让会话跑一轮，首页小条不再消失；眼验完 `zsh mac/build.sh --release` 释放部署租约。
  - 已知边界：bridge 重启后用量板是空的，小条要等任一会话的 Mods 报一次才有（沿用「不落盘、不挂旧小条」）；Android 收到 snapshot 与紧跟的 usage 是两次主线程派发，理论上可能有一帧看不到小条；App 被杀重开后读数从 bridge 重新拿（手机不存盘）。
- **Android 安装包瘦身：去掉 Material 图标库（2026-12-20，用户问「86m？为什么这么大？」、听完构成后拍板「砍」；ff 到 `edac963` = `de62631` + 评审修改 `edac963`；只改 Android，bridge / 协议 / iOS 没动）**：
  ① 起因：debug 包 83,039,251 字节（83.0 MB），方法代码 50.3 MB 里 `material-icons-extended` 一家占 24.4 MB（10660 个图标类），应用只用 31 枚；而且 material3（1.4.0）对图标库既无编译期也无运行期依赖，之前能用纯属全量库捎带。
  ② 改法：31 枚图标的路径数据从 AndroidX 图标库 1.7.8 的源码包转写进 `ui/IconVectors.kt`（一条路径一段 SVG 路径字符串；3 枚带 autoMirror），`ui/HerdrIcons.kt` 全部改指向它（31 个公开名字与类型不变），`SpacesScreen` / `ScanPairScreen` 两处直接写的 `Icons.AutoMirrored.Filled.ArrowBack` 改走 `HerdrIcons.Back`；`app/build.gradle.kts` 与 `gradle/libs.versions.toml` 各删一行依赖，**应用不再依赖任何 Material 图标库**。规范在 DESIGN.md「组件组织 3 图标集中」；规格、生成脚本 `gen.py` 与逐节点对照测试的副本在 `.scratch/apk-slim-icons/`（以后加图标照那里的办法）。
  ③ 验证：临时的逐节点对照测试（31 对，画布 / 路径数据 / 填充 / 填充类型 / 描边参数 / autoMirror 逐属性比）全绿——它抓到过一处真实差异（库里每条路径的描边默认值是线宽 1 / Bevel / 斜接比 1，照搬后才绿），变异验证：去掉 3 处 autoMirror → 红、报的正是那 3 枚；全量 632 条绿、0 张截图基线变动；两轴评审均 APPROVE-WITH-NITS（规范轴 4 条 P3：「逐字照搬」的措辞已改成「转写、逐节点相同」、分支名改成与 worktree 目录同名、`.scratch` 材料已入库，DESIGN.md 跟代码同一个提交是有意的；规格轴 1 条 P2 = 本条 HANDOFF）。
  ④ 包大小：83,039,251 → **49,075,337 字节（83.0 → 49.1 MB）**，两个包都是 `assembleDebug` 干净构建后 `stat` 量的；dex 合计 80.2 → 47.4 MB、类 38451 → 27115。**增量构建出来的包会大 1 MB 左右**（zip 里留着旧条目的空隙，实测 50.4 MB），量大小要干净构建。
  - 没做 / 待用户定：第二刀（release 打开 `isMinifyEnabled` + `isShrinkResources`，要给 gRPC / protobuf / kotlinx-serialization 补 keep 规则并验证）用户没拍板；剩下的大头是 Compose 10.3 MB、AndroidX 5.3 MB、gRPC + protobuf 5.1 MB。新包在 `android/app/build/outputs/apk/debug/app-debug.apk`（main `edac963`），界面内容和手机上那个 83 MB 的包一样，没往手机传。
- **会话页头部两行（harness logo + 标题 / 目录 · 分支 · 模型 · effort · 上下文条）+ 浮动「+」缩到 28dp（2026-12-20，用户直报的 UI 改动；第一版 ff 到 `ca9f6cb`，用户看了截图后改定第二版 ff 到 `e412515`，再报「Badge 为什么那么大啊，应该和文字等高」后改定第三版 ff 到 `4769ed3`；只改 Android，bridge / 协议 / iOS 没动）**：
  ① 列表页右下角的浮动「+」56dp → 48dp → **28dp**（里面的「+」现在 14dp，带按钮的列表底部预留 130dp）。
  ② 会话页头部**只有两行**（用户定「一行标题加 harness，其他放第二行」）：第一行 = harness logo + 标题（`ChatHeader` 的 `harness` 槽，logo 跟标题行顶对齐）；第二行 = 「项目目录 · 分支」· 模型（浅底黑字的高亮小签，`SessionStatusLine` 里的 `ModelTag`：与同一行文字同字号 12sp、签高 14sp——12sp 文字自己的字身框，所以整块和邻字等高、基线对齐；左右内距 6dp、没有上下内距；最大宽 96dp）· effort · 上下文用量进度条（标准件 `UsageBar`，分档与会话卡底部那条同一套）· 已用百分比（`ui/chat/SessionStatusLine.kt`，内容 = 纯函数 `chat/SessionStatus.kt`）。第二行自己量宽度：模型 / effort / 百分比按内容定宽，位置文字最多用到「给进度条留下 46dp」为止，进度条吃掉余下全部。数据是协议里已有的 `Agent.model / effort / context_used_tokens / context_window_tokens`，缺哪项不出。logo：Claude Code 与 opencode 取自 svgl.app（opencode 用深色底版本），**svgl 上没有 omp**、omp 用它仓库的官方图形。规范在 DESIGN.md（`chat-header` / `session-status-line` / `badge-text` / `session-model-pad` / `harness-logo` / `fab`）。
  - 验证（第二版）：Android 全量 632 条绿（含截图比对与 `spotlessCheck`）；重录 17 张基线（手机 Inbox / Spaces / 空态页各 1、pad 双栏 12、会话头 `ChatHeaderStatus600` / `840`）。第一版过过一轮两轴评审（均 APPROVE-WITH-NITS，已返修）；第二版是用户拍板的设计变更，没再开评审。第二版的排版代码第一遍写出来**缺段会抛异常**（第二行里没有某一段时闪退；临时预览抓到的）——已修，补了一条行为测试（「只有认得出的 harness … 不崩」），变异验证过（去掉修复 → 它和「只有模型」那条都红）。**没在真机上看过**（两次出包手机和 Pad 都没连电脑）。第三版（Badge 等高）：Android 全量 632 条绿（含截图比对；spotless 同基线）；重录会话头 `ChatHeaderStatus600` / `840` 两张基线。签高试了三档对比——13sp 渲染出来模型名里 `p` 的尾巴贴到签底、16sp 比邻字明显高一截，定 14sp；这个数是我看着截图定的，用户还没看过。同样没在真机上看过（三次出包都没连设备）。
  - **待用户**：① APK（main `4769ed3` 出，三版都在里面）12-20 05:01 已经 RemoteSync 传到手机（`DT2002C`，待用户在手机上点开安装；是绕开 Mac 端 RemoteSync 应用的 bug 用配对令牌直传的，见记忆 remotesync-send-from-herdr——那个 bug 当时没修），Pad 还没传；② 真机眼验：列表页的「+」（28dp 是「看看」，大小还可能再调——**12-28 已改为 40dp，见上一条**）、会话页头部的两行——重点看模型小签是不是和旁边的字等高（签高 14sp 是我对比后定的，也还可能再调）。
  - 已知边界：列表卡片头像上的 agent 小角标（`AgentBadge`）还是原来的单色图形——Claude Code 在列表里是星芒、在会话页里是 svgl 的方块图形，同一个 agent 两处图形不同，要不要统一待用户定；omp 的 logo 不来自 svgl；360dp 宽的手机上模型名很长时，第二行的「目录 · 分支」会被挤到只剩省略号（进度条保底 46dp）；pad 双栏右栏的截图基线里那条会话没有模型 / 上下文数据，所以基线里看不到第二行（会话头的 840dp 基线有）。
- **会话页每一块显示时间（message-time，2026-12-20，用户要「app 每条信息都应该有时间展示」，ff 到 `53efae6`：`5d7f555` + 评审修改 `53efae6`；只改 Android，bridge / 协议 / iOS 没动）**：会话页里每一块的下方、靠右多一行小字，写这一块的时间——用户气泡、AI 正文、思考块、工具组、图片、提示行都有；每轮最后一块照旧带「⏱ 耗时」，现在和时间合成一行（`14:02 · ⏱ 1m 03s`）。写法：今天「14:02」、昨天「昨天 23:50」、今年更早「12月18日 03:12」、不是今年带年份，按手机所在时区。数据是协议里早就有的 `ProjectedEntry.ts`（这一条第一行的时间戳），此前只用来算耗时；工具组取组里第一个工具所在那条的时间。规范在 DESIGN.md（`block-meta` / `block-meta-top`），规格与评审记录在 `.scratch/message-time/spec.md`。
  - 验证：定向 87 条绿（新测试 5、周边纯函数 34、会话页两个行为测试 10、会话页相关截图比对 38 张，基线 0 张变化）；变异 4 个全杀（第一轮有一个活着：测试里的「现在」取在正午，东八区与 UTC 是同一天，测不出「今天按哪个时区算」，挪到凌晨后杀掉）；临时录了一张带时间的预览图看过，看完已删。**没跑 Android 全量**（机器负载 20+，按用户规矩不拿全量挡在出包前面）；上一条的全量 626 条绿是这次合并之前的。两轴评审各一轮均 APPROVE-WITH-NITS，没有 P0 / P1（规范轴 1 条 P2 = 用词违反术语表，已改；规格轴 2 条 P3 已处理）。变基时与上一条在 DESIGN.md 上撞了两处（都在 `fab` 行旁），逐行核对过两个方向的差异后才合的。**没在真机上看过**（出包时没有设备连着）。
  - **待用户**：① 连上设备后装 `android/app/build/outputs/apk/debug/app-debug.apk`（main `53efae6` 出，12-20 00:19；包里已核实带新代码，也带上一条的状态行）；② 真机眼验：进任意有历史的会话——每块下面靠右有时间，不是今天的带日期，每轮最后一块是「时间 · ⏱ 耗时」。
  - **待用户定**：「正在生成中」的内容（刚发出的那句、正在冒字的回复、正在跑的工具卡）现在不带时间，等写进 Mac 的会话记录才出现——协议里这类内容没有时间字段。要不要让它们也立刻有时间：要准，得改协议、bridge 补一个字段并重新部署。
  - 已知边界：进行中的块不带时间；并进了进行中工具卡的工具组整组暂不出时间，落盘后出现；页面跨过午夜开着时，已算好的签要到消息列表变化才重算（只是少一个「昨天」）；`DisplayBlock` → 消息编号的 `when` 现在有三份，评审留着下次动到时收编。
- **tailscale-feilian「bridge 同时走 Tailscale 和飞连」已合并部署（2026-12-17，ff 到 `e528183`：`a247d08` + `59cb6a8` + `0c80128` + `422913a` + 文档 `b1ee9ce` + 评审返修 `9137f59` + 测试 `e528183`；bridge 19:12 从 main 部署，APK 19:10 从 main 出、19:20 已装手机；部署租约仍归 main）**：这台 Mac 上 Tailscale 应用已删，bridge 原先把「监听地址必须等于 `tailscale ip -4`、非回环来源必须过 whois」写死，只能绑回环、手机连不上。现在 bridge 自动判自己在哪种网上（`tailscale ip -4` 读得到地址就是 Tailscale，否则本机有私网 IPv4 就是飞连），Tailscale 下只绑它的地址，飞连下隧道地址与局域网地址都绑（局域网是第二轮补的，见下一条；2026-12-18 起几种网同时绑，见 multi-network 条）；来源按网段准入（Tailscale 照旧另有 whois，飞连没有），网卡的 IPv4 变了就先在新地址上起服务端再停旧的；协议与配对码的字段没改。四个取舍按 handoff 第 6 节的建议做法落地——**未经用户逐条拍板**：① 绑本机在当前这种网上的地址，不绑所有网卡；② 飞连下接受「令牌对 + 来源在私网网段」；③ Android 清单全局放开明文、靠准入挡；④ Mac 换地址后手机重新扫码。记录在 `.scratch/tailscale-feilian/handoff.md` 第 11 节，口径在技术方案 §5.1 / §7.2 / §9 第 16 条，ADR 0003。
  - 验证：Swift 全量 `--no-parallel` 799 条绿（75 + 724，在返修代码 `9137f59` 上；之后的 `e528183` 只改了一条测试的写法，那组单独连跑 8 遍绿）；Android 全量 601 条绿（含截图比对；spotless 仍只有 main 上那 3 个历史未格式化文件）。两轴评审合并前一次：规范轴 REQUEST-CHANGES——2 条 P1（地址变化的重判没有单飞，两件同时判会各起一个服务端；技术方案 §7.5 与 `android/README.md` 漏改）→ 返修后复审 APPROVE；规格轴 APPROVE-WITH-NITS——同一条并发问题定 P2，另有死代码与重听失败时收起显示 → 返修后通过。部署后对真实 bridge 核验：`lsof` 见 `192.168.56.114:7790`，日志 `bridge 启动：192.168.56.114:7790（飞连；…）`；从这个地址带令牌 Watch 拿到快照（10 agents / 11 spaces；来源是本机的私网地址、不是回环，走的是飞连那条准入），错令牌 `UNAUTHENTICATED`。APK 包内清单核实是全局 `usesCleartextTraffic=true`、没有按地址放行的配置。
  - **待用户**：① 手机 19:20 已装 `android/app/build/outputs/apk/debug/app-debug.apk`（12-17 19:10 从 main 出；第二轮没改 Android，不用换包），Pad 还没装——**旧包只对那一个写死的 Tailscale 地址放行明文，不换包连不上飞连**；② 真机：手机连着飞连，Mac 菜单栏「显示配对二维码」扫码 → 发一条消息；两台在同一个办公室 Wi-Fi、都不开飞连也连一次；③ **Mac 重连一次飞连**（地址会变）：看菜单栏的监听地址有没有自己换到新地址、日志里有没有「本机的地址变了：bridge 改在 … 上监听」，手机重新扫码后能不能连——这一条自动化测试钉不住（系统通知只能由系统发出，别的进程替系统喊一声送达不了，实测），只有生命周期用例；④ 眼验完 `zsh mac/build.sh --release`。
  - 已知边界（技术方案 §9 第 16 条）：飞连下鉴权比 Tailscale 弱——同一个网段里拿到令牌的设备就能进，办公室 Wi-Fi 里不开飞连的也连得上，要拒绝某台设备只能换令牌；Mac 换地址后手机要重新扫码；Tailscale 那条路只有原有单测兜着、这台 Mac 验不了；手机端不显示 Mac 在哪种网上（只在 Mac 的菜单与日志里）；iOS 到私网地址的明文 gRPC 没在真机上走过（iOS 只改了文案）。
- **tailscale-feilian 第二轮「飞连下一并监听局域网地址」已合并部署（2026-12-17 晚，ff 到 `1889488`：`4738e24` + 评审返修 `0420519` + 文档 `0efee21` + 小项收紧 `8bffac9` + 测试注释 `1889488`；bridge 20:21 从 main 部署）**：起因是拿真机试第一轮——手机连着办公室 Wi-Fi、没开飞连，ping 不通 Mac 的隧道地址、局域网地址上 7790 被拒，和目标里「或者在同一个局域网里」不符。一个地址伺候不了手机的两种状态（开着飞连到不了 Mac 的局域网地址，没开到不了隧道地址）。现在飞连下两个地址都绑（每个地址各一个服务端、同一套源与鉴权），`relisten` 按一组地址对齐（先起缺的再停多的）；配对二维码窗口按手机开没开飞连分两张，说明与码里的地址一致，码里的地址变了二维码跟着换；菜单多一行「局域网也听着」。Tailscale 下不绑局域网地址，行为与原来一样；协议与配对码字段没改，Android 没改。
  - 验证：Swift 全量 `--no-parallel` 807 条绿（75 + 732，在 `1889488` 上）；iOS `xcodebuild` 通过。并行跑全量时有几条时序用例掉（`OmpQuestionLoopbackTests`、`ProjectedBranchesTests`、已知的那条 `ServerTransportTests`）：这几组在 main 与本分支上各单独连跑 3 遍都绿、文件是 12-03 / 12-07 的，不在这次改动里——「既有的负载敏感」是推断。两轴评审：规格轴 REQUEST-CHANGES（P1 局域网地址变了二维码不重建、P2 只有局域网时说明却让手机开飞连、P3 ×2），规范轴 APPROVE-WITH-NITS；返修后窄范围复审均通过（另给的 2 条 P3 已收紧）。变异验证 3 处（`hostIsTunnel` 的三处赋值）全杀。部署后对真实 bridge：`lsof` 见 `192.168.56.114:7790` 与 `172.28.96.235:7790` 是同一个进程；日志 `bridge 启动：192.168.56.114:7790 · 172.28.96.235:7790（飞连；…）`；两个地址各带令牌 Watch 拿到快照（11 agents / 11 spaces）、错令牌 `UNAUTHENTICATED`；起来 3.5 小时后 CPU 0%、80MB，日志里没有报错与重听。
  - **待用户**：① 手机不开飞连、和 Mac 同一个办公室 Wi-Fi，扫「手机没开飞连」那张码 → 发一条消息（Mac 这头核过局域网地址已监听、带令牌能 Watch；手机那头没验——部署时手机没插）；② 配对二维码窗口没有人眼看过（mac app 没有界面测试，这轮两条评审发现都是读代码修的）；③ 多网卡的 Mac（有线 + Wi-Fi、虚拟网卡）上局域网地址取的是默认网络那张网卡上的，可能不是手机到得了的那个——没验过，`listen` 里写死地址可以绕开。
  - **已做成（2026-12-18）**：Tailscale / 飞连 / 局域网同时在线、手机存下全部地址挨个试——见下一条 multi-network。
- **multi-network「bridge 同时监听几种网，手机按优先级自动选」已合并部署（2026-12-18 凌晨，ff 到 `4e8c1ed`：spec `9162258` + `48351a7` + `6e77c5c` + 文档 `a36d042` + 收紧 `025ce29` + 评审返修 `4e8c1ed`；bridge 01:22 从 main 部署；APK 01:23 从 main 出、手机没插没装）**：起因是用户 12-18 问「做成同时在线，可以设置优先级吗？」。现在 Mac 在哪几种网上就监听哪几个地址（Tailscale / 飞连隧道 / 局域网，各一个服务端、各用各的准入，不再二选一）；配对码多带一个可选的 `hosts`（全部地址，按优先级排，第一个就是原来的 `host:port`；`v` 不变、旧 app 忽略），Mac 的配对窗口回到一张码；Android 把地址都存下，先试上次连上的，一个地址 6 秒内没就绪换下一个，连上的记住（设置页显示的就是它），小部件刷新同样挨个试。**默认优先级 Tailscale → 飞连 → 局域网，是固定顺序、没有手动设置的入口——这是实现方的建议（开工前告诉过用户，用户没回复），要不要加手动入口待用户定。** 协议没改；iOS 只保证编译（只认排第一的地址）。记录在 `.scratch/multi-network/spec.md`，口径在技术方案 §5.1 / §7.2 / §9 第 16 条、ADR 0004。
  - 验证：Swift 全量 `--no-parallel` 814 条绿（77 + 737）；Android 全量 628 条绿（新增 27 条）；iOS `xcodebuild` 通过。变异验证 kit 8 处全杀、Android 11 处杀（另 1 处查出是多余代码，已删）、返修后复核 3 处全杀。两轴评审一次：规范轴无硬违规——P2 ×1（没人调用的单地址重载）+ P3 ×5，已修；规格轴无 P0 / P1——P2 ×1（就是上面「待用户定」那条）、P3 ×3。部署后对真实 bridge：`lsof` 见 `192.168.56.114:7790` 与 `172.28.96.235:7790` 同一个进程，日志 `bridge 启动：…（飞连 · 局域网；…）`，两个地址各带令牌 Watch 通、错令牌 `UNAUTHENTICATED`。这台 Mac 上没有 Tailscale，「三口同时监听」只有单测兜着。
  - **真机核验（2026-12-19 13:24–13:28，手机 `1bef2518`）**：新包 13:24 装上（当时前台是微信、没抢前台，配对数据保留）；手机连着办公室 Wi-Fi `172.28.96.60`、没开飞连——从手机 `nc` 探 Mac 的局域网地址 `172.28.96.235:7790` 通、隧道地址 `192.168.56.114:7790` 不通。用户扫新码后 `adb logcat -d -s GrpcBridge`：`channel shutdown（connect 换目标）` → 连隧道地址约 6 秒 → `连不上 192.168.56.114:7790，换地址 → 172.28.96.235:7790` → 47ms 后 `channel READY`；prefs 里 `urls` 存下两个地址、`url` 变成局域网地址（记住了）；Mac 上 `lsof` 见 `172.28.96.235:7790->172.28.96.60` 已建立。13:30 用户开了飞连（手机多了 `tun0 192.168.56.94`）：`脱离 READY` → 约 5.7 秒后 `连不上 172.28.96.235:7790，换地址 → 192.168.56.114:7790` → 325ms 后 `channel READY`；`url` 变回隧道地址；Mac 上 `lsof` 见 `192.168.56.114:7790->192.168.56.94` 已建立。同一地址重连的那一下（13:31:06）新旧两个 socket 并存了几秒、随后旧的那个关掉，手机侧稳定时只有一个 socket。发消息用户说之前测过没问题、这次没重发。部署租约 2026-12-19 13:36 已释放（用户说「你来释放」，`zsh mac/build.sh --release`，只删租约文件、不碰在跑的 bridge）。**还待用户**：Pad 连上电脑时装新包。
  - 已知边界（技术方案 §9 第 16 条）：有 Tailscale 的 Mac 现在也接受飞连 / 局域网那种较弱的把关，想只开一口在配置里写死 `listen`；换网后第一次连可能多等几秒；手机端「按顺序换」里碰 gRPC 的那一层没有自动化测试（纯逻辑的 `AddressRotation` 有）。
- **remote-link「连接这一层换成几个应用共用的库」已合回 main 并部署（12-25 从分支 `feature/remote-link` 部署；2026-12-27 用户回「没问题了」后随上面的「四件事」一起合回）**：起因是用户 12-25 说「看下其他项目, 都应该使用这个服务, 都应该自动切换连接方式」。监听哪些地址、来源准入、令牌、配对码、挑地址与重连都换成子模块 `remote-link`；手机几个地址错开着一起试，换网自己换地址，令牌不对直说要重新配对。proto、配对码格式、手机上存的配置都没变，不用重新扫码。决定与行为变化在 ADR 0005，口径在技术方案 §5.1 / §7.2 / §8。
  - 验证：Android 全量 617 条 0 失败（截图基线在内）；kit 760 条里只有 `HerdrAppSessionCreatorTests` 两条「挂起」失败，改动前在同一台 Mac 上也失败；iOS `xcodebuild` 通过。变异验证 Android 4 处、kit 4 处、库 7 处全杀。两轴评审一次，查出的都修了，返修后没有再评审。
  - 子模块指针指着 `remote-link` 的 main `67ef65d`，已推送。
  - 部署后对真实 bridge（2026-12-25 14:52 从分支部署，这台 Mac 三种网都在）：`lsof` 见 Tailscale `100.118.234.4`、飞连 `192.168.60.55`、局域网 `172.28.97.122` 三个地址各听 7790；三个地址各带令牌 Watch 拿到快照、错令牌 `UNAUTHENTICATED`，Tailscale 那一口的 whois 在应用里跑通了。拿 Android 的 `GrpcBridgeClient` 在本机连它，前面放两个连不上的地址，0.6–1.1 秒换到能用的那个。
  - 手机真机：12-27 给用户发了两边合起来的包，清单里有「在 Tailscale、飞连、局域网之间切一遍」，用户回「没问题了」，没有逐个网络说，也没抓日志核对。
- **架构债第一批（arch-fix A/B/C/D/K/L/M）已合并 main（2026-12-08，ff 到 `8baa482`；2026-12-17 已随 tailscale-feilian 那次部署上线）**：从「架构现状审查」里先收口了 7 个能独立止血的任务——① 一元查询（翻页/取图/取工具详情）不再按字典顺序取任意设备的投影，改成「当前会话 + 最近打开的流」的确定性规则（`UnaryReadSelection`，Claude 与 omp 都接）；② bridge 停机时放走挂起的审批并关闭已接入的 hook 连接（此前会悬到 24h 超时）；③ `cardFacts`/读 git HEAD 从共享 actor 卸到并发执行器、命令列表的存在性检查不再全量物化 Agent 视图；④ Mods 上报队列加 4096/16MiB 上限、迟到的 `missed` 快照不再回退 `lastSeq`；⑤ Android 切后台关会话流、回前台按原会话重开；⑥ widget 与主客户端共用鉴权头、keepalive、32MiB 上限；⑦ Swift 两侧配对码合并为单一 `HerdrPairing` 定义。两轴评审 Standards/Spec 均 APPROVE（带两点偏差：选流是确定性而非绑定调用方流——wire 无流 id；Android 配对码与三端共享 golden fixture 未收敛）。验证：末次 Swift 全量 675 条，仅 3 条环境性 flake（`HerdrAppSessionCreatorTests` 2、`ServerTransportTests` 1，与本次改动无关）；Android `testDebugUnitTest` 全绿（`spotlessCheck` 基线 3 个历史未格式化文件仍在）。账本 `.orch/arch-fix/`。**未做、留下一批**：E 领域边界、F typed 错误码、G UI 文案回客户端、I 双端归约漂移、N 组合根/进程副作用（其中 H 恢复语义已拍板「统一到连接状态机」但本轮不改，J iOS 按用户决定不碰）。这批改动已于 2026-12-17 随 tailscale-feilian 的部署上线，上线后的行为没有另外核验过。

- **agent-adapters 10「opencode 对号插件」已合并部署（2026-12-08，代码 ff 到 `cbd9088`：`c2cda9f` + `2c9c970` + `7e4eda9` + 评审返修
  `50056ee` + Android 文案 `350444d` + 评审补修 `cbd9088`；
  用户眼验时发现的日志误报 `0f9e8c9`；文档随后提交；bridge 02:06、02:21、11:08 三次从 main 部署（已部署的 = main `0f9e8c9`）；
  插件 0.1.0；APK 02:10 从 main 出，手机 `1bef2518` 10:40 已装、Pad 没连没装；部署租约归 main）**：空闲的 opencode 会话也认得出了。Mac app 启动时装一个很小的 opencode
  界面插件，它报「这个 hc 终端里现在是哪条 opencode 会话」，`OpencodeAdapter` 据此对号。**opencode 会热重载插件**：装上、升级
  之后已开着的 opencode 不用重启，一秒内就报到——真机上两条 12 月初就开着、一直没重启的 opencode，装上时与升级时都在同一秒里对上。
  口径在技术方案 §7.13，实验、评审、真机核验与收尾验证在票面（`.scratch/agent-adapters/issues/10-opencode-binding-plugin.md`）。
  - 验证：Swift 全量 `--no-parallel` 740 条绿（75 + 665，定稿代码 `cbd9088` 上）；Android 只改了一句提示文案（Kotlin 编译过、APK 出了），没跑 Android 全量；评审补修的四条新用例各做了一次
    变异、全部被杀；两轴评审合并前一次，没有 P0 / P1（规范轴 1 条 P2 + 3 条 P3、规格轴 3 条 P3；P2 与一条 P3 在合并前修，其余在
    部署后修）。
  - **部署后核验**（02:06–02:25）：装上、升级各一次，都是同一秒里两条重新对上（bridge 日志「opencode: 终端 t1sy / t1rm 对上了
    会话 …」）；以手机的身份经临时 gRPC 探针打开两条都是「正常」、流开 40 秒跨过心跳不结束；opencode 的后台服务加载插件里的服务端
    空壳累计 9 次 0 失败。探针已删。
  - **待用户**：① Pad 连上后装 main 出的 APK（`android/app/build/outputs/apk/debug/app-debug.apk`，12-08 02:10 出）；手机
    `1bef2518` 已于 12-08 10:40 装上（装时应用不在前台、没有抢前台、应用数据保留），不装也能用——Android 没有功能改动，只是
    opencode「没接上」那句提示改了；② 真机眼验：手机上打开你那两条 opencode
    （`t1rm`、`t1sy`）——之前是「还没接上」的提示，现在应能打开、是一条空会话（历史在票 11 才有）；在其中一条里 `/new` 或发一句，
    看手机上跟着换；③ 看一眼 opencode 界面上有没有因这个插件弹提示（屏幕我看不到）；④ 顺带看到的、与 bridge 无关：你自己的插件
    `~/.config/opencode/plugin/nemonotch-notify.ts` 从 11-04 起每次加载都失败（没有导出 opencode 要的默认定义）；⑤ 眼验完
    `zsh mac/build.sh --release`。
  - **用户上午在手机上试的（10:49）**：在 Herdr 里新开一条 opencode（`t1yg`，2.4.5），从手机发第一句——到了（插件报「会话从
    没有编号换成了 `ses_dac7…`」、那一轮跑完），手机端日志无报错。发的话走与 Claude 相同的键入路径，10 之前发不了只是因为提示页
    没有输入框。同时暴露一个日志误报（opencode 的界面共用后台服务，别的终端的会话在忙时本终端的 hc 记录里也列它，被记成
    「对不上」）→ `0f9e8c9` 修掉（先写会红的回环用例）、11:08 部署。还看到：bridge 重启后这次重新对上用了 5–8 秒（前两次同一秒），
    慢在报到不在重载（opencode 日志里界面 16.4–16.8 秒就重载完了）——刚起来那一两秒插件第一声超时后重试，没深究，心跳兜底。
  - 已知边界（技术方案 §9 第 15 条）：对上号之后手机上是空会话（11 之前）；**手机上发的句子不显示在会话里、像没发过（其实到了）**；
    落点不看 `XDG_CONFIG_HOME` / `OPENCODE_CONFIG_DIR`；不在 hc 终端里开的 opencode 不报到；换会话后至多 300 毫秒报到；
    bridge 重启后 1–8 秒重新对上。
  - **票 11（opencode 历史）2026-12-08 在做**：代码在分支 `feature/agent-adapters`（worktree `herdr-agent-adapters`，已快进到 main）——
    词典历史侧、服务客户端、适配器的历史（含「不可用」与心跳时恢复、撤销点）都已提交，用例在分支上是绿的；长会话用例与 Android 的
    「不可用」提示改完了但还没编译（当时机器 CPU 紧张）。还欠：编译运行那两处、全量、评审、合并部署、真机核验。**别的会话别重复开工**；
    要接着做先读票面的「进度」（`.scratch/agent-adapters/issues/11-opencode-history.md`）。
- **agent-adapters 09「omp 提问」已合并部署（2026-12-07，ff 到 `af7c240`：代码 `e51ac65` + `2c378b7` + `e955954` + `2a25446` + 文档 `b90c674` +
  评审返修 `af7c240`；bridge 19:05 从 main 部署、APK 19:03 从 main 出；探头 0.3.1 → 0.4.0；部署租约归 main。部署后的收尾——票面、这一条、
  定稿代码上的全量与变异——是 2026-12-08 凌晨补的）**：omp 问你一道题（`ask` 工具）时手机上出提问卡，你选了什么 omp 就收到什么。
  **提问没有扩展代答的口子（与 08 的审批不同），这一路走按键**：bridge 经 `hc keys` 一步一步发进 omp 的原生框，每一步之前核对
  omp 开着的正是这道题（hc 报的问题文字与 bridge 自己算的一字不差才发），发完拿 omp 收到的答案与手机上选的比对。恰好一道题的
  单选 / 多选 / 下拉 / 填空答得了；其余（多道题、卡片、带控件的表格……）手机上只读显示原文、提示去 Mac。坐在 Mac 前照常在原生框里答，
  谁先答谁算。口径在技术方案 §7.12，评审、真机核验与收尾验证的完整记录在票面（`.scratch/agent-adapters/issues/09-omp-questions.md`）。
  - 验证：Swift 全量 `--no-parallel` 701 条绿（75 + 626；12-08 凌晨在定稿代码上补跑的）、Android 全量 12-07 16:22 通过
    （`BUILD SUCCESSFUL`，此后 Android 没再改过）、变异 31 个全杀（两条照返修后的代码重写过）；两轴评审合并前一次，都没有 P0 / P1
    （规范轴 1 条 P2 + 若干 P3、规格轴 1 条 P2 + 1 条 P3，全部返修；没有 P0 / P1，按规矩没另开复审）。**评审之后对着代码复盘「连着两个提问」又抓到一个**：
    第二道题在手机上答不了（等 hc 稳从早的那次变化起算，真机上等于不等；挂成「去 Mac」之后 hc 报对了也不换回），先写会红的用例再修。
  - **部署后对真实 bridge 核验**（2026-12-07 19:18–19:27；交互模式的真 omp 19.4.7 + 假模型，临时 gRPC 探针走手机的路子）
    六个场景全部成立：单选、多选、填空、同一批连着两个提问（第二张卡直接是能答的）、多选带预选只填 Other（预选的被取消）、
    Mac 上先答（卡撤、日志「没经手机就答了」）；bridge 日志里五条作答都是「手机的作答对上了」，没有「对不上」。临时空间已关、探针已删。
  - **待用户**：① Pad 连上后装 main 出的 APK（手机 `1bef2518` 已于 12-08 10:40 装上 main 最新的包，含 09 的 Android 改动）；
    ② **你自己那条 omp 会话 `t1rk` 是 12-03 起的，从没加载过探头**（部署后的日志里只有核验用的临时终端报过到）——它在手机上还是
    「还没接上」的提示，历史、实时内容、提问卡都要**重启那条 omp 或新开一条 omp 会话**才有；③ 真机眼验：手机上打开一条报过到的 omp 会话 →
    让它问你一道单选题（例：「用 ask 工具问我一个三选一的问题」）→ 手机上选 → omp 按你选的继续；多选、填空各来一次；再试一次
    Mac 上先答、看手机上的卡撤掉；④ 眼验完 `zsh mac/build.sh --release`。
  - 已知边界（都在技术方案 §9 第 14 条）：只答恰好一道题的单选 / 多选 / 下拉 / 填空；填空只能打英文、数字、空格与少量符号；hc 不报
    `kind` 时不出提问卡；发键前一刻在 Mac 上答了，已经排进 hc 的那一步收不回来（回车落进 omp 的输入框，有草稿就把草稿发出去）；
    用户改过 omp 的键位时按默认键位发、会发错；连着两个提问时第二张卡可能先以「去 Mac」出现、hc 报对后换回；子代理会话里的提问不出卡；
    Esc 取消与发键出岔子这几条只有回环用例、没在真 omp 上走过。
  - （下一步原为票 10，已于 2026-12-08 收官，见上。）
- **agent-adapters 08「omp 审批」已合并部署（2026-12-07，ff 到 `699111b`：代码 `a9c9e4f` + 文档 `beefcca` + 评审返修 `7dd0520` +
  真机核验后的修复 `699111b`；10:27 与 10:52 两次从 main 部署；纯 bridge + 探头，手机不用换 APK；部署租约归 main）**：
  omp 要审批工具调用时手机上出确认卡，批准 / 拒绝由探头替你告诉 omp（omp 19.4.4 起的代答接口），Mac 上照常在原生框里答、谁先答谁算。
  **做法与票面原先写的不同**：票面写的是「bridge 往 omp 的原生框里发按键」，动手前在 omp 源码与真 omp 上核实后发现扩展能直接代答，
  比发键稳，于是改了；偏离逐条记在票面「有意的决定」。探头 0.2.1 → 0.3.1。口径在技术方案 §7.11，评审与真机核验的完整记录在票面
  （`.scratch/agent-adapters/issues/08-omp-approvals.md`）。
  - 验证：Swift 全量 `--no-parallel` 657 条绿（75 + 582）；回环缝 16 条 + 脚本缝新增 12 条；变异验证探头 14 个、bridge 15 个全被杀
    （抓到一条没绷紧的用例：把「没生效不记日志」反过来它不红，断言补实后被杀）；两轴评审合并前一次，各 APPROVE-WITH-NITS、没有
    P0 / P1（规范轴 1 条 P2 + 3 条 P3、规格轴 1 条 P2 + 2 条 P3，全部返修，没另开复审）。
  - **部署后对真实 bridge 核验**（交互模式的真 omp，`--approval-mode always-ask` + 假模型；临时 gRPC 探针走手机的路子）六个场景
    全部成立：手机批准（omp 真跑了那条命令）、手机拒绝（omp 记「Tool call denied by extension」、这一轮接着走）、Mac 上先批准
    （卡约 85 毫秒后「在别处答了」撤、迟到的手机作答得到 `prompt_resolved`）、Mac 上打断（= Esc = 拒绝这一次）、审批挂着时终端没了
    （「被打断」撤）、omp 在审批挂着时退出（卡留着、作答得到 `answer_undelivered`）。**omp 已自动升到 19.4.7**，对着源码核过审批
    接口没变，核验都是在它上面做的。
    **抓到并修掉一个**：Mac 上先答时 bridge 误记一笔「探头的请求走了，手机的作答交不回去」（探头原先一发现审批结束就自己收走
    挂着的请求；连接断开比报备先被 bridge 看到）。改成报备之后由 bridge 放走那条请求、bridge 一直不放才 2 秒后兜底收走（0.3.1）。
    评审建议的「先报后收」第一版照做了，真机日志证明没用——**评审员的修法也要在真机上验，不能看逻辑通顺就算修好**。
    临时空间已关、探针已删。
  - **待用户**：① **已开着的 omp 会话要重启才加载 0.3.1 的探头**（bridge 日志报到行里 `@0.3.1` 才是新的；`@0.2.x` = 那条会话没有
    审批卡）；② 你的 omp 现在是 yolo（不问审批），所以**平时看不到审批卡**——哪天把 omp 调成会问的模式，手机上自动就有；想在
    手机上眼验：起一条会问的 omp 会话（`omp --approval-mode always-ask`），让它跑一条命令，手机上出卡 → 点批准 / 拒绝；③ 眼验完
    `zsh mac/build.sh --release`。
  - 已知边界（都在票面与技术方案 §9 第 12 条）：卡最多比 omp 的原生框晚 250 毫秒；等审批期间手机上没有工具卡与角标（工具调用要
    批准后才开始跑）；手机与 Mac 几乎同时答时 omp 认先到的、手机后到一步时卡片照常消失不另提示；这一轮正在被打断时给出的作答
    omp 丢弃了也回「收下了」；「本次会话都批准」「总是允许」手机上不做；只有宿主能答的审批（子代理里的、带安全检查的、受限目录
    触发的）手机上不出卡；装着 19.4.3 及更早的 omp 没有代答接口、不出卡。
  - 教训：① 这一组「脚本缝」用例（每条起一个 bun 夹具）在机器高负载下并发跑会超时（load 23 时十几条报「夹具没起来」）——串行
    （`--no-parallel`，全量本来就是串行的）或负载下来就对，不是回归，别去追。② 给临时探针写断言前先看一眼事件实际长什么样
    （outcome 打印成 `answered` 不是枚举全名），并且让它在失败时也打印事件流——这次两样都多花了一轮。③ 在标签页的 shell 里起 omp
    比「omp 直接当终端程序」更接近真实用法（omp 退了终端还在）；`hc send <终端> '<命令>'` 就能做到。
  - （下一步原为票 09，已于 2026-12-07 收官，见本节开头。）
- **手机上新建空间和会话（new-space-and-session，2026-12-06 三票收官：快进合并 main `c9ec23f`，12:03 从 main 部署，APK 12:04
  从 main 出、设备没连没装；部署租约归 main）**：列表页右下角多一个浮动「+」（手机 Inbox / Spaces、Pad 左栏、单栏的空间内页；
  搜索页与手机设置页没有），点开是底部弹出的新建会话面板——先选「放进哪」（现有空间之一，或「新空间…」给目录与可选的名字），
  可以顺手写第一句；建完直接进这条会话（Pad 开在右栏）。新建经 Mac 上的 Herdr 窗口程序（bridge 起一次性子进程
  `herdr-app do tab.new|space.new '<一个 JSON 对象>'`，技术方案 §2.7、ADR 0002），Herdr.app 没开时手机报「没能新建」和原因，
  不拉起、不换起法。空间从此有身份（协议 `Space.id` / `folder`，按终端的 `herdr.space` 标签聚合，重名的空间分得开；Android 按
  id 寻址，旧 bridge 退回按名字）。记录在 `.scratch/new-space-and-session/`。
  - 验证：Swift 全量 `--no-parallel` 518 绿、Android 全量 597 绿；对本机真 Herdr 走了两遍（真实实现直连、对已部署 bridge 走
    网络入口）——建空间 → 加标签页 → 认不存在的空间拿到 Herdr 自己的报错 → 关空间清理干净，快照里空间都带 id 与目录；
    两轴评审合并前一次（规范轴 COMMENT；规格轴一条 P1 = Pad 左栏开着搜索时「+」盖在搜索结果上，已返修并复审通过）。
  - **待用户**：① Pad 连上后装 main 出的 APK（`android/app/build/outputs/apk/debug/app-debug.apk`；手机 `1bef2518` 已于 12-08 10:40
    装上 main 最新的包、带「+」；旧包配新 bridge 能用，只是没有「+」）；② 真机眼验清单在票 03「待用户」；③ 端到端（第一句随启动发出、回复逐段出现）要 Claude 还在登录态——
    12-05 晚这台 Mac 上登录已到期（`/login`）；④ 眼验完 `zsh mac/build.sh --release`。
  - 已知边界（都记在票面）：旧 APK 配新 bridge 时出现同名空间，旧包的 Spaces 页会因 key 重复崩（现有空间无重名，装新包即了）；
    app 被系统恢复时带回旧的钻入状态，那一页点返回再进即可；建完立刻打开可能先看到失败态，点重试。
- **agent-adapters 07「omp 实时内容」已合并部署（2026-12-06，ff 到 `d538488` + 文档：`ed15c52` + `b1a3f5c` + `1246699` + 评审返修 `6739b95`
  + `d18a9b7` + 部署后核验的修复 `d538488`；17:26 与 18:03 两次从 main 部署；纯 bridge + 探头，手机不用换 APK；部署租约归 main）**：
  点开报过到的 omp 会话，新回复逐段出现（正文与思考），工具调用一开始跑就出卡、结果落盘后回填，一轮结束光标灭；手机发的那句先出
  「发送中」占位、omp 记进会话后落到原位；`/clear` 与在会话树里换节点同样以 `session_switched` 结束流；角标数 bash 与 task。
  探头 0.1.0 → 0.2.1（报到之外多报一种 `live` 上报）。bridge 侧没有任何定时器。口径在技术方案 §7.10，有意的差别与评审记录在票面
  （`.scratch/agent-adapters/issues/07-omp-live.md`）。
  - 验证：Swift 全量 `--no-parallel` 629 条绿（75 + 554）；录制回放（仓里这份探头在无头的真 omp + 假模型上录的 32 行会话文件 +
    87 行上报：实时接出来的整串与重开后从文件算出的逐条相同，会话一启动就打开 / 录到一半打开各验一遍）；变异 26 个杀 25；
    两轴评审合并前一次，各一条 P1 已返修（发完一批按身份从队列摘、`branch` 的报到结束流）并复审通过，复看的两条 P2（`/tree` 没订、
    文档五处把 `/rewind` 写成会话号不变）已修。
  - **部署后对真实 bridge 核验**：在 Herdr 里不抢画面地开临时空间（`herdr-app do space.new … --focus false`，核完关掉），起交互模式
    的真 omp 19.4.5（装的是 bridge 装好的探头文件、接本地假模型），临时 gRPC 探针走手机的路子——发话 → 占位 → 自己的气泡 →
    思考与正文逐段出现 → AI 记录落盘取代；工具卡出卡与回填；打断（正文留着 + `interrupted`）；`/clear` 后流以 `session_switched`
    结束、重开为空。日志「终端 t1tt 对上了会话 …，探头 herdr-chat-bridge@0.2.1，omp 19.4.5」。
    **抓到并修掉一个真 bug**：占位要等这一轮说完才撤（7 秒）——omp 把一条消息记进会话管理器比它自己的 `message_end` 晚一步，
    探头要到下一个订着的事件才对得出来，而原先没订「消息开始」（你那句话后面紧跟的只有它）；修后占位在发送后约 0.3 秒撤、早于
    第一段片段。临时空间已关、探针已删。
  - **待用户**：① **已开着的 omp 会话要重启才加载 0.2.1 的探头**（bridge 日志的报到行里 `@0.2.0` = 那条会话里还是旧的，毛病是
    占位撤得晚；`@0.1.0` 或没有报到行 = 没有实时内容）；② 真机：手机 / Pad 上打开一条 omp 会话发一句话，看占位 → 自己的气泡 →
    回复逐段出现，再看工具卡回填、打断、角标；③ 眼验完 `zsh mac/build.sh --release`。
  - 已知边界（都在技术方案 §9 第 12 条）：占位到回复的第一段到来才撤（回复开头慢会多挂一会儿）；以 `/` 开头的发送不出占位；
    等审批期间工具卡与角标还不出现（08 核过：工具调用要批准后才开始跑，这是 omp 的次序）；bridge 重启后正在说的那一段要等这一轮落盘才补齐全文；`/tree`、fork、暂停后续跑
    只有回环 / 脚本用例，没在真 omp 上走过。
  - **两处失误（当天已告知用户）**：① 第一轮核验起 omp 时没传 `--model`，它用了用户的缺省模型、发了 4 句话（约十来次小请求），
    **花了用户的额度**——以后给 omp 做任何验证一律显式 `--model fake/bench`；② 全新的 omp 配置目录要先设 `OMP_SKIP_SETUP=1`，
    否则它先进首次设置向导、吞掉发进去的话。
  - 教训：① 「事件到了就对一遍会话管理器」这种取法，光在无头实验台上验不够——要对**交互模式**的真 agent 走一遍：那里 AI 的记录
    紧跟着别的事件、顺带把你那句话报了上来，交互模式里就慢了整整一轮；② 我以为是「交互模式特有的差别」并照这个写了注释，查
    源码是所有模式一样——解释不了的现象先读源码再落注释；③ 对已部署的 bridge 做核验，临时空间 `--focus false` 开、`space.close`
    关、假模型接上，整套不抢用户画面、不花额度（照 `$TMPDIR` 里那个一次性驱动的做法，已删）。
  - （下一步原为票 08，已于 2026-12-07 收官，见本节开头。）
- **候补（2026-12-06 发现，未立票）：测试缝往 `$TMPDIR` 漏临时文件**——全仓累计一万五千多个（`mods-installer` 3321、`claude-hook` 2429、
  `hc-client` 2160、`frame-gate` 1247…），每跑一遍全量多几十个；系统会定期清，不致命，但该治。omp 这条票线的两处已修（`ab30ed3`）：
  `OmpHistoryLoopbackTests`（套件改成 class，写出来的文件记一笔、`deinit` 删）与 `OmpProbeLoopbackTests.withWorld`（临时目录与闸门文件
  `defer` 删）；别的缝要治照这两个做。
- **agent-adapters 06「omp 历史」已合并部署（2026-12-05，ff 到 `c0c7a04`：`8093a9a` + `a6dcc00` + 文档 `8fd2e55` + 评审返修 `c0c7a04`；18:04 从 main 部署；
  纯 bridge，不用换 APK；部署租约归 main）**：点开报过到的 omp 会话，bridge 整读一次它的会话文件、经 omp 词典（`OmpRowDictionary`）翻成中立行，
  当前分支照 omp 自己的读法（`OmpSessionTree`：末条记录带的叶子 → 顺 `parentId` 往上 → `/clear` 边界之后），整份投影跟着 OpenProjected 流留在内存、
  翻页与加载更早从内存取；没落盘 = 空会话、读不了 = `read_transcript_failed`、读到一半换会话照样 `session_switched`；对上号后卡片报「有可打开的
  会话记录」。口径在技术方案 §7.9，没做的与有意差别在票面。验证：Swift 全量 `--no-parallel` 563 绿（75 + 488），变异 14 个全杀，独立 Python 对照
  （最大的真实 omp 会话 10.6MB → 216 条）；两轴评审合并前一次：规范 APPROVE-WITH-NITS（五条 P3 已修）、规格 APPROVE-WITH-NITS（「照 omp 自己的
  读法」被评审员用 bun 直跑 omp 源码独立核实；P2 = 夹具里没有文件改动 → 补录 `file-changes` 夹具与用例，补用例时又抓到并修掉第二个真 bug：
  叶子被显式清空时整份照收）。记录在 `.scratch/agent-adapters/issues/06-omp-history.md`。
  **部署后对真实 bridge 核验**：探针打开 `t1rk` → `ok`、首条 50 条 `more=true`、翻两页到头共 216 条（6 句用户输入、1 行压缩提示、编号不重复），
  与 Python 对照相同（探针已删）。
  - **核验时手工替 `t1rk` 报了一次到**：那条 omp 会话是 12-03 21:34 起的，早于探头安装（12-04 22:08），里面没加载探头、从未报到——打开是「没报到」
    （05 的已知行为，不是 06 的回归）。我没重启那条跑了两天多的会话，改按探头的线上格式 POST 了一声 hello（内容全是真的：会话号 / 进程号 /
    会话文件路径），bridge 只读这个文件。**这次手工报到在 bridge 重启前一直有效**：重启后 `t1rk` 回到「没报到」，直到那条 omp 会话重启
    （或新开一条 omp 会话）才真正接入。
  - **待用户**：① 真机：手机 / Pad 上点开 omp 会话看历史（用户气泡、工具卡、压缩提示、加载更早）——`t1rk` 现在就能看（见上），别的 omp 会话
    要重启过 omp 才有；② 要不要做 omp 的工具卡详情（现在点开是「拿不到这次调用的详情 · 点按重试」，做法在票面「留给后面的话」）；
    ③ 眼验完 `zsh mac/build.sh --release`。
  - （下一步原为票 07，已于 2026-12-06 收官，见本节开头。）
  - 教训：① 对真实终端核验前先看那条会话是不是在探头安装之后起的（`ps -o lstart= -p <pid>`），否则探针只能验到「没报到」；
    ② 临时 gRPC 探针要翻页，OpenProjected 流得一直开着（挂在后台 Task 里排空；流一关翻页就是 `cursor_expired`）；带口令的一元调用写
    `chat.xxx(request: ClientRequest(message:metadata:), options:)`；在 `withGRPCClient` 的闭包里直接起 `Task` 捕获 `chat` 会报 sending 冲突，
    把起 Task 的那段放进一个以 `chat` 为参数的方法里。
- **旧版 Mods 的会话不再无声丢实时（mods-outdated，2026-12-05，ff 到 `47e853e`：`7d334be` + 评审返修 `4e47703` + 复审 nit；15:01 从 main 部署；
  APK 15:03 从 main 出，设备没连、没装；部署租约仍归 main）**：用户报「手机上发送的消息必须退出再进入才能看到」。根因 = 那条会话
  （octok-client，终端 `t1r4`）是 12-03 上午起的，里面加载的 Mods 还是 0.6.0；旧版报落盘行用 `append`，新 bridge 不认（422，两天 691 条）
  ——回复照常冒字（`delta` 新旧格式一样），落盘的行却到不了手机，「发送中」占位在下一轮开始时按兜底规则被清掉 → 那句话消失；
  手机上没有任何提示（Claude 的适配器状态恒报正常）。修：bridge 记住每条会话报到时的 Mods 版本，与打进 app 的配套版本不符 →
  首条整串报 `ADAPTER_STATE_OUTDATED`（版本旧）；版本是在流开着时才记下的（bridge 刚重启、手机先开流、心跳后到）→ 开着的流以
  `session_switched` 结束、Android 自动重开一次；Android 进入这类会话 Toast 一次「这条会话里的 Mods 是旧版，实时内容不完整：在它的终端里敲
  /reload-plugins，敲完自动恢复」（`outdatedModsNotice`）；422 日志按「会话 + ev」限速并带会话号，版本不符每个「会话 + 终端」记一行。
  不做（用户此前拍板）：自动敲 `/reload-plugins`、旧版 `append` 的兼容解析。
  - 验证：Swift 相关 57 条、Android 17 条 + spotlessCheck（**两边都没跑全量**）；两轴评审各一轮（规格 APPROVE；规范 APPROVE-WITH-NITS，
    回落取错会话 + 术语违规已返修），评审后新增的「结束流重开」经规范轴复审（无循环、不丢退订、Android 不撞 5 次闸），变异 1 个被杀。
    **部署后对真实 bridge 核验**：日志出现「会话 06f4d5c0… 在终端 t1r4 上的 Mods 是 0.6.0，不是本 bridge 配套的 0.11.0」；探针打开
    `t1r4` → `outdated`、`t1t3` → `ok`（探针已删）。
  - **待用户**：① `t1r4` 那条会话仍是 0.6.0——在它的终端里敲一次 `/reload-plugins` 即恢复（已核实有效：12-04 另一条老会话敲完后
    72 分钟 0 条拒收）；② 连上设备后装 `android/app/build/outputs/apk/debug/app-debug.apk`，进一条 Mods 旧版的会话应弹 Toast；
    ③ 眼验完 `zsh mac/build.sh --release`。
  - 已知边界：iOS 不认 `session_switched` 自动重开（与 `/clear` 同病，iOS 不跟）；Mods 从没报到的会话仍无提示；Toast 只在进入
    （或状态翻成版本旧）时弹一次，不常驻。
- **agent-adapters 05「omp 探头：装与报到」已合并部署（2026-12-04 晚，ff 到 `5393553`：`b551fbf` + `324f27b` + `d42ad7a` + 评审返修
  `df886ad` + `5393553`；22:08 从 main 部署，探头已装进 `~/.omp/agent/extensions/herdr-chat-bridge/` 并核验（文件逐字节相同、空闲 CPU 0）；
  APK 22:09 从 main 出在 `android/app/build/outputs/apk/debug/app-debug.apk`，**Pad 没连、没装**；部署租约仍归 main）**：
  Mac app 启动时自动把 omp 探头装进 omp 的扩展发现目录（`ProbeInstaller`，菜单能卸载、卸载过不再自动装）；探头报到「终端号 + 会话身份」
  带心跳（`ProbeHello`，上报入口按信封里的 `agent` 分流）；`OmpAdapter` 对号、没报到的终端手机上提示重启 omp、一报到流以 `session_switched`
  结束。顺带补上 Android 侧「会话换了自动重开」（gRPC 迁移后两端客户端都没做，见「坑」）。验证：Swift 全量 531 绿、Android 全量单测 566 绿、
  真 omp 19.4.3 加载实测四次启动每声都到。两轴评审各一轮 + 窄范围复审各一次都过。记录在 `.scratch/agent-adapters/issues/05-omp-probe-install.md`。
  - （下一步原为票 06，已于 2026-12-05 收官，见本节开头。）
  - 待用户：① 把上面那个 APK 装到 Pad / 手机（不装的话手机不会自动重开，提示停在原地）；② 真机：手机上打开一条 omp 会话应看到
    「还没接上」提示，在它的终端里重启 omp 后提示消失（重启后有历史，06 已上线）；③ 眼验完 `zsh mac/build.sh --release`。
  - 教训：评审员提的「按代码读手机不是自动重开」要顺着数据看到最终显示的那一步再下结论——实际情况比它描述的更糟（不报错也不重开）。
- **agent-adapters 04「中立行·实时侧」已合并部署（2026-12-04 晚，ff 到 `7f2fb39`：`3dcddf4` + 评审返修；20:15 从 main 部署；纯 bridge 重构，
  手机 / Pad 不用换 APK、画面应与以前完全一样；部署租约仍归 main）**：Claude 词典加实时侧（`ClaudeRowDictionary.events(from:)`：Mods 的一份上报 →
  中立事件 `NeutralEvent`，至多一条）；投影的实时路径 / 进行中区域 / 落盘取代 / 光标只认中立事件（`ProjectedInput` 已删）；实时会话台每份状态上
  一本词典，转交与留存的全是中立事件；Mods 的上报格式只到得了 `ModsReport.swift`（解析）、`LiveSessions`（ingest / 暂存 / 调词典）与词典。
  验证：全量 `--no-parallel` 506 绿；实时探针（一段录制的 Mods 上报 → 两条流上全部事件的 SHA）改动前后逐字节相同（29 + 7 个事件）。
  两轴评审各 COMMENT、无 P0；披露的有意差别（一处断言随类型变、排队状态从每条流改成每份会话状态、实时会话台直接持有 Claude 词典）
  评审员逐条判可接受。记录在 `.scratch/agent-adapters/issues/04-neutral-rows-live.md`。
  - （下一步原为票 05，已于同晚收官，见上。）
  - 教训：① `reviewer` 类型的子代理这次派出去两个实例都没有读文件 / 跑命令的工具（只有 Skill），只能回「无法验证」——
    派评审先用小任务探一下工具面，不行就用 general-purpose（给足只读约束）；② 对照探针第一次就抓到两处真差异
    （一份上报拆成两个事件 → 流上多一次中间态的进行中重设；手机发 `/clear` 出占位），实时路径的重构没有它过不了。
- **agent-adapters 03「中立行·历史侧」已合并部署（2026-12-04，ff 到 `9123691`：`136eb52` + 评审返修；19:13 从 main 部署；纯 bridge 重构，
  手机 / Pad 不用换 APK、画面应与以前完全一样；部署租约仍归 main）**：投影只吃中立行（`NeutralRow` 四类 + 词典接口 `RowDictionary`）；
  Claude 词典 `ClaudeRowDictionary` 的历史侧管行分类 / 工具摘要 / 任务变更 / 图片引用 / 当前分支（`ProjectedBranch` 是它的会话树），
  投影只留画法规矩（成组 / 去重 / 回填 / 提示行）；实时路径暂借 Claude 词典（04 换）。验证：全量 `--no-parallel` 498 绿；
  逐字节对照 10 个夹具 + 7 份真实会话快照（含 218.5MB）在 debug / release 下全同；release 读 218.5MB 4.61 → 4.68 s。
  两轴评审：规范 APPROVE（P2 已返修）、规格一条 P1（技术方案未更新）已随收官文档提交。记录在 `.scratch/agent-adapters/issues/03-neutral-rows-history.md`。
  - （下一步原为票 04，已于同晚收官，见上。）
  - 教训：验收清单里的「文档更新」别留到合并后——评审按清单逐条判，晚写就是一条 P1。
- **agent-adapters 02「手机认得出 agent」已合并 main（2026-12-04，`88bd186` + 评审返修 `0f0b8a3`；APK 18:07 已装 Pad；真机眼验清单在票面 Comments）**：
  会话卡 / 搜索行的头像右下角叠 agent 小角标（Claude Code 星芒 / opencode 方框 / omp π，新标准件 `AgentBadge` + 三个 token）；副标题第一项 agent 名；
  确认卡 / 提问卡标题按 agent 名；会话页「没接上 / 不可用」提示行（`chat/AdapterNotice.kt`，取代 `UnadaptedAgent`），三种提示与「空会话」占位都是 secondary。
  全量 563 条（4 条截图比对红已处理）；两轴评审各一轮，各一条 P1 已返修。演示模式没做，用 private 预览顶上（**非 private 的 `@Preview` 会被 Roborazzi
  自动收成截图用例 = 变相加样式测试**）。待用户 = 按票面清单在 Pad 上看一遍。（下一步原为票 03，已于同日收官，见上。）04 起按链顺序。
- **真机反馈修复：没接入的 agent 不再说「空会话」（2026-12-04，ff 到 `32fb057`，APK 16:37 已装 Pad；占位的真机画面留用户点开看）**：用户在 Pad 上
  打开一条正在干活的 opencode 会话，正文写着「空会话 · 从手机发第一句」、输入栏却是「已工作 2m03s」——bridge 对没有适配器的 agent 发空整串
  （适配器状态缺省），而 Android 的空态占位一律说成空会话。修：映射层取首条整串的 `adapter_state` → `ChatStore` / `Snapshot.adapterState`，
  `unadaptedAgent(app, adapterState)`；会话页在「缺省 + 不是 Claude Code」且列表为空时写「opencode 还没接入：手机上看不到这条会话的内容」。
  协议注释同步（缺省 ≠ 不提示；生成码只动注释）。用户直报小修复：没派评审；当时加的 7 条测试按用户规定（不加样式 / 文案类测试）已删，只留实现。
  opencode / omp 的内容本身在票 10–12 / 05–07，接上后这句占位自然消失。票 02 的范围按此改过（「缺省」不再是「不显示」）。
- **agent-adapters 01「bridge 适配器骨架」已合并部署（2026-12-04，ff 到 `07a6694`，14:51 从 main 部署；手机 / Pad 上的画面留用户看，部署租约归 main）**：
  「每种 agent 一个适配器」的骨架立起来了——`AgentAdapter` 协议 + `AdapterRegistry`（按 hc `status.app` 选）+ `Unadapted`；Claude 的会话内容逻辑原样搬进
  `ClaudeAdapter`，`HcChatSource` / `HcAgentSource` 只查终端表、按种类分派。协议只加不改：`ProjectedList.adapter_state`（缺省 / 正常 / 没报到 / 不可用），
  Claude 恒报正常。非 Claude 的会话：角标为 0（opencode 等回答不再挂「1」）、计时取 hc 的 `status_ms`。记录在 `.scratch/agent-adapters/issues/01-adapter-skeleton.md`。
  - 票面没写、实现时发现并修掉的：bridge 终端表里的 `status_ms` 是陈旧的（hc 只在快照里给、`status` 事件不带）→ `TerminalTable.applyEvent(_:now:)`
    在状态词换了时按事件到达时刻补记，否则没有适配器的 agent 的计时会锚在 bridge 起来那一刻。
  - 验证：回环 `AdapterDispatchLoopbackTests` 8 条 + `TerminalTableTests` 3 条；Swift 全量 `--no-parallel` 486 条绿（既有断言未改）、变异 16 个全杀；
    两轴评审各一轮 APPROVE-WITH-NITS（nit 已在 `53b18f9` 返修）。对已部署的 bridge 做了部署前后的指纹对照：Claude 两条会话的整串逐字节相同、
    卡片 / 翻页 / 会话信息 / 工具详情全同；omp / opencode 的 `state_since` 等于 hc 的 `status_ms`。
  - **没做 / 没验**：xcodebuild 没跑（用户 12-02 的要求；票面「iOS 编译通过」记为待办——纯追加字段、`ios/` 无改动，下次开 Xcode 顺手编一次）；
    换词补记没在真事件上观察到（那两条会话部署后没换过状态）。
  - **待用户**：手机 / Pad 上看 opencode 会话等回答时不再挂「1」、omp / opencode 卡片的计时在走、Claude 和以前一样（不用换 APK）。看完
    `zsh mac/build.sh --release` 释放部署租约。
  - worktree `herdr-agent-adapters`（分支 `feature/agent-adapters`，与 main 同点）**留给整条票线，别删**。（下一步原为票 03，已于同日收官，见上。）
  - 留给后面票的两句：① 「没报到 / 不可用时整串为空」靠适配器自觉，05 / 10 接真适配器时收口；② `AgentAdapter.open` 回 nil 只有 `Unadapted` 用，
    登记了的适配器交不出内容也要回带自己状态的空整串。
- **工具调用详情 `tool-detail` 已合并（2026-12-03，合并回 main，worktree 已删）**：用户 12-02 报「工具卡只有截断一行、点不开」。
  现在点任何一张**已落盘**的工具行，整屏打开这次调用的详情：它干了什么（命令 / 文件 / 参数）与结果（输出 / 错误输出 / 改动 / 文件内容 / 结果 / 失败原因），
  改动逐行 +/- 着色，长文分块懒加载、每段超 6 万字留头尾，顶栏一键复制整份；拿不到时「点按重试」。行内 210dp 预览展开与 `md-tool-detail-max` 删除；
  长按行复制不变；进行中的卡点不开。
  - 做法（照 08 图片）：整串不变，点开时手机拿调用号调新的一元请求 `ToolDetailProjected`；bridge 从这条流打开时读的会话文件里取行
    （`ProjectedFileSource`：08 的按引用取图推广成「按引用取行」，图片与详情共用），`ProjectedToolDetail` 按工具形状拼分段（纯函数）。
    Code Mode 下成功结果的 `content` 为空、真结果在行顶层 `toolUseResult`——详情就是从这里来的。
  - 协议只加不改（`ProjectedToolDetailRequest` / `Reply` / `Section` + 段种类枚举）；iOS 编译通过、界面不跟。规格与实施记录在 `.scratch/tool-detail/`。
  - 验证：Swift 主缝 `ProjectedToolDetailTests` 14 条 + 夹具 `session-tools`，全量 75 + 388；Android 558 全绿 + spotlessCheck（并入 main 之后 555，差的是小部件线的测试数）；
    两轴评审 Standards 首轮不通过（2 个 P2：加载态没用 `LoadingState`、总规矩 5 没补）/ Spec 2 个 P3 → 返修后复审通过。截图基线新增 4 张（600 / 840）、`ToolLogPreview` 重录。
  - 部署：`zsh mac/build.sh` 已从 main 部署（合并点 `9d92a79`）；部署租约已于 12-04 真机走查后释放。对已部署 bridge 核验过 `ToolDetailProjected`
    （真实会话 `t1qz` 的 Bash 卡 → 命令 + 输出两段；探针用完已删）。APK（main 23:31 出包）已装 Pad `0782B800499C3540`；手机没连，要装从 main 出的 APK。
  - 顺带修掉（2026-12-04）：05 票（swift-grpc-bridge）的三个验收测试 `BridgeConfigTests` / `LiveAppTests` / `ServerTransportTests` 11-23 写完一直没 `git add`，
    其中 `ServerTransportTests` 还在用 09 删掉的旧协议（`ChatService.open` / `ChatSnapshot`）→ main 的工作树里 `swift test` 一直编不过；已迁到 `openProjected` 并入库（`02fb237`），
    10 条通过 + `APP_LIVE=1 LiveAppTests` 2/2，main 的工作树里可以直接跑 `swift test` 了。
  - 真机走查：2026-12-04 用户回报验过、没问题（Pad，装的是 main `d731344` 出的包；手机当天没连）。走查项：Code Mode 会话里点 Bash / Edit / Read 各一行；实时刚发生的调用点开（文件没写到时是「点按重试」）；复制；长按行仍复制。
  - 已知边界：进行中的工具卡没有详情；外壳工具（REPL / Poll）不出卡；另存的完整输出文件在 Mac 上、手机打不开；详情里没有搜索 / 语法高亮 / 分享。
- **设置页「字体大小」四档已合并（2026-12-03，合并回 main，worktree 已删）**：
  用户要「设置里应该有字体大小调整」。`ui/theme/Theme.kt` `FontScale`（小 0.875× / 标准 / 大 1.15× / 特大 1.35×），
  `HerdrTheme(fontScale)` 在系统 sp→dp **换算结果**上乘档位倍率（只缩 sp；Android 14+ 系统字体放大后换算是非线性的，
  按 fontScale 重算会让倍率随字号漂移——规格轴评审抓到）；档位存 `bridgePrefs` 的 `fontScale`，`MainActivity` 喂顶层主题、即刻生效。
  设置页一行 = label + 分段钮（新标准件 `Common.SegmentedChoice`；用户看了真机否掉逐行打勾：「选择应该是 toggle button」），
  并排放不下时 label 在上、分段钮靠右在下（`SettingsScreen` 私有 `LabelControlRow`）。规范在 DESIGN.md
  （typography `font-scale` / `segmented-label`、spacing `segment-*`、components `segmented-choice`、交互模式「字体大小」）。
  测试 14 条 + 设置页 4 张与 `SegmentedChoicePreview` 截图基线；两轴评审返修过。
  已知边界：桌面小部件与系统 Toast 不随档位缩放；360dp 宽 + 系统 2.0× + 特大时分段钮比整行还宽；冷启动头一帧可能是标准字号。
  「聊天里的工具调用」那组已于 2027-01-01 换成分段钮。
- **session-info 01 会话显示 git 分支已收官（2026-12-03，ff 到 `ac8dd43`，已部署，Pad 真机验收通过，租约已释放）**：卡片第三行「分支 · 模型 · effort」、会话页副标题「项目目录 · 分支 · 模型」；bridge 只读 `.git`/`HEAD` 不跑 git（`GitBranch.swift`），proto `Agent.branch = 22`。记录在 `.scratch/session-info/issues/01-git-branch.md`。下一张 = 02 会话信息抽屉（已不被阻塞）。
- **命令面板切 Mods 清单、收藏胶囊已删（2026-12-03，ff `bfe3497`，已从 main 部署 12:19 的包，Mods 0.8.0）**：用户报两件「为什么」——
  ① composer 上方常驻 `aidlc-bugfix` 胶囊 = 命令收藏行（全局持久化、当前会话的清单里没有这条就永远取消不了）→ **整排收藏功能删除**
  （`CommandChipsRow` / `FavoriteStore` / 长按收藏 / `chip` token / chips 截图基线；启动时顺手清掉旧的 `cmdpal.favorites` 键）；
  ② `/` 只出 skills = bridge 扫 6 个磁盘目录 → **清单切到 Mods `$.command.list()`**，按 Claude 原生顺序全量列出（不筛不截断），
  每行右端来源小签（内置 / 插件 / 技能 / MCP）；`ClaudeSkillScanner` / `CommandCatalog` 缓存 / `SystemCommandLister` 与三个测试、fixtures 整套删除。
  链路：Mods 在会话启动、换会话、bridge 换地址、清单内容变了（`/reload-plugins` 等）时各报一次 `commands`（说明截到 400 字、不劈代理对）
  → `LiveSessions` 按「会话号 + 终端」整份替换 → `CommandsService.List` 按终端直读；没装 Mods 的会话回空，面板空态提示 `/reload-plugins`。
  Android 每次打开面板、会话 reset 时静默刷新（已有列表不闪、空结果不盖旧表），代次 + 取消保护旧请求。command-palette 那条收官记录里的
  磁盘扫描器与 chips 行已被本次取代（spec 顶部有修订说明）。
  - 版本：message-model 05 已把 Mods 占到 0.7.0，合并后升到 **0.8.0**。**已开着的会话要 `/reload-plugins` 才会报命令清单**，在那之前面板是空态「无可用命令 · 点此刷新」。
  - 验证：合并后 Swift 205 条（Mods / 投影层 / 回环 / 安装器，含官方 `claude plugin validate`）+ Android 184 条（会话页 / 命令面板 / 占位等）全绿——**两边都没跑全量**；
    两轴评审 Standards APPROVE-WITH-NITS / Spec 首轮 REQUEST-CHANGES（2 个 P1：bridge 换端口后命令清单永远补不上、刷新无加载态且旧请求覆写新清单）→ 返修后复审 APPROVE。
    部署后：真实 Mods 0.8.0 脚本在临时交互会话里发出 1 条 hello + 1 条 commands（223 条命令、55.6 KB），原样回放给已部署 bridge 的上报入口得 200。
    Pad 已装新包，眼验过：胶囊消失、面板开在输入坞同一个胶囊里、设备上的旧收藏键已清。
  - **待用户**：在**要用的那条会话**里 `/reload-plugins`（或新开会话）后在 Pad / 手机上点 `+` 或输入 `/` 眼验——内置 / 插件命令都在、左端有来源图标徽、右端有来源胶囊小签、过滤与点选补全照旧；
    手机没连，要装从 main 出的 APK。本次部署同时把 message-model 05 带上线了（05 那条的 7 条验收清单现在可以做）。
  - 已知限制：`/config`、`/theme` 这类打开交互界面的内置命令，手机发过去后终端会停在那个界面里、手机上看不到。
  - 部署时与另一个并行会话的 `build.sh` 撞车（我那次重签报 `.cstemp` 不存在），最终落地的包已核对签名与二进制内容；并行会话同时部署时要留神。
  - **追加（同日，ff `911c94b` + `5332126`，APK 12:52 已装 Pad）**：用户看了真机后要「左侧有个 icon 标识（badge）、右侧标签是胶囊形状」→ 行左端加来源图标徽
    （新标准件 `IconBadge`：24dp 全圆玻璃底 + 14dp 图标，内置=终端 / 插件=拼图 / 技能=闪电 / MCP=集线器），右端改胶囊小签（`Tag(pill = true)`）；
    顺手把 Tag 的边框色收编成 `C.TagBorder`。没开评审轮（纯 UI 小改，用户拍板的变更）。12:44 在 Pad 上对着 `/implement` 会话的真实数据眼验过。
  - **教训（同日，花掉用户十来分钟）**：清单是**按会话**上报的（命令随会话而异），用户在 A 会话里 `/reload-plugins` 后去看的是没重载的 B 会话，面板一直空；
    我上一版空态提示「需装 Mods；已开会话请执行 /reload-plugins」没说是「这条会话」，用户因此多重载了四次、还去 Mac 菜单把 Mods 卸载重装了一遍。
    已改成「这条会话还没上报命令清单：在它的终端里敲 /reload-plugins，几秒后点这里」。**让用户做带作用域的操作时（哪条会话、哪台设备）在提示和汇报里都说死。**
  - **追加二（同日，ff `967f81a`，APK 13:07 已装 Pad；用户当时在平板上用别的应用，没做真机眼验——待用户点一遍）**：用户要「点击 `+` 应该 composer focus 状态；
    composer blur 这个浮动窗口也关闭；`+` 不要蓝色」→ 点 `+` = 输入框先聚焦（键盘弹出）再开 / 关面板；**面板只在输入框聚焦时开着**（`+` 开的那次随失焦收掉、
    不自己回来；手打 `/` 的草稿还在，重新聚焦就再出现）；面板开着时 `+` 转 primary 色（原来转 tint）。聚焦与否由 `ChatScreen` 判定（`ComposerBar.onInputFocusChanged`）。
    测试：新增「加号开的面板点外面随失焦关、再聚焦不回来」「手打斜杠的面板失焦即关、再聚焦又出现」，两条反向变异都被杀（去掉请求聚焦 → 7 条红；
    面板不随失焦关 → 1 条红）；「键盘弹出」在 Robolectric 里观察不到，只能真机看。全量截图比对过（重录了命令面板两张基线）。没开评审轮。
- **message-model 09（切新路删旧路）已合并部署（2026-12-03，`d38d411`，用户免真机验收；Mac 已部署、Mods 0.11.0 已装、APK 已装 Pad；眼验清单在票 09）**——新路成唯一路径，试验开关删掉；Mods 升 0.11.0（不再报 append；剩下的语义过滤——子代理的片段 / 工具 / 输入、`/` 开头的输入不报——按用户决定搬进投影层，上报带 `agentId`；已开着的会话要 /reload-plugins，否则 0.9.0 的 append 上报会收到 422、user_input 块被跳过）；手机「没装 Mods」提示按用户决定直接删除，不移植。
- **message-model 08 已合并部署（2026-12-03，用户免真机验收）**：新路图片——整串只给引用（行 uuid + 块 + 内层下标 + 格式 + 大小），
  Mac 已部署，APK 已装 Pad。手机滑到才按引用调 `ImageProjected` 取图；280×200dp 固定框占位（不跳）、点开全屏双指缩放；一页最多留 24 张解码图。Mods 未改（0.9.0）。
  实施记录与有意不做的（两种失败不分、实时新图不记位置）在 `.scratch/message-model/issues/08-images.md`。
- **message-model 05 已合并、已部署（随上一条 12:19 的包）；2026-12-04 用户验收通过**：新路你说的话的占位——手机发的那句立刻出现（发送中，bridge 记「待落盘的发送」，
  多设备一致），回复中途说的以灰色「等待中」挂在末尾，被插入后出现在原位、转成下一轮的出现在下一轮开头、在 Mac 上撤回的立刻消失。
  协议 `ProjectedLiveBlock.user`（占位属于进行中区域，走 `live_reset`）；Mods 升到 **0.7.0**（`prompt` 上报带 `queued`；**已开着的会话要 `/reload-plugins`**）。
  实施记录、有意的决定（bridge 重启不重放等待中、只开旧路时不记占位等）与 7 条验收清单在 `.scratch/message-model/issues/05-user-message-placeholders.md` Comments。
  Swift 70+418、Android 517 全绿，变异 35 个全杀；两轴评审 Standards APPROVE-WITH-NITS / Spec REQUEST-CHANGES（已返修）。下一张 = 06（分支、压缩与提示行）。
- **message-model 04 已合并部署（2026-12-03，ff `7b560c0`）；2026-12-04 用户验收通过**：新路冒字——Claude 边说字边出现，光标由投影层定位。
  协议加「进行中接字」（`live_delta`）「进行中整段重设」（`live_reset`）与光标锚定（`ProjectedCursor`：是否在回复 + 锚到哪条 / 哪块 / 单独一行），
  首条整串自带打开这一刻的进行中全文与光标；落盘行到达即取代它对应的进行中的块（漏几段片段也会被纠正，不出两遍）；
  一轮结束含被打断的半截留到下一轮开始。Mods 升到 **0.6.0**（response 门行带 `step`；Mac app 启动时自动装，**已开着的会话要 `/reload-plugins`**）。
  手机新路下不再自行推断光标。实施记录、有意的决定（进行中状态机是旧路的同形副本，09 删旧路时它成唯一一份）与 7 条验收清单
  在 `.scratch/message-model/issues/04-in-progress-and-cursor.md` Comments。Swift 70+403、Android 513 全绿，变异 25 个全杀；
  两轴评审 Standards APPROVE-WITH-NITS / Spec APPROVE，返修只动措辞。部署租约已于 12-04 验收后释放。
  下一张 = 05（你说的话的占位）。
- **message-model 03 已合并部署（2026-12-02）；2026-12-04 用户验收通过**：新路实时——Mods 0.5.0 一个数组门钩子原样转发行，
  投影层接在后面，OpenProjected 流上多了「历史追加一条 / 按编号改一条」。Claude 新回复不用重开就出现，回复中途的插话出现在被插入的位置。
  验收清单与有意的决定（工具结果预览两边都只取 `content` 等）在 `.scratch/message-model/issues/03-live-rows.md` Comments
  （Mods 已被 04 的 0.6.0 取代，清单里的 0.5.0 按此理解）。下一张 = 04（冒字）——**已做完，见上一条**。
- **message-model 02 已收官（2026-12-02，merge `f725df2`，已从 main 部署）**：bridge 新投影层 + 新 RPC `OpenProjected`，手机设置「新消息模型（试验）」（默认关）开着时按整串画历史（无实时、只看最近 300 条，07 翻页前的临时口径）。
  Pad 真机眼验通过（插话在原位，2026-12-02）。部署租约仍归 main（同时挂着 16:53 那次 main 部署的验收），那边验完再 `zsh mac/build.sh --release`。下一张 = 03（实时）。
- **审批读屏兜底已整套删除、hook 超时改 24 小时（2026-12-02，merge `e928c05`，已从 main 部署并核验）**：用户拍板「不要读屏兜底」。
  起因是 12-01 一张 AskUserQuestion 卡挂满 29m50s 超时后掉进读屏兜底，手机上收到的是整屏原文（含 TUI 框线）。
  删掉 bridge `ScreenPromptParser` / `PendingApprovals` 读屏调度与按键作答、proto `ScreenPrompt` / `ScreenAnswer` / `PromptOption`
  （number+name 双 reserved）、Android `PromptContent.Screen` 与 `onAnswerScreen`、`screenScrollMax` token；**`ReadScreen` RPC 保留**。
  `PermissionHookSettings.timeoutSeconds` 1800 → 86 400（实测 Claude Code 2.1.333 接受）；bridge 启动时
  `PermissionHookInstaller.refreshIfInstalled()` 会把已装的老 `timeout` 与脚本 `--max-time` 一并升到新值（评审员抓到的 P1）。
  部署后核验：`~/.claude/settings.json` 本条目已是 86400、他人 hook 未动。**已在跑的 Claude 会话要重开才读到新配置。**
  hc 报 blocked 但没有 hook 挂起时（如信任文件夹）现在不出任何卡，只能去 Mac 处理。
  Swift 全量 `--no-parallel` 435 条、Android 全量 451 条全绿；评审首轮 REQUEST-CHANGES（P1 已修），复审因子代理撞额度中断、返修由主会话自审。
  部署租约仍归 main。**待用户**：手机 / Pad 装从 main 出的 APK；AGENTS.md 硬规则里「promptParser 读屏解析」那句已过时，待改。
- **会话卡片改版 `session-card-v2` 已收官并合回 main（2026-12-01，merge `6aa4162`；主体 `3131379`、评审返修 `9a4d573`、复审 nit `81fe65d`；已从 main 部署 23:07 的包）**：
  规格与实施记录（核实结论、有意的决定、测试数字、评审记录、**真机眼验清单 9 条**）都在 `.scratch/session-card-v2/spec.md`。
  协议：`Agent.helpers` 改名 `tools`（编号 12 不变），新增 `effort` / `context_used_tokens` / `context_window_tokens` / `is_agent`；
  Watch 额外收进**有 parent 的非 agent 终端**（`is_agent = false`），`ReadScreen` 对它们放开、`Open` 仍只对 agent；不新增读盘、不加定时器。
  核实过两件事：Herdr 侧栏的嵌套 = hc 的 `parent`（子终端继承父终端的 `where`）；上下文窗口表与用量口径（不含输出）对照 `claude` 内置表与真实状态栏。
  部署后对真实 bridge 核验：四个会话的模型 / effort / 已用 / 窗口都在线上，已用数与直接读会话文件逐个一致；普通程序子终端入表、读屏放开、`Open` 被拒。
  两轴评审两轮（Spec APPROVE、Standards APPROVE-WITH-NITS）；合并后 Swift 455 / Android 359 全绿；变异 55 个全杀；iOS `xcodebuild` 通过。
  **待用户**：手机 / 平板装从 main 出的 APK（`android/app/build/outputs/apk/debug/app-debug.apk`，2026-12-01 23:06 出的包）后按清单眼验。
  旧 APK 配新 bridge 时 Spaces 的会话数会暂时偏多（子终端被算进去），装新包即恢复。**部署租约归 main**——这次部署的包同时含票 06，
  两边的真机眼验都完成后 `zsh mac/build.sh --release`。worktree 与分支已删。
- **mods-live-channel 已收官（2026-11-29 → 2026-12-02，票 00–10 全 done）**：会话的实时内容改走 Claude Code Mods，「定时看文件」整套已删、会话文件只做历史与翻页；设计在 `docs/技术方案.md` §4.5，规格与逐票记录在 `.scratch/mods-live-channel/`。
  **待用户**：手机装从 main 出的 APK（`android/app/build/outputs/apk/debug/app-debug.apk`），按票 09 Comments 里的「真机验收清单」走一遍（含票 07 的光标与打断）；确认后 `zsh mac/build.sh --release` 释放部署租约（现归 main，票 07 部署时拿的，session-card-v2 的眼验也挂在这次部署上）；release 之后删 worktree `herdr-mods-live-channel` 与分支 `feature/mods-live-channel`（票 07 的 tab 还在用它当工作目录，所以暂留；已全部合回 main）。
  候选（未立票）：票 02 评审留下的四条结构意见与两条 P3（`LiveSessions` 拆值类型、`HTTP1Reply` 与 `HookEndpoint.Response` 合一、`follow()` 多余字段、两个 live 测试 target 重复的辅助代码；`ModsContractTests` 的子串钉子、Mods 报的 `aborted` 没进协议），见票 02 / 09 Comments。
- **Mac bridge 性能事故的两处 bug 都已修并部署（2026-11-29）**：① poll 全量重跑（merge `7682e71`）；
  ② 客户端取消流后服务端不清理（merge `bca0b30`，两轴评审均过）。部署后对着真实 bridge 实测：空闲 CPU 0；对
  218MB 会话反复开/断流三轮，每轮断开后 CPU 回基线、内存不逐轮上涨。**真机眼验已过（2026-11-29 晚，用户委托 agent 用 adb 在手机 `1bef2518` 上实测）**：进出同一条会话 6 轮，
  bridge 手里始终只有 1 个会话文件句柄、内存不逐轮涨、空闲 CPU 稳定在一个监听的量级（每 10 秒约 0.07 秒）；
  bridge 退出再拉起后，手机的会话流以 `UNAVAILABLE` 被切断，channel 重新 READY 后自己重开，会话页无报错。
  部署租约已释放；worktree 与分支已删。顺带查明：Android 退回列表页后不关最后一条会话的连接
  （`AppViewModel.openChat` 只在打开下一条时取消旧的），所以手机停在列表页时 Mac 上仍有一个约 0.7% CPU 的
  监听（跟随器；已随 mods-live-channel 票 08 删除；票 09 实测开着一条空闲会话的流 30 秒 CPU 与不开流相同，见技术方案 §4.5）——既有行为，不是这次的
  bug。曾建议「返回列表即关流」，用户否了（2026-11-29），不改。
- **已查明并修掉（2026-12-06，new-space-and-session 01）**：bridge 日志自 11-27 起偶发「hc 事件解析失败已跳过」——那是 Herdr 的
  布局事件 `doc`（`{data:{name:"herdr-app",version:N}, seq, type:"doc"}`，没有 terminal），`HcClient.processNotification` 原先把它当成
  缺字段的事件记了下来；现在先看 `seq` / `type`（缺了才记「解析失败」），没有 terminal 的静默跳过。部署后建了又关空间（布局变过）
  没有再出这条日志。
- **新 feature 线（2026-11-28 拍板）：对标 Moshi × Herdr 官方手机 app 的功能补齐**——PRD `.scratch/mobile-parity/prd.md`
  （五步路线图：发现 → 发送 → 通知 → 洞察 → 多机；功能差集与编排借鉴），线稿 `prototype/parity-wireframe.png`，竞品画廊
  `prototype/refs-gallery-v2.html`。**步 1「看得见、找得到」已 grill 三轮定稿并拆票**：spec 与七张票在
  `.scratch/parity-1-discover/`。**票 00（协议字段铺路）已收官**（2026-11-28，merge `5bf4f1c` + 收尾 `004acd4`；bridge 已从
  main 重部署，部署租约在 main 名下未释放）：`Agent.parent` / `Agent.model` / `ToolCall` 的任务变更已上线，`LiveClientTests`
  （`APP_LIVE=1`）对部署后的 bridge 对拍过；实现取舍与验证记在票面 Comments。`feature/t3-style` 已合入，01–06 都可以开。
  整条票线共用一个 worktree `herdr-parity-1-discover`（分支 `feature/parity-1-discover`，省每票 15 分钟首编；整条线收官后删）。
  **票 01（未读标记）已收官**（2026-11-29，merge `03f8d5f`）：`isUnread`（完成且 `turn > seen`）+ 组内未读在前；`RowCard`
  未读白点；写已读走现成的 Label RPC，`SeenMarker` 只认「可见的会话页所示的会话 == 打开的会话」（`ChatVisibility` 报告）。
  `herdr.seen` 实测过：hc 写得出读得到、不被改回，`herdr-app` 读的是 hc 上这个标签（二进制证据）。同批把 main 上 5 条
  Roborazzi 红基线重录了（3acceaa 两处）。**待用户**：装 `android/app/build/outputs/apk/debug/app-debug.apk`（从 main 出）
  按票面清单眼验——白点出现 / 排前 / 点开消失、答完退回列表后重新亮、Mac 上看过的手机不亮、手机点开后 Mac 桌面端
  未读提示同步消失、pad 竖屏转横屏接管后再完成一轮不亮。下一步 = 02 演示模式薄切片 ∥ 03 会话头副标题。只做 Android（AGENTS.md）。
- **架构债待改造（2026-11-24 全仓审核落库）**：spec 与 9 张分票在 `.scratch/architecture-debt/`
  （全部 `Status: needs-triage`）。核心结论：proto 类型直接当领域模型（P1-1）、数据源泄漏 gRPC 错误码
  （P1-2）、两端连接恢复语义分叉（P1-3）、配对格式三份实现（P1-4）。推荐先做独立的 04（配对共享）
  / 07（iOS 命令面板），再 01→02→03 主线；动工前照主流程先 grill，代码实施在 worktree 隔离。候补（2026-11-29，未立票）：
  两端客户端把会话流的「正常结束」当终态（由来见 `bca0b30`），是否改成一律重开。
- **feature 收官（2026-11-23）：command-palette 命令面板**——spec 与工单在 `.scratch/command-palette/`（两票
  全 done）。01（merge 23ecd61）：proto `CommandsService.List`（additive）+ Claude 六根扫描器（frontmatter
  宽松子集、同名项目级优先）+ TTL 60s 缓存（失败不缓存）；已随 build.sh 部署。02（merge 70d2b36）：Android
  `/` 候选面板（点选=补全不提交、过滤前缀>子串）+ 快捷 chips 行（收藏 DataStore 全局）
  + DESIGN.md 两行；`S.confirmPanelTop`/`S.chip` token
  收编。E2E：生产 bridge 直打 List 双源真拉（claude 107 / zcode 137 对上磁盘）。**真机验收留用户**：装新
  APK（`android/app/build/outputs/apk/debug/app-debug.apk`）后按票 02 四条眼验；已知顺手修复：3 张 Settings
  系 Roborazzi 基线在 main 上本就漂移红（环境渲染 AA 微差），已随票重录。
- **会话页 pad 真机反馈四条已修（2026-11-28，merge `2607b21`）**：进入即落在最新一条（列表初值即
  末块，不再从顶部动画滚下来）；聊天列表底部预留 34dp（末块完整露出渐隐之上）；输入栏上方引导胶囊撤、
  `/` 入口提示进占位符；流式光标撤。两轮两轴评审返修毕，**真机眼验留用户**。**待用户定夺三件**：
  ①超长回复进入时停在其开头（现状）还是结尾——**mods-live-channel 03 之后多了一层不一致：正说到一半时进来落在
  进行中正文的尾部，回复完再进来落在开头**；②「加载更早」后被拉回底部——已随 mods-live-channel 03 修掉主要场合
  （先翻到顶再点不再拉回；短列表同时露出顶部入口与底部时仍会），工单 `.scratch/android-chat-v2/issues/08-scroll-follow.md`
  可据此收窄；③流式光标——**已由 mods-live-channel 票 07 落地（2026-12-02）**，亮灭跟着 `turn_done`、贴在最后一个字后面。
- **会话页消息样式照抄 T3 Code 手机端已合并（2026-11-28，merge `dde37e5`）**：markdown 改自写同步渲染器
  （commonmark 解析 + 逐块渲染；compose-richtext 已移除——它异步解析、首帧为空，会话页「初值即末块」在长回复
  上落点会偏）；工具调用三层工作日志（单行 / 组头汇总带微光 / 展开逐行）+ 10 类图标；思考块；用户气泡（包住
  文字、≥352 才折叠、最后一块不留底距）；设置页「聊天里的工具调用」四档（默认全部显示）；DESIGN.md 入表
  md-* token 与组件条目。**验证分两段**：合到 `fc90f87` 时全仓 240 条单测全绿、截图比对（verify）过、
  spotlessCheck 过；之后按 pad 真机反馈改的两处（`3acceaa`：气泡留白、行内代码色）**按用户指示没跑测试**
  （只 assembleDebug），基线当时未重录——**已于 2026-11-29 重录**（`86a48bc`，随票 01 合入 main；逐张看过对比图，差的
  正是这两处有意改动；同批把 Roborazzi 测试 JVM 堆提到 4g，1280dp 那张的对比图此前 OOM），全仓回到全绿。
  **真机眼验留用户**（pad 11-28 21:29 已装合并后的包；装后的留白没实测到，pad 灭屏）。
  未做：任务列表勾选框（现显示字面 `[ ]`）、数学公式、mermaid、语法高亮只 5 类（T3 10 类）——等用户点名；
  与 T3 的偏差（行内代码提亮、气泡不留底距、AI 软换行）记在 DESIGN.md。
- **后台任务通知不再当用户发言（2026-11-28，merge `ab8a2a2`）**：宿主以 user 身份落盘的 `<task-notification>`
  记录原先在 pad 上原样成了用户气泡；现在 `userInputText` 整条不算用户输入（用户气泡 / 轮起点 / 分页分组同一
  口径）。**未跑测试、未做独立评审**（用例 `taskNotificationIsNotABubble` 已补未执行）——下次动 bridge 先
  `swift test --filter NormalizeTests`。bridge 已 `zsh mac/build.sh` 重新部署（11-28 21:42，冷编译 660 秒，进程已在 7790 监听）；
  **部署租约归 main，真机验收完执行 `zsh mac/build.sh --release`**。
- **并行装包坑（2026-11-28 实录）**：从 feature 分支往 pad 装的包不含 main 上刚合入的 widget 05 DataStore 修复，
  把别的会话装好的包盖了回去。往真机装包前先把 main 并进分支（或确认分支已含 main 上的修复）。

- **新 feature（2026-11-20 晚拍板，用户选「技术最优解」）：Swift 原生 bridge + gRPC 迁移**——spec 与 8 张 tracer-bullet 工单在 `.scratch/swift-grpc-bridge/`（01 契约骨架 → 02 hc/鉴权 → 03 读路径 → 04 写路径 → 05 mac app 收编 → 06 Android / 07 iOS 可并行 → 08 删旧层）。工具链事实在记忆 `grpc-swift-toolchain`（grpc-swift-2 新仓库、依赖配平组合、macOS 15+/iOS 18+、首编 ~15min）。实施：逐票 `/implement`、票间 `/clear`。⑥ promptParser 与 widget 排在迁移之后（08 前不动 WS 协议）。
- **zcode 第二来源已整体移除（2026-11-23 用户拍板，merge 见 git log）**：无法手机审批（05 票 mini-spike 终审代答三路全死）= 围观无价值。三端代码/proto（Source 枚举 ZCODE 值、Agent/ChatMsg source 字段 reserved）/文档全清；工单目录 `.scratch/zcode-agent/` 保留作历史（spec 顶部有移除标注）。将来官方开放本地应答面，git 历史全套可捞。
- **流程新规（2026-11-21）**：①代码实施一律 worktree 分支隔离（AGENTS.md 硬规则）；②UI 遵循 DESIGN.md 升格硬规则，新增总规矩 7「交互态裁形」（按压/涟漪裁进圆角）——存量违规清理票已收官（2026-11-23 merge `eecdc9e`：RowCard/Settings 断开行/Inbox chips 三处修裁形 + `S.rowCard` shape token 收编，两轴 APPROVED、基线像素级 diff 无回归；按压手感留真机）。
- **工具链待办：SwiftPM 构建缓存（SE-0547，Swift 6.5 实现）**：Xcode 自带 Swift 升到 ≥ 6.5 后开——判据
  `swift package build-cache --help` 正常输出；执行 `swift package build-cache configure --global --enable-caching`，
  `swift package build-cache info` 能打印即完成。默认 opt-in；提案靠路径归一化让不同路径下的同一份代码命中同一份
  编译结果（Xcode 26 自带的编译缓存缺这一步，实测在 worktree 间几乎零收益）——开启后拿新 worktree 首编实测收益；
  只加速、不减少磁盘占用。本机 Swift 6.4.2 实测 `Unknown subcommand 'build-cache'`（2026-11-24）。
- **bridge 心跳已补（2026-11-20 晚）**：WsServer `heartbeatMs`（默认 30s，0 关闭）周期 ping、两个周期无 pong `terminate()`；手机端 OkHttp `pingInterval(15s)`。半开/黑洞连接由两端共同在 30s 量级判死，配合上一轮的请求级 15s 超时兜底。已随 mac app 重部署 + 真机验证（ping 到达/僵尸清除各有 bun 测试）。
- ~~步骤⑥（确认卡片）~~：已由 stateless-bridge 10–12 完成（hook 为主 + 读屏兜底 `ScreenPromptParser`，2026-11-24）。
- UI 定稿资料：`prototype/hifi-grok.html`（Grok 风七屏+Compose 落地对照表）、`prototype/ia-wireframe.html`（结构八屏）、`prototype/refs-gallery.html`（竞品 R1-R10）。**扫码配对（R9）已实现**（2026-11-21，merge `5519298`：Mac 菜单栏出码 + 两端扫码直连；多设备管理列为候选 feature——现状单设备、扫码=替换）。logo 源形与四概念对比在 `prototype/logo/`（**C·herd 已装机**，preview.html 双击即看）。
- mac 菜单栏图标已换 C·herd（2026-11-21，小尾巴销账）：自绘 template NSImage 三态（`StatusBarGlyph.swift`，源形 `prototype/logo/concepts/mono/c-herd-mono.svg` 着色包围盒 x22–86/y34–74 等比映射 24×18pt），两轴 review + 逐像素 AE=0 回归 + 真机菜单栏验证。**至此三端（Android launcher/iOS AppIcon/mac 菜单栏）品牌统一。**
- **Android 桌面状态小部件**（blocked 的 session 一眼可见；spec 与工单在 `.scratch/android-widget/`，01–03 早已收官，2026-11-28 收 **04 2×1 紧凑尺寸**（merge 49921af）、**05 刷新 Worker 撞 bridge DataStore**（merge 5d7e33e）与 **06 暗色文字对比度**（merge d405578）：桌面两档独立 provider——4×2「Herdr 状态」与 2×1「Herdr 状态（小）」，共用一份布局：**固定顶栏 + 可滚动的行列表**（2026-12-03 用户拍板「改为滚动」，见本段「可滚动列表同日已做」）；周期刷新两种尺寸都不在桌面才撤；推送内部兜底不外抛；app 与 Worker 统一用 `BridgePrefs.bridgePrefs`（同一文件只能有一个 DataStore 实例——05 修的既有 bug，旧代码下小部件刷新过之后再打开 app 还会直接闪退）；小部件的状态文案 / 空态 / 计数行用 text-secondary（06：tertiary 在黑底上对比度仅约 3:1，用户真机反馈「黑底黑字看不清」；口径已入 DESIGN.md `widget` 行）。**容器底 2026-12-03 从黑 45% 提到 `glass.veil` 90% 黑**（main ff `be1ad7a`）：用户报「透明背景看不清文字」——行卡本身不透明没问题，是直接落在半透明容器上的顶栏 / 空态 / 计数行被浅色壁纸冲淡（白壁纸上 secondary 对比度实测仅 1.22:1，现在约 6.3:1）；`StatusWidgetTest` 按「叠纯白壁纸后 ≥ 4.5:1」钉住；APK 已装 Pad（静默 `install -r`，装包后系统自己唤起 provider 重排过），**桌面上实际观感留用户看**（已看过）。**顶栏数据时刻同日改报绝对时刻**（main ff `62c8f03`，APK 已装 Pad 并截图核验）：相对年龄「刚刚」只在重绘那一刻成立，RemoteViews 不会自己重绘，会一直挂着「刚刚」（用户反馈「app 连不上但 widget 一直显示老数据」时实锤：21:04 还写着「刚刚」，数据是 20:58 的）→ 现在「更新 20:58」/ 跨天带日期（离线态的写法见本段「连不上就清空报错」），口径已入 DESIGN.md `widget` 行。**Tailscale 在 Pad 上被系统杀掉（同日诊断，未改代码）**：bridge 只监听 Tailscale 地址，隧道一断 app 与小部件全都连不上。起初以为是 Greeze 冻结，后来查实是更糟的**进程死亡**——`dumpsys activity exit-info com.tailscale.ipn`：12-03 当天被系统杀了 5 次（11:26 / 13:06 / 13:17 / 15:43 / 18:02，`reason=13 OTHER KILLS BY SYSTEM`，被杀时已是空进程 = VPN 服务先停了），18:02 那次之后 Pad 上没有隧道，直到用户 20:58:05 点开 Tailscale 才重新起来（`am_proc_start … prestart-top-activity`；Tailscale 自己 20:58:07.466 的 `magicsock: disco … now using` 与 GrpcBridge 20:58:07.493 变 READY 只差 20ms）。隧道醒着时建连只要 0.1–0.4 秒（含闲置 4 分钟后）。18:02 那次的触发原因日志已被冲掉（缓冲区只到 18:27），无法区分是省电策略还是 Android 对闲置 VPN 的回收。另外 Greeze 也确实冻后台进程：app（uid 10295）退出约 30 秒后被冻、重连停摆；Worker 被冻过 94 秒（`freezeUid SUCCESS … reason=new process`）。**建议用户（待操作，之后核验）**：把 Tailscale 设为「始终开启的 VPN」（设置 → 连接与共享 → VPN → Tailscale 齿轮；12-03 查 `always_on_vpn_app=null` 即没设），再把 Tailscale 与 Herdr Chat 的省电策略设「无限制」。**可滚动列表同日已做**（用户拍板「改为滚动」；main `680efc8`，合并点 `5bd9976`，APK 22:10 已装 Pad）：固定顶栏 + ListView，数据源 `WidgetListService`（manifest 里 `BIND_REMOTEVIEWS`），行 = `widget_row.xml`；点行 = 点击模板（**必须 FLAG_MUTABLE**，不可变会丢 fill-in）+ fill-in 终端名；「未展示」计数行与按高度裁定整块删除（`onAppWidgetOptionsChanged` / `GridSize` / `fitBudget` 全没了）；根布局 `clipToOutline`、列表底内距 6dp + `clipToPadding=false`；刷新文字键加全圆裁形涟漪（`widget_text_button`）；刷新失败留日志。起因：用户问「2×1 为什么只显示 2 个、没法滑动」「点刷新没用」——刷新其实成功了（快照 21:21:57），只是快照里 6 个会话只画得出前 2 个、其余连提示都没有，画面不变。测试：小部件 4 类 22 条（三处变异精确红三条）；**Robolectric 的坑**：`ListView.setRemoteAdapter` 只在真宿主视图路径生效，Robolectric 4.14.1 没有 `ShadowRemoteViews` / `ShadowImageView` / `getPendingIntentTemplate`，接线只能反射读 `RemoteViews.mActions`（测试里的 `RemoteViewsInternals`）；`RefreshWorkerTest` 见过一次偶发挂死在开头的 DataStore 写入（重跑不复现，未查）。`DESIGN.md` `widget` 行已同步。**连不上就清空报错、不留旧数据**（同日稍后用户拍板：原话「如果 tailscale 被杀了，那 widget 就应该为空，应该报错」；main `b772962`，合并点 `07d1ab9`，APK 22:24 已装 Pad）：旧的「离线保数据、只标离线」作废——刷新 Worker 拉取失败、或 app 前台非 READY 持续 8 秒（宽限：打开 app / 重连抖动时桌面不闪错误）都走 `Context.markWidgetOffline()` 单点：行清空、正文「连不上 Mac · 点「刷新」重试」、顶栏红点「离线 · 上次 HH:mm」（`snapshotAt` 只在成功时往前走，离线态原样带着）；`displayedRows()` 只认在线快照（旧版本存过的「离线 + 旧行」也显示不出来）；`AppViewModel.writeWidgetSnapshot` 改为只在 READY 时写；前台钩子没有单测（`AppViewModel` 内部构造 `GrpcBridgeClient`，没有注入口）。小部件 4 类 25 条、两处变异精确红 4 条，Android 全量 537 条绿。装包后 Pad 上实测：app 0.1 秒 READY（Tailscale 活着，已运行 1h27m），快照 22:25:15 在线 4 行；「连不上」的错误态只有自动化覆盖，真机上没见过（Tailscale 活着时造不出来）。**真机眼验留用户**（滚动版装包时 Pad 灭屏锁屏，只静默装了包、没截图没滑动）：小部件里上下滑能看到全部会话（底部露半行）、点某一行直达对应会话（验证点击模板 + fill-in）、点「刷新」有按压反馈且顶栏时刻更新、空态文案照旧；桌面若没按新布局重画（还是老的静态行槽）就把小部件删了重摆。「点击直达确认卡片」仍留作后续增强；写 widget 测试的 Robolectric 要点见 04 票「实施记录」。
- **新 feature（2026-11-21 拍板）：Android pad/大屏适配——全 5 票收官（2026-11-23）**——spec 与工单在 `.scratch/android-pad/`（spec Status: done）。01 断点策略（PadLayout.kt 纯函数，唯一断点 840dp）/ 03 列表渐隐 / 05 悬浮玻璃胶囊 Tab / 02 双栏 shell（ae3a5ec：≥840 ListDetailPaneScaffold 双栏，左列 tab 内容+底部 [Inbox|Spaces]+⚙ 胶囊行=floating-tab-bar 同件，右 pane 聊天常驻；选中会话=shell 状态非路由 push，四态收 RootNav saveable 跨断点不丢；14 张 Roborazzi 基线）/ **04 deep-link 回归（2ef9396）：实锤并修复 widget 直达在 activity 存活时丢 extra 的真回归**（singleTop 走 onNewIntent，旧消费点只读首帧 intent——冷启动才生效的第三度丢失；修法=EXTRA_TERMINAL 常量 + consumeTerminal 单点 + SideEffect 首帧消费），spike worktree/分支已删。DESIGN.md `large-screen` 形态表是唯一规范来源。147 测试全绿、两轴 APPROVED。**真机走查留用户**：600 零回归、返回键手感、跨 840 断点接管、widget 直达（冷启动+前台两时机）、发送/中断/blocked 卡/chips/加载更早/断连重连。
- iOS 端照 Android 抄结构（ServerFrame.swift 协议类型已同步 v1.1）。

## Herdr 概念透传（v1.1，2026-11-20 用户拍板）

- Agent 加 `pinned`（herdr.pinned）/`space`（herdr.space id）/~~`helpers`~~ **2026-12-01 改名 `tools`**（编号 12 不变；语义 = 正在并行的事，不再是「子 agent 数」）；同批新增 `parent` / `model` / `effort` / `context_used_tokens` / `context_window_tokens` / `is_agent`（session-card-v2）/`seen`（herdr.seen）。~~`index`（自定义看板 label）~~ **2026-12-01 已删**（从没用过，用户定整套删除：proto `reserved 14`，Inbox 筛选 chips 与卡片分类签一并移除；merge 258de3c+e1332b9，已部署；**真机眼验通过**（用户在协调者 tab 确认，经协调者转达）、部署租约已释放）。
- 新帧 `agent.label`：设置/删除自定义 label（labels 值空串=删除，透传 hc `terminal.label`）。现在手机端只用它写已读游标 `herdr.seen`（看板分类的 `index` 键 2026-12-01 已删）。
- 手机端三视图（chat/Grouping.kt 纯函数）：Inbox（Pinned 置顶区+状态分组，pinned 条目不重复进状态组）、Spaces（按 where 前缀+tab 号数值序）。
- herdr-app 手机端的 idea/waiting 概念查无实据（labels/commands/文档均无）——曾用自定义 index label 实现看板，2026-12-01 删除（Herdr 本身没有看板概念）。
- **协议 v1.2 spaces 帧**（用户反馈 Spaces 只有俩）：Space{name,terminals,agents,hottest}，含无 agent 的空间；`spaces.list` 请求 + hc 变化去重推送（`ws/spaceView.ts`）。手机 Spaces Tab 吃 spaces 帧而非 agents 过滤，空空间置灰沉底。

## mac app 备注

- 构建+部署：`zsh mac/build.sh` 一条命令——`swift build -c release --product HerdrChatBridge` → `mac/scripts/assemble-app.sh` 组 .app（暂存在 `mac/build/`，行为测试 `zsh mac/scripts/assemble-app.test.sh`）→ **稳定身份重签** → 退出旧实例 → **替换 /Applications/HerdrChatBridge.app** → 拉起。日常换新版就跑它；空 worktree 首次构建约 15 分钟。
- **签名体系**（2026-12-29 起）：`mac/build.sh` 走 `.kit/sign.sh`，用各 Mac 项目统一的苹果开发证书，取代原来的自签证书。没有有效证书就停。为什么不用 ad-hoc：每次重建换 cdhash，TCC/Keychain 授权全丢、syspolicyd 重复评估。临时改用 ad-hoc：`KIT_SIGN_IDENTITY=-`。换证书后第一次装机，系统授权要重新允许一次。
- mac app 没有 Xcode 工程（2026-11-25 起 SwiftPM 构建）：`mac/HerdrChatBridge/Info.plist` 是无占位符的字面文件，bundle 信息直接改它；`HerdrBridgeKit/Sources/HerdrChatBridge` 是指向 `mac/HerdrChatBridge` 的符号链接；`mac/build/`（暂存包）不进 git（.gitignore）。
- 换签名身份后若登录项失效：菜单里取消再勾一次「开机自动启动」。

## 纪律

见 `AGENTS.md` 硬规则；协议改动 = 改 `HerdrBridgeKit/Protos/bridge/v1/bridge.proto` → 跑 `zsh HerdrBridgeKit/scripts/gen-proto.sh swift` 重新生成 → 三端代码同步，三者同一个 commit。
