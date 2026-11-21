# AGENTS.md — herdr-chat-bridge

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code（首期）。三端 monorepo：
`bridge/`（Mac 常驻 TS 服务，bun）、`android/`（Compose）、`ios/`（SwiftUI），
`protocol/` 是三端测试共享的 fixtures。

## 会话入口

- 新会话先读 `HANDOFF.md`（现状、下一步、当期环境），按它指的路走。
- 写 hc 相关代码前读 `docs/技术方案.md` **第 2 节**（hc 协议实测细节）；动手前读 **第 10 节**（步骤与完成标准）。
- 改 WS 协议：先改 `docs/protocol.md`，重录 `protocol/fixtures/`，三端代码同步改，三者同一个 commit。

## 硬规则

- bridge 一律 bun（`bun test`、`bun run`），不配 tsx。对接 hc 前先加载 herdr-core skill（`~/.agents/skills/herdr-core`），`hc` 在 `~/.local/bin/hc`。
- fixtures 是三端测试的共同输入，别只改一端。
- git 提交身份：`-c user.name=GaoZimeng0425 -c user.email=gaozimeng0425@gmail.com`（个人仓库惯例，不改全局配置）。
- 代码实施一律在 **worktree** 分支隔离，完成后合并回 main：worktree 建在仓库同级目录、按 `herdr-<slug>` 命名（分支 `feature/<slug>`；throwaway spike 可短名），多线并行互不踩；spec/工单/文档改动直接在 main。合并条件 = 该票验收标准过 + `/code-review` 过；合并后删 worktree 和分支。
- 改 UI 一律遵循 **`DESIGN.md`**（单点规范：token + 总规矩 + 交互态裁形 + Do's/Don'ts 全在表里）：token 改动与 `ui/theme/Theme.kt` 同 commit；标准件（Common/RowCard）覆盖不了的形态先补表再造，不私开同义新件；按压/涟漪/选中底必须裁进组件圆角（`DESIGN.md` 总规矩 7）。
- CLI 跑 gradle：`JAVA_HOME=/opt/homebrew/opt/openjdk@17` + `ANDROID_HOME=~/Library/Android/sdk`（Android Studio 不受影响）。
- 本机无 iOS 模拟器 runtime：`xcodebuild test` 跑不了，逻辑验证用 swiftc 编临时 harness；`ios/` 改 `project.yml` 后要 `xcodegen generate`，产物 `.xcodeproj` 提交进仓。
- 易碎逻辑（transcriptReader 解析 jsonl、promptParser 读屏解析）各自独立模块 + 测试，未知格式跳过不报错。

## Agent skills（mattpocock 套件，`.agents/skills/`）

### Issue tracker

本地 markdown：工单/spec 放 `.scratch/<feature-slug>/`（一个 feature 一个目录，spec 是 `spec.md`，一票一文件 `issues/NN-slug.md`，`Status:` 行记 triage 状态）。见 `docs/agents/issue-tracker.md`。

### Triage labels

五个默认角色名：needs-triage / needs-info / ready-for-agent / ready-for-human / wontfix。见 `docs/agents/triage-labels.md`。

### Domain docs

single-context：根 `GLOSSARY.md` + `docs/adr/`，由 `/domain-modeling` 在术语/决策真正落定时懒创建。见 `docs/agents/domain.md`。

主流程 idea → ship（第 1–3 步保持在同一个未压缩的上下文窗口里）：

1. `/grill-with-docs` 拷问打磨想法。有仓库就用它，不用 stateless 的 `/grill-me`。
2. 有要 runnable 答案的设计问题（状态模型、UI 手感）：`/handoff` 出去 → 新会话 `/prototype` 做抛弃式原型 → `/handoff` 把结论带回来。
3. 多会话工程：`/to-spec` 出规格 → `/to-tickets` 拆 tracer-bullet 工单（声明 blocking edges）→ 逐 ticket `/implement`（ticket 之间 `/clear`），或整体 `/implement-spec` 让 subagent 并行啃。单会话能装下的直接 `/implement`。
4. 代码一律 `/tdd` 红绿切片驱动；每个 ticket 收尾 `/code-review`（Standards + Spec 两轴）。
5. `/retro` 收尾：改的是 agent 环境（指针、检查、标准），不是代码。

匝道（汇入主流程）：

- bug 抗第一眼 / 间歇性 / 回归 → `/diagnosing-bugs`：先做出一条对本 bug 变红的 tight feedback loop，再谈理论；修完同会话 `/retro`。
- 外来 issue 堆积 → `/triage`。自己 `/to-tickets` 出的工单已经是 agent-ready，不要再 triage。
- 大到装不进一个会话的雾中工程 → `/wayfinder`（出决策不出交付物），雾散后在 `/to-spec` 汇入主流程。

底盘词汇：`/domain-modeling`（术语表、GLOSSARY、ADR）、`/codebase-design`（deep module 的形状词汇，tdd 与 improve 都说它）。拿不准用哪个 skill → `/ask-matt`。写或改 skill、AGENTS.md、被指向的文档 → `/writing-for-agents`。
