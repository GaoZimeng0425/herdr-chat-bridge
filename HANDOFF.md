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
纯 Swift bridge（hc 协议 + Claude jsonl → gRPC `bridge.v1`），Android/iOS 双端经
Tailscale 连 `<tailscale-ip>:7790`（明文 h2c）。（zcode 第二来源已于 2026-11-23 整体移除，见下方注记。）

## 现状

| 端 | 已有 | 验证 |
|---|---|---|
| `bridge/` | **（已删，cutover 08）** 能力全部迁入 `HerdrBridgeKit/`（hcClient/ChatHub/transcriptReader/normalize + zcode 全链路）；契约在 proto | 迁移 01-08 票记录在 `.scratch/swift-grpc-bridge/` |
| 确认流程 | **stateless-bridge 10–12 全 done（2026-11-24）**：PermissionRequest hook 为主（工具权限、选择题 AskUserQuestion，手机/平板/电脑先答者生效），hook 覆盖不到的终端弹框（信任文件夹等）与 hook 失效时**读屏兜底**（屏幕原文 + 解析出的选项，作答服务端重读核对后按键）；`ReadScreen` 已实装；详见技术方案 §6 | 三票各自真机验收过（工单 `.scratch/stateless-bridge/issues/10–12`） |
| `mac/` | **HerdrChatBridge.app**（SwiftUI MenuBarExtra，LSUIElement）：状态图标（**C·herd 自绘剪影三态** `StatusBarGlyph.swift`：素形=hc 通/感叹号角标=hc 未通/斜杠=未运行）、启停 bridge、SMAppService 登录项开关、打开日志、退出；**「显示配对二维码」小窗**（R9，2026-11-21：`PairQrView` + kit `PairPayload`/`QrCode`）；单进程（05 票收编，多进程体系下线）；`build.sh` 一键构建 | SwiftPM 构建 + 组包脚本 27 项行为测试；换构建链后的部署核对（2026-11-25：进程路径/签名者/登录项/7790 均对上）；菜单栏图标真机验证（2026-11-21）；QR golden+往返测试；**新构建链的真机眼验留用户**（图标三态、配对二维码、登录项开关、手机回连） |
| `android/` | **UI v2（定稿 B·Grok 风）已装机**：底部三 Tab Inbox/Spaces/设置；Inbox=需要你→置顶→回复中→空闲→完成(折叠)（看板 chips 已于 2026-12-01 删除）；**会话卡片 v2（session-card-v2，2026-12-01）**：左中右三栏全部单行（头像 / 标题 · 空间 `#tab` · 模型 · effort / 时间 · 四态状态标记（兼未读）· 浅橘 tools 角标）+ 底部上下文用量进度条 + 圆角竖折的单层子会话（agent 与普通程序都挂在父卡下，普通程序点开是只读终端画面）；Spaces 一列+空间内列表；会话页 AI 无气泡（secondary 色文本流，弃 CLAUDE 标）+工具段跨消息合成一簇+markdown 样式（码块底/链接 tint）+确认面板覆盖 Composer+加载更早(chat.history)；**首启引导=扫码配对主按钮（手输兜底）+ 设置「重新配对」**（R9：CameraX+zxing，旋转/解码在 `net/QrDecode.kt` 带 6 测试；断开连接=解配对回引导页，两端同语义）；**C·herd 自定义 launcher 图标** | `testDebugUnitTest` 全绿（spotless+截图 verify 机器门槛）；扫码配对真机眼验过（2026-11-21） |
| `ios/` | xcodegen 工程 + SwiftUI（07 票最小闭环：Inbox/聊天/设置）；**扫码配对 sheet**（R9：AVFoundation，引导/设置双入口；`NSCameraUsageDescription` 已声明；`DEVELOPMENT_TEAM` 收编 project.yml） | xcodebuild BUILD SUCCEEDED；扫码 sheet **真机眼验留用户**（Xcode 连机 Run） |
| `protocol/` | **（已删，cutover 08）** WS fixtures 体系随旧层退役；Swift 测试输入在 `HerdrBridgeKit/Tests/Fixtures/` | — |

hcClient 要点：两条 `hc connect` 子进程（事件订阅 / 普通请求）各自监督，心跳 45s 判死、退避 1s→30s、重连重订阅；事件形状全部抓包验证（`foreground` data 扁平、`labels` 嵌套、`status` 事件不带 status_ms；详见 `test/hc/*.test.ts` 与上轮记录）。

transcript/session 要点：

