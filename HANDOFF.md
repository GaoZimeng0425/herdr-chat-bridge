# HANDOFF — herdr-chat-bridge

> 交接文档：新会话从这里开始。写于 2026-11-20（hcClient 完成当天），实现细节以 `docs/` 为准。
> 环境要点与长期纪律见 `AGENTS.md`（会话入口先读它，再看本页的「现状/下一步」）。

## 项目一句话

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code：Mac 常驻 TS bridge（hc 协议 + Claude 会话 jsonl → WebSocket 聊天协议），Android/iOS 双端经 Tailscale 连 `ws://100.119.43.15:7790/v1`。

## 现状

| 端 | 已有 | 验证 |
|---|---|---|
| `bridge/` | config + **hcClient 全套**：`src/hc/{types,lineReader,terminalTable,hcConnection,hcClient}.ts`；main.ts 起 hcClient 打印 agent 列表并实时刷新 | `bun test` 31/31；`bunx tsc --noEmit` 干净；**真 hc 实测**（下节） |
| `android/` | 完整 Gradle+Compose 工程；协议类型 `net/Frame.kt`；占位 UI | `testDebugUnitTest` 5/5（本轮未动） |
| `ios/` | xcodegen 工程 + SwiftUI；协议类型 `BridgeClient/ServerFrame.swift`；占位 UI | xcodebuild BUILD SUCCEEDED + swiftc 解码 6/6（本轮未动） |
| `protocol/` | 6 个手写种子 fixtures，三端测试吃同一份文件 | 本轮未动 |

hcClient 实现要点（实测 hc 0.1.21 / generation 1，全部形状抓包验证过，fixtures 在 `test/hc/*.test.ts`）：

- 两条 `hc connect` 子进程：事件连接（hello + `events.subscribe`，之后只收通知）、请求连接（hello + 普通请求）。各自监督循环：死亡/心跳超时（45s 无任何通知）→ 指数退避重启（1s→30s），事件连接重连后重新订阅拿新快照。
- 事件通知 `method:"event"`，`params:{seq, terminal, type, data}`；关心 created/finished/removed/status/turn/title/foreground/labels，未知类型跳过；`missed` 带新快照整表重建，`seq ≤ 快照` 的事件丢弃。
- `foreground` 事件 data 是**扁平**的 `{argv,cwd,name,pid}`；`labels` 是嵌套 `{labels:{…}}`（合并保留旧键）；`status` 事件的 data **不含** status_ms（保留旧值）。
- 测试用 `test/hc/fakeHc.ts`（环境变量编排的 fake 子进程）覆盖纯逻辑与监督循环，不打真 hc。

**完成标准验证记录（技术方案第 10 节步骤 1）**：`bun run src/main.ts` 对真 hc 打印 agent 列表，实测时间线 `blocked → idle → working → done`、turn 0→1、标题变化全部实时渲染（2026-11-20 12:22，probe 终端 t17g）。

## 本轮新踩的坑

- claude 信任弹窗默认选中 **「No, exit」**，接受要 `keys down enter`——正是技术方案 §6 确认卡片 `["down","enter"]` 的语义；本仓库目录已信任过一次。
- `claude -p`（一次性模式）**不上报 OSC 状态**，hc 里 status 恒 null；要触发状态事件得用交互模式。claude 二进制在 `~/.bun/bin/claude`。
- 开发 shell 的 PATH 没有 `~/.local/bin`，跑 main 要 `PATH="$HOME/.local/bin:$PATH" bun run src/main.ts`（或 config 里 hcCommand 写绝对路径）。
- bridge 补了 devDependency `@types/bun`，类型检查 `bunx tsc --noEmit`。

## 新会话必读（按序）

1. `AGENTS.md` — 环境要点、纪律、matt skills 流程
2. `docs/技术方案.md` — 总设计；做 sessionResolver/transcriptReader 前重点读**第 4 节**（会话文件路径与 jsonl 归一化）
3. `docs/protocol.md` — WS v1 契约（改协议先改这里）
4. `protocol/README.md` — fixtures 约定

## 下一步：sessionResolver + transcriptReader（技术方案第 10 节步骤 2）

- `foreground.pid → ~/.claude/sessions/<pid>.json → sessionId → ~/.claude/projects/*/<sessionId>.jsonl`（glob 找，不拼目录名）
- 监听 `<pid>.json` 变化，sessionId 变了发 `chat.reset`；jsonl 增量读（字节偏移 + 半行缓存），按 `message.id` 合并 assistant 多行 block
- **完成标准：给定终端 id，命令行打印出与 Claude 界面一致的对话**

之后依次：③ wsServer + 鉴权（websocat 走通 `auth → agents.list → chat.open → chat.send`）→ ④ launchd 常驻 → ⑤⑥ 双端 UI。hcClient 对上层暴露 `terminals()/get()/onChange()/request()`，wsServer 直接消费。

## 纪律

见 `AGENTS.md` 硬规则；协议改动 = `docs/protocol.md` + fixtures 重录 + 三端代码同一个 commit。
