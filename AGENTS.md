# AGENTS.md — herdr-chat-bridge

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code。（zcode 第二来源已于 2026-11-23 移除——无法手机审批，用户拍板；git 历史可捞。）**单进程纯 Swift bridge**（迁移
cutover 后，bun/TS 层已删）：`HerdrBridgeKit/`（仓根 SPM 包，三个库 target：HerdrBridgeKit 服务端 /
HerdrBridgeKitProto 契约 / HerdrChatClient 客户端，mac app 与 iOS app 共用）、`mac/`（菜单栏 app：包内
可执行 target `HerdrChatBridge`，源码留在 `mac/HerdrChatBridge/` 经符号链接进包；内嵌服务端）、`android/`（Compose）、`ios/`（SwiftUI）。平台门槛 **macOS 15+ / iOS 18+**
（grpc-swift 依赖配平，见记忆 grpc-swift-toolchain）。

**当前范围：只做 Android，iOS / iPad 以后再支持**（2026-11-28 用户拍板）。新功能、新 UI 一律只落 `android/`；
`ios/` 维持既有最小闭环（Inbox / 聊天 / 设置 / 扫码配对），不跟新功能，只要求协议改动后仍能编译。

## 会话入口

- 新会话先读 `HANDOFF.md`（现状、下一步、当期环境），按它指的路走。
- 写 hc 相关代码前读 `docs/技术方案.md` **第 2 节**（hc 协议实测细节）；动手前读 **第 10 节**（步骤与完成标准）。
- 改协议：先改 `HerdrBridgeKit/Protos/bridge/v1/bridge.proto`（package `bridge.v1`）→ 跑
  `zsh HerdrBridgeKit/scripts/gen-proto.sh swift` 重生成 Swift 产物并提交（Android 构建期经
  `android/app/src/main/proto` 符号链接自动重生成；iOS 直接吃 kit 生成码）→ 三端代码同步，
  三者同一个 commit（iOS 侧不跟功能，只保证仍能编译——见「当前范围」）。`docs/protocol.md` 是 WS 时代归档，不再是契约源。

## 硬规则

- 构建链只有 SwiftPM + gradle 两条（Xcode 只管 iOS）：Swift 侧在 `HerdrBridgeKit/` 下 `swift build` / `swift test`
  （mac app 是包内 target，一并编译；部署跑 `zsh mac/build.sh` = `swift build -c release` → 组 .app → 统一证书签名，
  占住部署租约——真机验收完 `zsh mac/build.sh --release`）；Android 侧照下条 gradle 环境变量。对接 hc 前先加载 herdr-core skill（`~/.agents/skills/herdr-core`），`hc` 在 `~/.local/bin/hc`。
- proto 是三端契约的单一源（符号链接同一文件）；`HerdrBridgeKit/Tests/Fixtures/` 是 Swift 测试
  的仓内输入（缺失要大声死，别静默空数组）。
- git 提交身份：`-c user.name=GaoZimeng0425 -c user.email=gaozimeng0425@gmail.com`（个人仓库惯例，不改全局配置）。
- **每次提交就推送**（2026-12-28 用户拍板）：commit 完立刻 `git push` 所在分支，文档直接在 main 上的提交也一样，不留「本地领先 origin」的尾巴；worktree 分支合并回 main 后推 main，删分支时把远端同名分支一并删掉。推送被门禁拦下（如 Mimosa 安全扫描）就停下来如实说明，不绕过、不改门禁配置（Mimosa 把 Python 里所有 `open(..., "w")` 报成路径穿越高危，加校验与策略排除项都不放行——细节与处置见 HANDOFF）。
- 代码实施一律在 **worktree** 分支隔离，完成后合并回 main：worktree 建在仓库同级目录、按 `herdr-<slug>` 命名（分支 `feature/<slug>`；throwaway spike 可短名），多线并行互不踩；spec/工单/文档改动直接在 main。合并条件 = 验收标准过 + 整块做完后统一做一次两轴 `/code-review` 过（不按单个 commit 或中间小切片逐次评审）；合并后删 worktree 和分支。
- `remote-link/` 是 git submodule（几个应用共用的私有库：监听哪些地址、来源准入、令牌、配对码、挑地址与重连，ADR 0005）：新克隆、新建 worktree 后先 `git submodule update --init`，否则两端都编不过；要改它先在它自己的仓库里提交并推送，再在这里更新指针；带着它的 worktree 要 `git worktree remove --force` 才删得掉。
- **组件先找开源现成的**（2027-01-02 用户拍板）：`DESIGN.md` 标准件覆盖不了的交互组件（抽屉、选择器、手势类），先查收藏再上网找专做这件事的开源库，核对许可证、是否还在维护、与本仓 Kotlin / Compose 版本是否相容，选定后整套用——手势、动画照库自带的，本仓只套配色、圆角、尺寸，测试只测自己的代码。找不到合适的，把查过哪些、为什么不行告诉用户，由用户定要不要自己写。例子：`ui/AppSheet.kt`（dokar3/sheets）。
- 改 UI 一律遵循 **`DESIGN.md`**（单点规范：token + 总规矩 + 交互态裁形 + Do's/Don'ts 全在表里）：token 改动与 `ui/theme/Theme.kt` 同 commit；标准件（Common/RowCard）覆盖不了的形态先补表再造，不私开同义新件；按压/涟漪/选中底必须裁进组件圆角（`DESIGN.md` 总规矩 7）。
- CLI 跑 gradle：`JAVA_HOME=/opt/homebrew/opt/openjdk@17` + `ANDROID_HOME=~/Library/Android/sdk`（Android Studio 不受影响）。
- 本机无 iOS 模拟器 runtime：`xcodebuild test` 跑不了，逻辑验证用 swiftc 编临时 harness；`ios/` 改 `project.yml` 后要 `xcodegen generate`，产物 `.xcodeproj` 提交进仓。
- 易碎逻辑（会话 jsonl 的读取、翻译与投影：`TranscriptReader` / `ClaudeRowDictionary` / `Projection`）各自独立模块 + 测试，未知格式跳过不报错。