- `resolveSession(pid)`：`sessions/<pid>.json` → sessionId → `projects/` 目录 glob `<sessionId>.jsonl`（不拼目录名）。每次打开会话、每次翻页现查一遍；**2026-11-29 起不再盯 pid 文件**（`watchSession` 随 mods-live-channel 票 08 删除）：**票 10（2026-12-01）起**：`/clear`、`/resume` 之后 Mods 为新会话报到（或 hc 表变化时读到进程文件已换号）→ 开着的流同流推 `reset` + 新快照 + 重放；两样都没有时重新打开才看到新会话。
- `normalizeRecords`：assistant 按 `message.id` 合并多行 block，thinking 透传成 reasoning 块（截 2000 字）；user 只认字符串 content（数组里的 text 块是 skill 注入，跳过）；tool_result 按 tool_use_id 挂回；isSidechain 与未知类型（attachment/mode/ai-title/atis-latch/cost-state 等 14 种，实测普查）静默跳过；坏 JSON 行跳过。fixtures 用真实形状+虚构内容：`test/transcript/fixtures/session-sample.jsonl`。
- **会话文件只在打开和翻页时读**（mods-live-channel 票 08，2026-11-29，用户要求提前删）：打开 = `readWholeTranscript` 一次性整读（按 1MB 分块、一块一池，带每条消息首行的字节偏移）→ 取最后 50 条；翻页 = `TranscriptPager` 从文件末尾倒读。**「定时看文件」整套已删**（跟随器 `TranscriptFollower`、2 秒一拍的轮询、500ms 一次的会话监视、文件写事件监听、增量读取）：会话路径上没有任何定时器，Open 流上只有快照和确认卡事件。实时内容见下一条。解析前按字节预筛行类型（`TranscriptLinePeek`）。设计见 `docs/技术方案.md` §4.3。
- **实时内容（mods-live-channel 票 02，2026-11-30）**：Claude Code 里的 Mods（`mods/herdr-chat-bridge/`）把正文片段与落盘的行 POST 到 bridge 的 `127.0.0.1` 回环端口（口令 `~/.config/herdr-chat-bridge/mods-token`，地址由 Mac app 每次启动写在 `mods/plugins/herdr-chat-bridge/endpoint.json`）；实时会话台（`LiveSessions`）按「会话号 + 终端」存进行中的块与最近落盘的消息，Open 流在快照后紧跟重放、再是增量（`live` 事件）。没有任何定时器。**Mods 由 Mac app 自动安装（票 04，2026-12-01）**：app 启动时把 Mods 装进 Claude Code（本地 marketplace，`claude plugin list` 可见），之后新开的会话都带 Mods；已经开着、装之前起的会话要用户自己 `/reload-plugins`。bridge 重启后开着的会话靠 Mods 5 秒心跳自己重新报到（部署实测 1–3 秒）。手机界面已在票 03 接上 `live`：装新 APK 后就有实时正文；手机上的 APK 还没重装（旧 APK 仍只有历史）。
- **2026-11-29 修掉「客户端取消流后服务端不清理」**（merge `bca0b30`）：Open / Watch 流被取消（手机断开、
  或 bridge 停机）即退订，并以 `UNAVAILABLE`（`stream_cancelled`）收尾——两端客户端都把会话流的
  「正常结束」当终态，按 OK 收尾会让 bridge 停机后会话流不再重开。转发与收尾在 `CancellableEventStream.relay`，
  契约见 proto 头部状态码表与 `docs/技术方案.md` §5。
