# HANDOFF — herdr-chat-bridge

> 交接文档：新会话从这里开始。写于 2026-11-20（骨架完成当天），实现细节以 `docs/` 为准。

## 项目一句话

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code：Mac 常驻 TS bridge（hc 协议 + Claude 会话 jsonl → WebSocket 聊天协议），Android/iOS 双端经 Tailscale 连 `ws://100.119.43.15:7790/v1`。

## 现状

骨架三端已建成、全验证、已提交（初始 commit `2937dd1`，未 push）：

| 端 | 已有 | 验证 |
|---|---|---|
| `bridge/` | **只有** config 加载（`src/config.ts` + zod + main 打印）；hcClient / sessionResolver / transcriptReader / wsServer **全部未写** | `bun test` 2/2 |
| `android/` | 完整 Gradle+Compose 工程；协议类型 `net/Frame.kt`（`@JsonClassDiscriminator("t")`）；占位 UI | `testDebugUnitTest` 5/5 |
| `ios/` | xcodegen 工程 + SwiftUI（Swift 6 零依赖）；协议类型 `BridgeClient/ServerFrame.swift`；占位 UI | xcodebuild BUILD SUCCEEDED + swiftc 解码 6/6 |
| `protocol/` | 6 个手写种子 fixtures，三端测试吃同一份文件断言一致 | 两端全过 |

## 新会话必读（按序）

1. `docs/技术方案.md` — 总设计。写 hcClient 前重点读**第 2 节**（hc 协议实测细节）与**第 10 节**（步骤和完成标准）；协议快速验证命令在附录
2. `docs/protocol.md` — WS v1 契约（改协议先改这里）
3. `protocol/README.md` — fixtures 约定

## 环境要点

- bridge 一律 **bun**（不配 tsx）；对接 hc 前先加载 **herdr-core skill**（`~/.agents/skills/herdr-core`）
- CLI 跑 gradle：`JAVA_HOME=/opt/homebrew/opt/openjdk@17` + `ANDROID_HOME=~/Library/Android/sdk`（见 `android/README.md`；Android Studio 不受影响）
- 本机**无 iOS 模拟器 runtime**：`xcodebuild test` 跑不了，逻辑验证用 swiftc 编临时 harness（把 `ios/HerdrChat/BridgeClient/ServerFrame.swift` + 带断言的 main.swift 编到 /tmp 直跑）
- `ios/` 改 `project.yml` 后要 `xcodegen generate`；产物 `HerdrChat.xcodeproj` 提交进仓
- git 提交身份：`-c user.name=GaoZimeng0425 -c user.email=gaozimeng0425@gmail.com`（个人仓库惯例，不改全局配置）

## 下一步：bridge hcClient（技术方案第 10 节步骤 1）

- 两个 `hc connect` 子进程（一个 `events.subscribe` 收通知，一个发普通请求——plain 模式 subscribe 后连接只收通知）
- `hello` 握手 `generation:1`，不要传 `framed:true`；心跳 15s，45s 没到判死重启；`missed` 后用新快照、丢弃 seq 不大于快照的事件
- 维护终端表，只关心 `created/finished/removed/status/turn/title` 事件
- **完成标准：命令行打印 agent 列表，状态实时变化**

之后依次：② sessionResolver + transcriptReader（terminal id → 打印与 Claude 界面一致的对话）→ ③ wsServer + 鉴权（websocat 走通 `auth → agents.list → chat.open → chat.send`）→ ④ launchd 常驻 → ⑤⑥ 双端 UI（先打通一端）。

## 纪律

- 协议改动 = `docs/protocol.md` + fixtures 重录 + 三端代码，**同一个 commit**
- fixtures 是三端测试的共同输入，别只改一端
- bridge 的易碎点集中在 transcriptReader（jsonl 无公开格式）和 promptParser（读屏解析），各自独立模块 + 测试
