# 01: 会话显示当前 git 分支

**What to build:** 手机上能看到每个会话所在目录当前的 git 分支：会话页标题下的副标题变成「项目目录 · 分支 · 模型」，Inbox / 空间详情的会话卡片第三行变成「分支 · 模型 · effort」。不在 git 仓库里的会话不显示分支；分离 HEAD 时显示短提交号。

来源：`.scratch/session-info/spec.md`（方案 A）。2026-12-03 用户要求（parity-1-discover 规格曾把「会话头显示 git 分支」列为不做，理由是要 bridge 跑 git；本票改为只读文件、不跑 git，用户拍板加上）。

**Blocked by:** None (can start immediately)。与 message-model 08 / 09 只在 proto 文件上有文本冲突（本票改的是会话列表的 Agent，不碰会话消息），谁后合并谁对账。

**Touches:** 协议（`Agent` 新增分支字段）；bridge 的会话列表（按会话 `cwd` 读分支）；Android 会话页头部副标题、会话卡片第三行；iOS 跟着改到能编译；DESIGN.md（副标题与卡片第三行的拼法）

**Status:** ready-for-agent

- [ ] bridge 不跑 git 命令：从会话 `cwd` 往上找 `.git`；是目录就读其中的 `HEAD`，是文件（worktree / 子模块，内容为 `gitdir: …`）就跟到那个目录读 `HEAD`；`ref: refs/heads/<名>` → 分支名，裸提交号 → 前 7 位；找不到 / 读不了 → 空
- [ ] 更新时机同现有的模型 / effort 字段（hc 事件到来时重算），不加定时器；同一目录的结果可以缓存到下一次事件
- [ ] 协议：`Agent` 新增分支字段（只加字段，编号不复用）；改 proto → 重新生成 → 三端同一个提交
- [ ] Android：会话页副标题「项目目录 · 分支 · 模型」、会话卡片第三行「分支 · 模型 · effort」，缺哪项就不显示哪项、不留孤立的分隔点；单行省略
- [ ] DESIGN.md 先改 `chat-header` 与 `session-card` 条目再实现；截图基线随之重录（逐张确认只是新增分支文字）
- [ ] 测试：bridge 主缝（假 hc + 临时目录里造 `.git` 目录 / worktree 的 `.git` 文件 / 分离 HEAD / 非仓库 → 真实 gRPC 客户端收到的分支）；Android 拼法纯函数单测；全量全绿；iOS 编译通过
- [ ] 真机眼验留用户：worktree 里的会话显示 feature 分支名，主仓库的显示 main；Mac 上切分支后，下一次会话有动静时手机上跟着变

**Out of scope**

- 未提交改动数、领先 / 落后远端等 git 状态
- 点分支名切换分支