- `--chat`：hcClient 表查终端 → pid → resolveSession → `readWholeTranscriptMessages` → 打印。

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
- **新方向（2026-11-29 用户拍板）：会话的实时内容改走 Claude Code Mods，会话文件只做历史。** bridge 原先
  靠每 2 秒读会话文件跟进内容（整块出现、没有「说完了」信号）——这套已随票 08 删除；改为 Mods 把用户输入、流式片段、
  工具调用与结果、「说完了」上报到 bridge 的本机端口，下行仍走 hc `terminal.send`，历史与翻页仍读文件。
  只做 Android。用词统一叫 Mods（`GLOSSARY.md`）。调研结论与实测事实在记忆 `claude-integration-landscape`、`claude-code-mods-facts`（官方文档
  `code.claude.com/docs/en/plugins/mods`）。**现状：规格与十一张票在 `.scratch/mods-live-channel/`（spec + `issues/00–10`，用户 2026-11-29
  逐项确认）。**在共用的 worktree `herdr-mods-live-channel` / 分支 `feature/mods-live-channel` 里逐票 `/implement`（合并后 ff 续用）。**
  **票 02「bridge 端到端」已收官（2026-11-30，main `21a48fc`，已部署）：Mods 上报 → 回环端口的上报入口 → 实时会话台 → Open 流**
  整条路打通，只做正文；两轴评审各两轮通过，数字与留给后面几张票的输入都在该票 Comments。**票 03「Android：进行中的正文逐段出现」已收官（2026-12-01，main `18f2382`）**：手机界面接上了实时内容——
  进行中的正文接在列表末尾、贴着尾部跟随（瞬移）、往上翻不拉回、自己发送回末尾；两轴评审三轮，记录、变异终值
  （48 个：45 杀）与真机眼验清单在该票 Comments。本票只动 Android，bridge 没变、没有重新部署。
  **票 04「Mods 自动安装与重新报到、卸载」已收官（2026-12-01，main `3e0e429`，已从 main 部署，Mods 已装进用户的 Claude Code）**：
  安装器幂等 / 原地更新 / 对称卸载、心跳重新报到（真机：空闲 1.7 秒、正在输出 0.18 秒）、菜单状态与卸载入口；记录在该票 Comments。
  卸载残留（Claude Code 在 `~/.claude.json` 的 `declinedPlugins` 里记的那条）按用户决定由卸载器去掉（`50bd492`，只删那个元素、其余字节不动）；
  菜单眼验已过（用户 2026-12-01 确认）；已部署，部署租约已释放。
  **票 10「会话切换靠 Mods 发现、没装 Mods 的提示行」已收官（2026-12-01，main `2c418c4`，已部署，APK 已装平板）**：
  切换同流 reset + 新快照 + 重放（含读文件期间又切换的守卫、hc 变化时同样处理）；Android 没装 Mods 时列表末尾提示行。
  性能探针 `LiveIdleCpuProbeTests`（`CPU_PROBE=1`）：开着的流零事件、不增 CPU，但别的会话在干活时绝对零测不出（数字在票面）。
  **真机眼验已过**（2026-12-01 用户在协调者 tab 确认：`/clear` 后自动清空显示新会话、没装 Mods 的会话显示提示行）；部署租约已释放。worktree 与分支已删。
  **票 05「思考过程与你的消息即时显示」已收官（2026-12-01，main `696badb`，已部署，Mods 0.3.0）**：思考块（本机 Opus 5.5 / Sonnet 5.5
  的思考正文是空的，手机上只有带微光的「思考中」，正文开始时消失）、你发的话（Mac 上敲的、手机上发的）立刻是用户气泡、落盘换成正式消息、
  手机「发送中」占位还在时不出第二条；回复进行中发的那句（排队）要等这一轮结束才落盘，期间一直挂着。proto 没改。实测证据
  `.scratch/mods-live-channel/evidence/05-prompt-thinking-queue.md`，记录与真机眼验清单在该票 Comments。**已经开着的会话要 `/reload-plugins`
  才用上 0.3.0。** 真机眼验已过（2026-12-01 用户在协调者 tab 确认），部署租约已释放。
  **票 06「工具卡片：开始就出现、做完回填」已收官（2026-12-01，main `006308d`，已部署，Mods 0.4.0）**：工具一开始执行
  手机上就出卡（真正的工具名 + 与历史同规则的一句话说明），按「跨消息合成一簇」与已落盘的并成一组，做完回填（失败 = ✕ 与错误文本）。
  实测：用户环境里模型调的是 REPL / Poll 外壳，真正的工具只在 `tool.call` 和引擎补写的「合成行」里（证据
  `.scratch/mods-live-channel/evidence/06-tool-calls.md`，实验台新场景 `p06`）。**用户定**：外壳不出卡（历史同一口径）；成功卡的预览跟文件一致
  （REPL 里成功的调用文件里没有输出 → 没有预览）。体积上限：入参每个字符串 1000 字 / 3 层 / 20 项，结果 2000 字；真机一轮 2 MB 输出
  上报合计 3.4 KB。proto 没改。记录、变异（29 个全杀）与真机眼验清单在该票 Comments。**已经开着的会话要 `/reload-plugins` 才用上 0.4.0；
  手机要装从 main 出的 APK**（出包时手机没连 adb，留用户装）。**真机眼验用户决定跳过（2026-12-01，在协调者 tab 说「不验，继续做后续任务」）；部署租约已释放。**
  **票 07「光标与『说完了』、被打断时保留半截」已收官（2026-12-02，已合回 main 并部署；Mods 没改，仍 0.4.0）**：回复进行中末尾有
  tint 色打字光标，贴在 AI 正文最后一个字后面（用户定「贴正文末尾」：末项是你的话时单独一行，工具卡 / 思考块不画），亮 = 进行中的块开始、
  灭 = `turn_done`；被打断时已显示的半截（有字的正文 / 思考、工具卡）留到下一轮开始，迟到的合成行原位取代工具卡（实测打断后约 1.1 秒才补写）；
  重放时一轮已结束则末尾补 `turn_done`。proto 没改。记录、实测、变异（34 个全杀）与真机眼验清单在该票 Comments。**手机要装从 main 出的 APK，
  真机眼验留用户**。**下一步 = 票 09（收尾）**。票 01「协议铺路」已收官
  （2026-11-30，main `7ba7749`）：`ChatEvent.live` 六种
  实时事件、快照的 `mods_connected`、状态码表补 `read_transcript_failed`，三端同一个提交；iOS 共用库对 live 一律跳过，
  Android 全部映射但界面到票 03 才用；真实现现在不产生 live（要等票 02）。形状以 `bridge.proto` 头部注释为准，
  测试与评审记录见该票 Comments。票 00「实验与前提核实」已收官（2026-11-29）：
  结论、证据与给后面几张票的输入都在该票的 Comments（`.scratch/mods-live-channel/issues/00-spike-premises.md`），
  证据报告在 `.scratch/mods-live-channel/evidence/`，实验台在 `scripts/mods-spike/`（每改一次 Mods 至少重跑
  `p12` 和 `p5`）；规格已按实测修订，改动处都标着「票 00 实测」或「票 00 定」，动手前读规格即可。
  **票 08「删掉定时看文件」已按用户要求提前做完（2026-11-29，原话「现在就删除，不要让老逻辑影响代码逻辑」）**：
  跟随器、轮询、会话监视、增量读取整套删除，Open 流只剩「一次快照 + 确认卡事件」；手机上从这版起只有历史，
  直到 Mods 通道接上。原 08 里「会话切换靠 Mods 发现、没装 Mods 的提示行」拆到了票 10。记录见该票 Comments。
  **2026-11-30 已合回 main（`e59a73e`）并按用户指示部署（10:59 的包）；票 01 合并后部署过一次（11:59，`7ba7749`）；
  票 02 合并后又部署过一次（20:02 的包，`21a48fc`）**——界面已就绪（票 03），装新 APK 后带 Mods 的会话就有实时正文；Mods 自动安装在票 04，在那之前只有用
  `--plugin-dir` 起的会话带 Mods（命令见票 03 Comments）；手机上的 APK 还没重装（旧 APK 仍只有历史）。
  **用户已定（2026-11-29）**：① **不做兼容**——不保留「定时看文件」的老路，切换时整套删掉（`TranscriptFollower`
  及其轮询、重新定位会话、文件变化监听）；没装 Mods 的会话只有历史、没有实时；也不做总开关（原话「这是我一个
  人的项目」）；② bridge 不自动往运行中的会话敲 `/reload-plugins`，由用户手动；③ 思考过程逐段显示；
  ④ 加回「正在输入」光标，放第二步；⑤ 接受本机回环端口 + 本地口令。**已对齐的架构**：Mods 常开、对自己
  所在的会话全量上报，bridge 按会话号只转发手机正开着的那条；每次快照之后重放「快照里没有的已完成消息 +
  进行中的内容」；已完成的消息按记录 uuid 合并，进行中的内容不进列表的合并。**附带发现（用户 2026-11-30 决定不处理）**（见票 00）：用户的 Claude Code 是 vim 编辑模式，一轮回复从 INSERT 开始时按一次 Esc 只退出 INSERT、不打断，
  手机「打断」按钮第一次可能没反应（`HcChatSource.swift` 的 `terminal.interrupt` 是单次 Esc；连按两次即可）。