## Agent skills（mattpocock 套件，`.agents/skills/`）

更新用 `bunx skills update -p --source mattpocock/skills`。`code-review`（整块做完才评一次）和 `to-tickets`（工单写 Touches）有本仓自己的改动，更新会冲掉，更新后要合回去。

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
4. 代码一律 `/tdd` 红绿切片驱动（**样式 / 文案改动不加测试**，2026-12-04 用户拍板）；**整块任务 / 整个 feature 全部做完、准备合回 main 时统一跑一次 `/code-review`（Standards + Spec 两轴并行）**，不按单个 commit 或中间小切片逐次评审（2026-12-02 用户拍板）——必须用项目版 `.agents/skills/code-review/`：Skill 工具可能命中家目录同名 TS 通用版，装错就直接读项目版 SKILL.md 照做。
5. `/retro` 收尾：改的是 agent 环境（指针、检查、标准），不是代码。

匝道（汇入主流程）：

- bug 抗第一眼 / 间歇性 / 回归 → `/diagnosing-bugs`：先做出一条对本 bug 变红的 tight feedback loop，再谈理论；修完同会话 `/retro`。
- 外来 issue 堆积 → `/triage`。自己 `/to-tickets` 出的工单已经是 agent-ready，不要再 triage。
- 大到装不进一个会话的雾中工程 → `/wayfinder`（出决策不出交付物），雾散后在 `/to-spec` 汇入主流程。

底盘词汇：`/domain-modeling`（术语表、GLOSSARY、ADR）、`/codebase-design`（deep module 的形状词汇，tdd 与 improve 都说它）。拿不准用哪个 skill → `/ask-matt`。写或改 skill、AGENTS.md、被指向的文档 → `/writing-for-agents`。

## pstack 执行层（poteto 套件，已 ZCode 化，MIT）

与 matt 套件互补：matt 管「做什么」（上面那条管线），pstack 管「票内怎么做严」。源自 Cursor 插件 pstack（License 在 `.agents/skills/pstack-LICENSE`），已移植：Task→Agent 工具、模型面板→agent 类型（代码 `poteto-agent`、评审 `reviewer`、探查 `Explore`，无 per-call 模型旋钮）、transcript→会话工具（ListSessions/ReadSession）、`/deslop`→`/unslop`、`/loop`→`/loop-me`。

- 票内执行可改走 `/poteto-mode`（playbook 路由：feature/bug-fix/perf/hillclimb/refactoring/shipping…），子技能 `/architect` `/how` `/why` `/interrogate` `/swarm` `/arena` 也可单点直用。
- 改名避让 matt 同名件：pstack 的 tdd→`regression-test`（修 bug 先写失败回归测试，与 `/tdd` 建功能红绿切片分工）、teach→`explain`（讲透一个子系统）。
- 23 个 `principle-*` 是转向词表，mid-task 用名字纠偏（prove-it-works / subtract-before-you-add / attack-the-premise…）。
- 长任务/无人值守留决策审计 → `/show-me-your-work`。
- 收尾不变：`/code-review` + `/retro` 照旧；PR 推进/落栈用 poteto-mode 的 babysit/shipping playbook（走 `gh`）。

## 共用工具包 `.kit/`

- 签名、装机、提交检查和 AI 护栏来自 `macos-playbook/kit`,各 Mac 项目共用。不在这里手改,用那边的 `kit.sh sync` 更新;本项目的差异写在 `kit.conf`。
- 签名只走 `.kit/sign.sh`,装机只走 `.kit/install-app.sh`:统一的苹果开发证书,签名失败就停,不换别的证书。
