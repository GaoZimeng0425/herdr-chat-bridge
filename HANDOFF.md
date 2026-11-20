# HANDOFF — herdr-chat-bridge

> 交接文档：新会话从这里开始。写于 2026-11-20（步骤 ①②③④ 完成当天），实现细节以 `docs/` 为准。
> 环境要点与长期纪律见 `AGENTS.md`（会话入口先读它，再看本页的「现状/下一步」）。

## 项目一句话

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code：Mac 常驻（**菜单栏 app**，`mac/`）TS bridge（hc 协议 + Claude 会话 jsonl → WebSocket 聊天协议），Android/iOS 双端经 Tailscale 连 `ws://100.119.43.15:7790/v1`。

## 现状

| 端 | 已有 | 验证 |
|---|---|---|
| `bridge/` | config + hcClient + sessionResolver/transcriptReader + wsServer 全套；`--chat <t>` 子命令；`--status-json`（app 用状态行）；`bun build --compile` 出单文件二进制 | `bun test` 81/81；`tsc` 干净；真 hc/claude/websocat 实测（下节） |
| `mac/` | **HerdrChatBridge.app**（SwiftUI MenuBarExtra，LSUIElement）：状态图标（hc up/重连/未运行）、启停 bridge、SMAppService 登录项开关、打开日志、退出；BridgeProcess 崩溃 1s→30s 退避自愈；`build.sh` 一键构建 | xcodebuild BUILD SUCCEEDED；swiftc harness 11/11；open .app 端到端全绿（下节） |
| `android/` | **步骤⑤已真机验证通过**：三视图（Inbox=Pinned+状态分组 / Index=看板 / Spaces=空间分组）、长按设 index、helpers/置顶徽章、发送对账、重连 | `testDebugUnitTest` 17/17；真机全链路（见验证记录） |
| `ios/` | xcodegen 工程 + SwiftUI；协议类型 `BridgeClient/ServerFrame.swift`；占位 UI | xcodebuild BUILD SUCCEEDED + swiftc 解码 6/6（本轮未动） |
| `protocol/` | 6 个手写种子 fixtures，三端测试吃同一份文件 | 本轮未动 |

hcClient 要点：两条 `hc connect` 子进程（事件订阅 / 普通请求）各自监督，心跳 45s 判死、退避 1s→30s、重连重订阅；事件形状全部抓包验证（`foreground` data 扁平、`labels` 嵌套、`status` 事件不带 status_ms；详见 `test/hc/*.test.ts` 与上轮记录）。

transcript/session 要点：

- `resolveSession(pid)`：`sessions/<pid>.json` → sessionId → `projects/` 目录 glob `<sessionId>.jsonl`（不拼目录名）；`watchSession` 监听 pid 文件变化（sessionId 变 = /clear、/resume → 调用方推 chat.reset）。
- `normalizeRecords`：assistant 按 `message.id` 合并多行 block，thinking 跳过；user 只认字符串 content（数组里的 text 块是 skill 注入，跳过）；tool_result 按 tool_use_id 挂回；isSidechain 与未知类型（attachment/mode/ai-title/atis-latch/cost-state 等 14 种，实测普查）静默跳过；坏 JSON 行跳过。fixtures 用真实形状+虚构内容：`test/transcript/fixtures/session-sample.jsonl`。
- `TranscriptReader`：字节偏移增量 + 半行缓存 + 截断视为重写（`poll()` 返回 appended/updated/reset）；归一化对全量行重跑再 diff，保证与首读同一套合并逻辑。
- `--chat`：hcClient 表查终端 → pid → resolveSession → readAll → 打印。

**完成标准验证记录**：

- 步骤 ①（hcClient）：真 hc 实测 `blocked → idle → working → done`、turn、标题全部实时渲染（2026-11-20 12:22，t17g）。
- 步骤 ②（sessionResolver+transcriptReader）：`--chat t17h` 对真会话打印，用户消息原文、Bash 工具行（description 摘要+结果）、assistant 总结全文与 Claude 界面一致（2026-11-20，含 tool_use→tool_result→text 完整链路）。
- 步骤 ③（wsServer+鉴权）：真 bridge + 真 claude 终端，客户端四步 `auth → agents.list → chat.open → chat.send` 全走通：ack ok → 同文本 user 回声 `chat.append` → assistant 回复「收到」实时 `chat.append`；websocat 冒烟：对 token 得 `auth.ok`（hcVersion 0.1.21），错 token 得 `close 4401 "bad token"`（2026-11-20，t17j）。
- 步骤 ④（常驻，app 形态替代 launchd）：`open HerdrChatBridge.app` → bridge-bin 子进程起、监听 100.119.43.15:7790、websocat `auth.ok`、日志实时写；`kill -9` 子进程 → 1s 内自愈重启（pid 换新）；quit app → 子进程带走、端口释放。INT→退出 0.05s。**「重启 Mac 自动连上」待用户在菜单勾选登录项后自然验证**（SMAppService，未替用户重启机器）。

wsServer 要点：