- **Mac bridge 性能事故的两处 bug 都已修并部署（2026-11-29）**：① poll 全量重跑（merge `7682e71`）；
  ② 客户端取消流后服务端不清理（merge `bca0b30`，两轴评审均过）。部署后对着真实 bridge 实测：空闲 CPU 0；对
  218MB 会话反复开/断流三轮，每轮断开后 CPU 回基线、内存不逐轮上涨。**真机眼验已过（2026-11-29 晚，用户委托 agent 用 adb 在手机 `1bef2518` 上实测）**：进出同一条会话 6 轮，
  bridge 手里始终只有 1 个会话文件句柄、内存不逐轮涨、空闲 CPU 稳定在一个监听的量级（每 10 秒约 0.07 秒）；
  bridge 退出再拉起后，手机的会话流以 `UNAVAILABLE` 被切断，channel 重新 READY 后自己重开，会话页无报错。
  部署租约已释放；worktree 与分支已删。顺带查明：Android 退回列表页后不关最后一条会话的连接
  （`AppViewModel.openChat` 只在打开下一条时取消旧的），所以手机停在列表页时 Mac 上仍有一个约 0.7% CPU 的
  监听（跟随器；已随 mods-live-channel 票 08 删除，开着流不再占 CPU，待票 10 重测）——既有行为，不是这次的
  bug。曾建议「返回列表即关流」，用户否了（2026-11-29），不改。
