# 01: 会话显示当前 git 分支

**What to build:** 手机上能看到每个会话所在目录当前的 git 分支：会话页标题下的副标题变成「项目目录 · 分支 · 模型」，Inbox / 空间详情的会话卡片第三行变成「分支 · 模型 · effort」。不在 git 仓库里的会话不显示分支；分离 HEAD 时显示短提交号。

来源：`.scratch/session-info/spec.md`（方案 A）。2026-12-03 用户要求（parity-1-discover 规格曾把「会话头显示 git 分支」列为不做，理由是要 bridge 跑 git；本票改为只读文件、不跑 git，用户拍板加上）。

**Blocked by:** None (can start immediately)。与 message-model 08 / 09 只在 proto 文件上有文本冲突（本票改的是会话列表的 Agent，不碰会话消息），谁后合并谁对账。

**Touches:** 协议（`Agent` 新增分支字段）；bridge 的会话列表（按会话 `cwd` 读分支）；Android 会话页头部副标题、会话卡片第三行；iOS 跟着改到能编译；DESIGN.md（副标题与卡片第三行的拼法）

**Status:** done（2026-12-03 用户 Pad 真机验收通过）

- [x] bridge 不跑 git 命令：从会话 `cwd` 往上找 `.git`；是目录就读其中的 `HEAD`，是文件（worktree / 子模块，内容为 `gitdir: …`）就跟到那个目录读 `HEAD`；`ref: refs/heads/<名>` → 分支名，裸提交号 → 前 7 位；找不到 / 读不了 → 空
- [x] 更新时机同现有的模型 / effort 字段（hc 事件到来时重算），不加定时器；同一目录的结果可以缓存到下一次事件
- [x] 协议：`Agent` 新增分支字段（只加字段，编号不复用）；改 proto → 重新生成 → 三端同一个提交
- [x] Android：会话页副标题「项目目录 · 分支 · 模型」、会话卡片第三行「分支 · 模型 · effort」，缺哪项就不显示哪项、不留孤立的分隔点；单行省略
- [x] DESIGN.md 先改 `chat-header` 与 `session-card` 条目再实现；截图基线随之重录（逐张确认只是新增分支文字）
- [x] 测试：bridge 主缝（假 hc + 临时目录里造 `.git` 目录 / worktree 的 `.git` 文件 / 分离 HEAD / 非仓库 → 真实 gRPC 客户端收到的分支）；Android 拼法纯函数单测；全量全绿；iOS 编译通过
- [x] 真机眼验留用户：worktree 里的会话显示 feature 分支名，主仓库的显示 main；Mac 上切分支后，下一次会话有动静时手机上跟着变

**Out of scope**

- 未提交改动数、领先 / 落后远端等 git 状态
- 点分支名切换分支

## Comments

### 实施记录（2026-12-03）

提交：`bd01da4`（功能，proto + 三端同一提交）、`e11e3c4`（评审返修）、`ac8dd43`（live 核验用例），均已快进合入 main。

- **bridge**：`HerdrBridgeKit/Sources/HerdrBridgeKit/GitBranch.swift` 的 `readGitBranch(cwd:)`——从 cwd 往上找 `.git`；目录读 `HEAD`，文件跟 `gitdir:`（相对路径相对 `.git` 文件所在目录）；`ref: refs/heads/<名>` → 名，裸提交号 → 前 7 位，其他 ref 原样显示；途经某层目录进不去（不存在 / 无权限）即返回空，不越过它报外层仓库的分支。`HcAgentSource.agentView` 每次构造 Agent 时现读（与模型 / effort 同一时机，随 hc 事件重算），**没有做缓存**（读一两个小文件，开销可忽略；票面写的是「可以缓存」）。非 agent 子终端不读。cwd 取值抽成 `HcTerminal.sessionCwd`，与 `Agent.cwd` 同源。
- **协议**：`Agent.branch = 22`。
- **Android**：`formatCardMeta(branch, model, effort)`（替代 `formatModelEffort`）与 `chatSubtitle(cwd, branch, model)` 共用 `chat/JoinDotted.kt`（去空白、丢空项、「 · 」拼接）。截图基线重录 5 张（卡片子会话 / 用量三档 / 超长截断、会话头 600 / 840），逐张看过对比图，差异只在新增的分支文字。
- **iOS**：kit `HerdrChatClient.Agent` 带上 `branch`（默认空串），`ios/` 未跟 UI；`xcodebuild` 通过。
- **DESIGN.md**：`row-meta` / `session-card` / `chat-header` 三条改为三项拼法。

### 验证

- 测试：bridge 主缝 `GitBranchLoopbackTests`（fake hc + 临时目录：主仓库深层子目录 / worktree 绝对 gitdir / 子模块相对 gitdir / 分离 HEAD / 非仓库 / 目录不存在 / 无权限目录 / 非 agent 子终端 / 切分支后下一条 hc 事件重算 → 真实 gRPC 客户端）；Android 拼法纯函数单测 + `ChatScreenBehaviorTest` 副标题接线；两端 ProtoMapping。
- 变异：bridge 8 个（不往上找、不跟 .git 文件、相对 gitdir 当绝对、不去 refs/heads/、分离 HEAD 全长、分支不传、非 agent 也读、不判目录可进）+ 客户端 7 个（不去空白、不滤空项、卡片顺序错、副标题丢分支、Kotlin / Swift 映射丢分支、ChatScreen 接线丢分支），**15 个全杀**。
- 全量：Swift `--no-parallel` 70 + 419 全绿；Android `testDebugUnitTest`（532 条，含截图 verify）+ `spotlessCheck` 全绿；iOS `xcodebuild` BUILD SUCCEEDED。
- 评审（两轴并行，整块一次）：Standards APPROVE-WITH-NITS / Spec APPROVE。返修：目录进不去即判读不了（Spec c1，补用例 + 变异）、`joinDotted` 独立成文件、`readGitBranch` 去 public、非 heads ref 的约定写进注释、proto 注释改前置（生成码文档完整）。未改：按 cwd 缓存（性能影响可忽略，票面可选）。
- 部署后对已部署 bridge 核验（`APP_LIVE=1 swift test --filter LiveClientTests/snapshotCarriesModelAndParent`）：主仓库目录的会话 `main`，`herdr-mm-07-paging` / `herdr-si-01-branch` / `herdr-si-03-usage` 三个 worktree 的会话各为自己的 feature 分支。
- APK（main `ac8dd43` 之前的 `e11e3c4` 出包，差异只是一条测试）已装 Pad `0782B800499C3540`。部署租约归 main。

### 真机验收清单（2026-12-03 用户验收通过）

1. Inbox 会话卡片第三行是「分支 · 模型 · effort」：开在 worktree 里的会话（如 si-03、mm-07）显示各自的 `feature/…`，主仓库目录的显示 `main`；不在 git 仓库里的会话只有「模型 · effort」，前面没有孤立的「·」。
2. 点开会话，标题下副标题是「项目目录 · 分支 · 模型」。
3. 在 Mac 上某个仓库里切分支后，那条会话下一次有动静（发一句话 / 状态变化）时，手机上卡片与副标题跟着变。
4. 很长的分支名单行省略，不把卡片撑高。