- `src/ws/frame.ts`：protocol.md v1 全帧集 zod（ClientFrame/ServerFrame 判别联合），改协议先改这里 + protocol.md + fixtures + 三端同 commit。
- `src/ws/server.ts`：第一帧必须 auth（10s 超时/错 token → 4401）；连接级只存 auth 状态 + 打开的 terminal；hc onChange → `agent.update`/`agent.gone`（snapshot → 全量 `agents`）；chat.open 同时建 hub 订阅；chat.send/interrupt/prompt.answer 透传 hc；screen.read 按协议回 bad_request 占位（步骤⑥做读屏）。
- `src/ws/chatHub.ts`：per-terminal reader/watchSession/fs.watch+轮询，最后一个订阅者退订时拆资源；`hasTranscript(pid)` 是 Agent 视图的数据源。
- `src/ws/whois.ts`：`tailscale whois` 人读格式解析（User.Name），loopback 放行、失败抛错按 4403 拒；`checkListenHost`：非 loopback 监听必须等于 `tailscale ip -4`，对不上拒绝启动。
- `src/token.ts`：`~/.config/herdr-chat-bridge/token`，首次生成 32B hex（600，目录自动创建）。
- config 新增可选 `tailnetUser`（whois 登录名精确匹配）。

## 本轮新踩的坑

- claude 信任弹窗默认选中 **「No, exit」**，接受要 `keys down enter`（§6 确认卡片同款语义）；本仓库目录已信任。`claude -p` 不上报 OSC 状态，触发状态事件要交互模式；claude 在 `~/.bun/bin/claude`。
- 开发 shell 的 PATH 没有 `~/.local/bin`，跑 main 要 `PATH="$HOME/.local/bin:$PATH" bun run src/main.ts`（或 config 里 hcCommand 写绝对路径）。
- bridge 类型检查 `bunx tsc --noEmit`（devDep `@types/bun`、`@types/ws`；注意要在 `bridge/` 目录下跑）。
- `node:http` 的 `listen(port, undefined, cb)` 会把 cb 挤掉（undefined 占了 hostname 位），promise 永不 resolve——host 为空时只传 (port, cb)。
- 修过 HcClient.stop 竞态：请求连接要 spawn 即登记 + 停止闸门，否则 stop 抢在 hello 前会悬挂（曾表现为 afterEach 5s 超时 + dangling process）。

## 新会话必读（按序）

1. `AGENTS.md` — 环境要点、纪律、matt skills 流程
2. `docs/技术方案.md` — 总设计；做双端 UI 前读 §5（协议）、§3（状态判定）、§6（确认卡片）
3. `docs/protocol.md` — WS v1 契约（改协议先改这里）
4. `protocol/README.md` — fixtures 约定（bridge 已能产出全部 v1 帧，可以开始真实录制替换种子）

## 下一步：步骤⑥ promptParser + iOS 端

- 步骤⑥（确认卡片）：bridge 侧 screen.read + 读屏解析 promptParser（独立模块+测试，§6）；blocked → prompt 帧带选项 → Android 已有 PromptCard UI + prompt.answer 透传。bridge 只差 promptParser。
- iOS 端照 Android 抄结构（ServerFrame.swift 协议类型已同步 v1.1）。

## Herdr 概念透传（v1.1，2026-11-20 用户拍板）

- Agent 加 `pinned`（herdr.pinned）/`space`（herdr.space id）/`helpers`（status.records 条数）/`seen`（herdr.seen）/`index`（自定义看板 label，null=未分类）。
- 新帧 `agent.label`：设置/删除自定义 label（labels 值空串=删除，透传 hc `terminal.label`）。看板分类用 `index` 键；手机设置后 Mac 侧 `hc get` 能读到同一份（已实测）。
- 手机端三视图（chat/Grouping.kt 纯函数）：Inbox（Pinned 置顶区+状态分组，pinned 条目不重复进状态组）、Index（按 index 分组+未分类兜底）、Spaces（按 where 前缀+tab 号数值序）。
- herdr-app 手机端的 idea/waiting 概念查无实据（labels/commands/文档均无）——用自定义 index label 实现看板是用户拍板的替代方案。

## mac app 备注

- 构建+部署：`zsh mac/build.sh` 一条命令——bun compile → xcodegen → xcodebuild Release（侧关签名）→ **稳定身份重签** → 退出旧实例 → **替换 /Applications/HerdrChatBridge.app** → 拉起。日常换新版就跑它。
- **签名体系**（照搬 pulse/NemoNotch 实战）：登录钥匙串里的稳定自签证书 `HerdrChatBridge Local Code Signing`（10 年，`mac/scripts/make-signing-cert.sh` 生成，首次已导入）。为什么不用 ad-hoc：每次重建换 cdhash，TCC/Keychain 授权全丢、syspolicyd 重复评估。注意：Resources/ 里的裸 Mach-O（bridge-bin）**不在 `--deep` 遍历范围**，要单独先签再签 app 本体（build.sh 已处理）。临时回退：`HERDR_SIGNING_IDENTITY=-`。证书丢失/换机：重跑 make-signing-cert.sh 并接受授权重新授予一次。
- `mac/Resources/bridge-bin` 与 `mac/build/` 不进 git（.gitignore）；`HerdrChatBridge.xcodeproj` 提交进仓（同 ios 惯例）。
- 壳↔bridge 协议：`--status-json`，stdout 一行一 JSON `{ev,hc,agents,terminals,listen,bridgeVersion,hcVersion}`，人读渲染转 stderr。
- 换签名身份后若登录项失效：菜单里取消再勾一次「开机自动启动」。

## 纪律

见 `AGENTS.md` 硬规则；协议改动 = `docs/protocol.md` + fixtures 重录 + 三端代码同一个 commit。