- **未排查**：bridge 日志自 11-27 起偶发「hc 事件解析失败已跳过」（`HcClient.processNotification` 收到的
  `event` 缺 `seq` / `terminal` / `type` 之一；原始事件没落日志，所以还不知道 hc 发来的是什么形状）。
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
- **Android 桌面状态小部件**（blocked 的 session 一眼可见；spec 与工单在 `.scratch/android-widget/`，01–03 早已收官，2026-11-28 收 **04 2×1 紧凑尺寸**（merge 49921af）、**05 刷新 Worker 撞 bridge DataStore**（merge 5d7e33e）与 **06 暗色文字对比度**（merge d405578）：桌面两档独立 provider——4×2「Herdr 状态」与 2×1「Herdr 状态（小）」，共用一份布局；**出几行按 launcher 报的格子高度裁定**（真实 inflate 量高，行数优先、不截断；横竖屏各一份由 launcher 按方向取用；尺寸变化即重排、同范围去重；launcher 没报高度时才用默认 4 / 1 行）；周期刷新两种尺寸都不在桌面才撤；推送内部兜底不外抛；app 与 Worker 统一用 `BridgePrefs.bridgePrefs`（同一文件只能有一个 DataStore 实例——05 修的既有 bug，旧代码下小部件刷新过之后再打开 app 还会直接闪退）；小部件的状态文案 / 空态 / 计数行用 text-secondary（06：tertiary 在黑底上对比度仅约 3:1，用户真机反馈「黑底黑字看不清」；口径已入 DESIGN.md `widget` 行）。**真机眼验留用户**（APK 已从 main 出包装 Pad）：摆 2×1、按格子高度出行数、旋转两向不截断、4×2 装得下四行仍是四行（装不下减行不截断，原来是第四行被裁）、离线保数据、点行直达、开过 app 后点刷新变「刚刚」、与 4×2 共存删一种另一种照常、深色壁纸下空态与离线态文字读得清。「点击直达确认卡片」仍留作后续增强；写 widget 测试的 Robolectric 要点见 04 票「实施记录」。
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
- **签名体系**（照搬 pulse/NemoNotch 实战）：登录钥匙串里的稳定自签证书 `HerdrChatBridge Local Code Signing`（10 年，`mac/scripts/make-signing-cert.sh` 生成，首次已导入）。为什么不用 ad-hoc：每次重建换 cdhash，TCC/Keychain 授权全丢、syspolicyd 重复评估。临时回退：`HERDR_SIGNING_IDENTITY=-`（ad-hoc 签名；组出来的包本身没有整体签名，回退时同样会真的签一次）。证书丢失/换机：重跑 make-signing-cert.sh 并接受授权重新授予一次。
- mac app 没有 Xcode 工程（2026-11-25 起 SwiftPM 构建）：`mac/HerdrChatBridge/Info.plist` 是无占位符的字面文件，bundle 信息直接改它；`HerdrBridgeKit/Sources/HerdrChatBridge` 是指向 `mac/HerdrChatBridge` 的符号链接；`mac/build/`（暂存包）不进 git（.gitignore）。
- 换签名身份后若登录项失效：菜单里取消再勾一次「开机自动启动」。

## 纪律

见 `AGENTS.md` 硬规则；协议改动 = 改 `HerdrBridgeKit/Protos/bridge/v1/bridge.proto` → 跑 `zsh HerdrBridgeKit/scripts/gen-proto.sh swift` 重新生成 → 三端代码同步，三者同一个 commit。
