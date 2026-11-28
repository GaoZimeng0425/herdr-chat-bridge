# PRD — 对标 Moshi × Herdr 官方手机 app：功能补齐与编排借鉴

Status: needs-triage（2026-11-28 初稿：调研 + 线稿 + 本 PRD；未 grill、未拆票）

- 配套线稿：`prototype/parity-wireframe.png`（整页图）/ `prototype/parity-wireframe.html`（可改）
- 参考截图画廊：`prototype/refs-gallery-v2.html`（R11–R32，每张带「借鉴」注记）
- 调研方式：Moshi 官网首页 / 两篇文章 / `docs/hooks`、两家 App Store 描述与 22 张截图、本机 `hc 0.1.22` 的 `--help` 与 `schema`。
  **三个文档级调研子代理因模型额度中断**，所以 Moshi 定价矩阵、Herdr 官方 Android 版差异、
  第三方客户端源码没核到——见 §9 事实缺口。

---

## 0. 一页结论

**两家是什么**

- **Moshi**（闭源，iOS 18+ / Android，4.7★ 645 评）：手机优先的 SSH/MOSH 终端，明说自己「叠在 tmux 或 Herdr 之上」；
  装一个 `moshi-hook` 后变成「agent 控制面」：Inbox、审批、Live Activity、Apple Watch、用量环、diff、预览。
  聊天视图（Chat View）是它的**实验功能**。
- **Herdr 官方手机 app**（免费、无账号，iOS 26+ / Android，v1.0.7，仅英文）：经 SSH 直连每台机器的 herdr-core，
  **本体是真终端**（Ghostty 主题渲染）+ Inbox + Spaces；强在「和桌面一模一样的终端」与可发现性（搜索、未读、pane 地图）。

**我们是什么**：聊天优先 + hook 原生审批 + 扫码即连（不用 SSH 密钥）+ 桌面小部件。这几样是优势，别丢。

**我们缺的，按分量排**

| 档 | 缺什么 | 谁有 |
|---|---|---|
| 最痛 | 推送通知（app 不在前台就什么都不知道）、图片/文件附件、语音听写 | 两家都有 |
| 很想要 | 搜索/跳转、未读状态、原始终端视图 + 按键栏、任务清单（TaskCreate/TaskUpdate）、改动 diff | 两家大部分有 |
| 加分 | 用量/上下文余量、看板、多机管理、演示模式、应用内横幅、文件浏览、浅色主题 | Moshi / Herdr 各有 |

**关键发现：补齐的代价比预想低。** 官方 app 的多数功能，底层原语 `hc` 本来就有（本机 0.1.22 的 API 共 36 个方法）：

```
按键栏     terminal.keys        enter / esc / tab / up / ctrl+c / alt+x / f5 …
附件       terminal.put_begin / put_chunk / put_finish / put_abort   文件落到终端旁、回显落点
新建终端   terminal.run + templates.list                              （含模板 = 启动预设）
读文件     file.read                 offset/limit，最多 8MB
跑命令     machine.exec              git diff / git status
多机       machine.list / connect    地址形如 machine/t7
读屏       terminal.read             （我们已有 ReadScreen）
```

**怎么走（五步，详见 §6）**

1. **看得见、找得到**——搜索、未读、横幅、演示模式、任务清单（几乎只加字段，不加服务）
2. **发得出**——附件、语音、终端透镜 + 按键栏、确认卡增强
3. **离得开**——通知（Android 前台服务发本地通知，不架中转服务器；iOS 端以后再做）
4. **看得懂**——看板、改动 diff、用量/余量、文件浏览
5. **连得上更多**——多机、从手机新建终端、pane 地图、个性化

---

## 1. 目标与范围

**一句话目标**：把「手机 = 这群 agent 的遥控器」做完整——

- **离得开**：人不在 app 里，也知道谁在等我。
- **看得懂**：除了对话，还能看到任务、改动、余量。
- **发得出**：图片、语音、按键，不只文字。
- **找得到**：会话多了以后，两下点到任意一个。

**范围**：**只做 Android**（iOS / iPad 以后再支持，已写进 AGENTS.md）；bridge 协议（`bridge.v1`）按需扩展；Mac 菜单栏 app 不动形态。
**不在范围**：其它 agent 来源（zcode 已移除）、ADE 式 worktree 编排、真终端渲染引擎。

**完成长什么样**：§3 差集表「我们」一列的 ❌ 和 ◐，在 Android 真机上能走通。iOS 专属项（APNs 通知、Live Activity）不在本 PRD 的交付里。

---

## 2. 对标对象速写

### 2.1 Moshi

| 面 | 它有什么 |
|---|---|
| Inbox | 每 agent 会话一行，新事件更新同一行而不是堆通知；待审批浮到最前；按项目/主机分组可见；行 = agent 图标 + 标题 + 一句最新动作 + 项目夹与模型小签 + 状态点 + 相对时间 |
| Chat View | 从真实 transcript 渲染成消息、工具卡、mini diff（文档自述「目前是实验功能」）；支持十余种 agent（Tier A 列了 18 个） |
| Kanban | 「每个 agent 的任务、提问、上下文预算」实时看板 |
| 审批 | 通知 / Live Activity / 灵动岛 / Apple Watch 上批、拒、答（Watch 作答要 Pro） |
| 用量 | Claude Code 5 小时 / 7 天窗口、Codex 等的限额环；上下文余量小环；约每分钟刷新 |
| 工作产物 | 从终端头进工作树 diff；任意 commit 的仓库树浏览（带语法高亮）；dev server 内置浏览器预览 |
| 输入 | 图片/文件粘贴（文章说以短链进 prompt、不落主机文件）；端侧语音（Parakeet / Whisper / Apple）或云 |
| 终端 | 为 tmux/Herdr/agent CLI 设计的手机键盘；可自定义快捷面板；手势绑定 |
| 多机 | workspace rail 按 git worktree 分组、跨所有机器；CONNECTIONS 列主机 |
| 通知通道 | Inbox、推送、用量快照**经 Moshi 自家服务器**（可开端到端加密）；脚本/CI 也能发（`moshi-hook notify / ask / job`） |

### 2.2 Herdr 官方手机 app

| 面 | 它有什么 |
|---|---|
| Inbox | 每台机器的每个 agent 一张列表，按 **needs you / done / working / idle** 排；蓝点 = 没看过；右滑置顶或标已读，左滑发 Esc；app 开着时横幅提示「谁需要你 / 谁完成了」 |
| 搜索 | 下拉或点搜索框，跳到任意机器的任意终端；**helpers 挂在启动它的父 agent 下面** |
| 终端 | 真终端，与桌面同款渲染（Ghostty 主题）；直接打字；按键栏（esc / ctrl / tab / 方向，可换页可改）；选中文本、看 agent 打印的图片；横滑标题切到同 tab 的下一个 pane，或点标题看全部 pane |
| Compose | 写多行、粘贴文本或截图、加照片、听写——作为一次粘贴 + 回车发给 agent；照片上传到机器、把路径打给 agent |
| 语音 | 手机端听写：系统语音，或下载一次的模型（Parakeet / Whisper，160MB–1GB） |
| Spaces | 桌面的空间和 tab 同步到手机，每个 tab 画成 pane 小地图；可 live 围观所有 pane 且不改变电脑上的尺寸；**从手机新建终端、重命名 tab** |
| 连接 | 手机自造 SSH 密钥或用 Tailscale SSH；连上一台后自动带出它认识的其它机器；**演示模式**（两台假机器随便逛） |
| 大屏 | 折叠屏 / iPad：侧栏 + 终端并排 |
| 限制 | 只连 herdr-core，不兼容 Herdr TUI；未提及推送通知（只有应用内横幅）与用量 |

### 2.3 同赛道还有谁（App Store 描述，未深入）

| 产品 | 一句话 | 值得记的独有点 |
|---|---|---|
| HerdrChat（开源 Apache-2.0） | SSH 聊天客户端，和我们最像 | 斜杠命令的 picker 出现在手机上（`/model`、`/effort`，可选「仅本会话 / 设为默认」）；静音某会话通知；通知带 agent 说了什么；内置演示主机 |
| Corral for herdr | 聊天为主 + 真终端兜底 | 选中回复的任意一行加评论、攒一批一次发出；给多个 agent 群发；在任意目录新起一个 |
| Heeler: Agent Console | 终端 + Chat 双视图 | Changes（未提交文件）、Files（只读浏览主机）、Hand Off（把活转给另一个 agent）、启动预设 + worktree |
| Drover | 「不是终端」的聊天客户端 | 切换 agent 的模式；回复里的 diff |
| Herdr: Agents on the Go | 官方开源 herdr-bridge 的客户端 | 锁屏审批；鼠标模式；搜索历史 |

→ 这一行说明：**「聊天化 + 手机审批」已经是红海**。我们的独特价值只在「hook 原生审批 + 零配置直连 + 小部件」这条线上，
§6 的排序也按「先补所有人都有的大洞」来。

### 2.4 我们已经领先的（线稿里全部原样保留）

- **聊天渲染成熟**：markdown 两段式流式、跨消息工具簇、思考卡、turn 耗时、排队标记、草稿——Moshi 的 Chat View 还叫实验功能，Herdr 官方没有。
- **审批更准**：权限卡和选择题走 hook，是结构化数据；两家的终端派要靠人读屏。
- **连接更简单**：Mac 菜单栏出二维码，手机扫一下就好；两家都要 SSH 密钥。
- **桌面小部件**（4×2 已有，2×1 另有票在做）；Herdr 官方没有，Moshi 的要 hook。

---

## 3. 功能差集总表

图例：✅ 有　◐ 部分　❌ 无　？未提及。「靠什么补」里的 `terminal.*` / `file.*` / `machine.*` 是 hc 的 API 方法。

### A · 列表与导航

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 多状态分组 Inbox | ✅ 需要你→置顶→回复中→空闲→完成 | ✅ | ✅ | — | — |
| 搜索 / 跳到任意会话 | ❌ | ✅ | ✅ | 客户端过滤快照，零协议改动 | 1 |
| 未读状态（蓝点） | ❌（`seen` 在协议里，UI 没用） | ？ | ✅ | 现有字段；语义开工前对一下 | 1 |
| 行里带「当前在干的活」 | ✅ 行标题就是终端 title（Claude Code 自己写的任务摘要，hc 的 `title` 事件推送，bridge 早就在读） | ✅ 到工具级（靠 hook 读会话） | ✅ 就是 title | 已有；工具级的活动行不做（要读所有会话的 jsonl，噪音大） | — |
| 应用内横幅「X 需要你 / 完成了」 | ❌ | ？ | ✅ | 客户端，吃现有 Watch 流 | 1 |
| helpers 嵌套展示 | ◐ 只有计数签 | ？ | ✅ | hc 地址 `t1b` 可推父子；proto `Agent.parent` | 1 |
| 胶囊角标「需要你 N」 | ❌ | — | ✅ | 客户端 | 1 |
| 滑动操作（右滑置顶、左滑 Esc） | ❌ | — | ✅ | `terminal.keys esc` / `terminal.label` | 不做（§8） |
| Spaces 按机器分组 | ❌ | ◐ 按 worktree | ✅ | 压多机（步 5） | 5 |
| tab → pane 小地图 / pane 网格 | ❌ | ◐ iPad 会话缩略卡 | ✅ | **数据源待确认**：hc 核心 API 无布局查询 | 侦察 |
| 「完成且未读」排到「回复中」前 | — | ◐ DONE 在 WORKING 前 | ◐ Done 在 Working 前 | 不做（2026-11-28 定：未读只是标记，不改分组） | — |

### B · 会话

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 聊天化渲染 | ✅ | ◐ 实验 | ❌ | — | — |
| 工具调用展示 | ✅ 工具簇 + 动词化摘要 | ✅ 工具树 / 行卡 | ◐ 终端原样 | — | — |
| 头部副行「项目 · 模型 · 分支」 | ❌ | ✅ | ◐ 机器名 | `Agent.model`（jsonl 有）+ 分支（bridge 取 git） | 1 |
| 任务清单 → 勾选清单 | ❌ | ✅ | ◐ 终端原样 | proto `ToolCall` 带入参；bridge 按调用顺序重建状态（数据源见 §9） | 1 |
| Edit 工具的行内 diff | ❌ | ✅ | ◐ 终端原样 | proto 带入参（old/new）；与 T3 样式移植票合流 | 2 |
| 思考卡 / turn 耗时 / 排队 / 草稿 / `/` 面板 | ✅ | ◐ | ◐ | — | — |
| 原始终端视图 | ❌（只在确认卡兜底里读屏） | ✅ 本体 | ✅ 本体 | `terminal.read` 已有 RPC | 2 |
| 按键栏 | ❌ | ✅ | ✅ | 新 RPC `Keys` → `terminal.keys` | 2 |
| 权限模式显示 / 切换 | ❌ | ✅ | — | 读屏解析 + 按键；脆，排后 | 5 |
| 改动 / 工作树 diff | ❌ | ✅ | — | bridge 跑 git（或 `machine.exec`），新只读 RPC | 4 |
| 文件浏览 | ❌ | ✅ | — | `file.read` + 列目录 | 4 |
| dev server 预览 | ❌ | ✅ | — | 不做（§7） | — |

### C · 审批与通知

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 权限卡 / 选择题手机作答 | ✅ hook 原生 | ✅ | ◐ 终端里按 | — | — |
| 「这句话会做什么」解释 | ◐ 有工具自带的 description | ✅ | — | 卡内加一行：本轮目标 / 上一句指令 | 2 |
| 有效期倒计时 | ❌（有超时机制，没显示） | ✅ | — | `created_at` 已有 + 超时值 | 2 |
| 批准 / 拒绝时附言 | ❌ | ✅ 评论入口 | — | `AnswerPrompt` 加可选 reason；拒绝附言走 hook 的 deny reason（形状开工前实测） | 2 |
| 推送通知（app 不在前台） | ❌ | ✅ 经其服务器 | ？ | Android 前台服务 + 本地通知（iOS 端恢复开发时再补） | 3 |
| 通知里直接批 / 拒 | ❌ | ✅ | ？ | 通知动作按钮回调 bridge | 3 |
| Live Activity | ❌ | ✅ | ？ | iOS 专属 | iOS 端时再做 |
| 桌面小部件 | ✅ | ✅ | ？ | 已有；加用量行 | 3 |
| 静音某会话 | ❌ | ？ | — | HerdrChat 有 | 3 |
| Apple Watch | ❌ | ✅（Pro） | — | 不做 | — |

### D · 输入

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 文本发送 / 打断 / 排队 / 草稿 | ✅ | ✅ | ◐ | — | — |
| 图片 / 文件附件 | ❌（「+」是占位） | ✅ | ✅ | 新 `UploadService`（客户端流）→ `terminal.put_*` → 落点路径进 prompt | 2 |
| 语音听写 | ❌ | ✅ | ✅ | 纯客户端（系统语音先上） | 2 |
| 多行 compose | ✅（输入框本就是多行） | ✅ | ✅ | 附件来了顺手加附件缩略行 | 2 |

### E · 连接与设备

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 配对 | ✅ 扫码 / 手输 | SSH 密钥 + Face ID | 手机造 SSH 密钥 / Tailscale SSH | — | — |
| 多机管理 | ❌（单设备，扫码 = 替换） | ✅ | ✅ | 手机侧设备列表 + `machine.list`（bridge 扇出 `machine/t7`） | 5 |
| 连接诊断（状态点 + 修复命令） | ◐ 连接指示 + 「hc 未连接」 | ✅ 五态 + doctor | — | 设置页补一屏 | 5 |
| 换网 / 睡眠后恢复 | ✅ keepalive + 重连 | ✅ Mosh | SSH | — | — |

### F · 工作与个性化

| 能力 | 我们 | Moshi | Herdr 官方 | 靠什么补 | 步 |
|---|---|---|---|---|---|
| 看板（任务 / 提问 / 上下文余量） | ❌ | ✅ | — | 任务清单最新态 + 挂起确认 + jsonl usage | 4 |
| 用量 / 限额（5h / 7d） | ❌ | ✅ | — | **数据源待 spike** | 侦察 → 4 |
| 演示模式 | ❌ | — | ✅ | 客户端假快照（预览里已有假数据） | 1 |
| 浅色主题 | ❌ | ✅ | ✅ | DESIGN.md token 过一遍 | 5 |
| 按键栏 / 手势自定义 | ❌ | ✅ | ✅ | 随按键栏 | 5 |
| 批量群发 / 行内评论 / Hand off | ❌ | — | — | 第三方有；备选池 | — |

---

## 4. 样式编排上借鉴什么

原则：**DESIGN.md 的规矩不动**（纯黑 Grok 风、零分割线、卡片底色统一、状态色只做小点、悬浮玻璃胶囊、停靠式确认卡）。
借的是「信息怎么排」，不是「长什么样」。对照图见 `prototype/refs-gallery-v2.html`。

| # | 借鉴点 | 来自 | 落到我们哪 | 注意 |
|---|---|---|---|---|
| 1 | **行里能看到「在干什么」** | Moshi R11、Herdr R22 | — | 我们已有：行标题就是终端 title（任务摘要）。Moshi 那种到工具级的活动行不抄 |
| 2 | **入口前置**：搜索框在列表顶、加号与齿轮在右上、动作行在底部 | Herdr R22/R25/R26 | Inbox、Spaces、空间详情 | 都是看得见的按钮，不加隐藏手势 |
| 3 | **一处状态，处处同形**：同一个 agent 在列表行、会话头、pane 格、通知、小部件里同一个头像、同一个状态点 | 两家 | 全局 | 我们的 space 身份色已经是这个思路，扩到「机器」维度 |
| 4 | **聊天 ↔ 终端一键切**：聊天是主视图，原始终端是兜底 | Moshi R12、Heeler | 会话页「透镜条」 | 聊天解释不了的场面（信任弹窗、进度条、菜单）切过去看 |
| 5 | **读的面独立成透镜**：diff、文件从会话头进，不塞进聊天流 | Moshi | 改动 / 文件透镜 | 聊天流保持轻 |
| 6 | **系统级可见**：锁屏 / 小部件是同一份数据的压缩版（当前回合 + 余量环） | Moshi R15 | 通知、Live Activity、小部件 | 压缩成「谁 + 在干嘛 + 还剩多少」三样 |
| 7 | **审批卡自带决策上下文**：会做什么、还有多久失效、能附言 | Moshi R18 | 确认卡 | 我们已有命令与 description，补「会做什么」和倒计时 |
| 8 | **工具结果卡片化**：`✎ Update 路径 +4 ✓`、`>_ Bash … · 14 pass`，点开看 diff | Moshi R12/R14 | 工具簇 | 与进行中的 T3 样式移植合流，别做两遍 |
| 9 | **Helpers 挂在父 agent 下**，用树线 | Herdr R27 | 搜索结果、看板 | 现在只有一个计数签 |

**不借的**：Herdr 的彩色状态签（违背「状态色只做小点」）、Moshi 的绿色高亮主按钮（我们是浅底黑字）、滑动操作（与你「不要隐藏式交互」的偏好冲突）。

---

## 5. 线稿骨架

图：`prototype/parity-wireframe.png`（三层 15 屏，虚线蓝底 = 新增，角标对应借鉴来源）。
其中 B5（锁屏 / 灵动岛）是 iOS 端的形态：Android 阶段先做普通通知，那一屏等 iOS 端恢复开发时再落。

```
引导（扫码 · 手输 · 先逛逛演示）
   → 主界面 · 悬浮胶囊  [ Inbox ｜ Spaces ｜ 看板 ] ＋ ⚙
        Inbox   → 搜索 / 跳转（helpers 嵌套）
        Spaces  → 空间详情（tab → pane 网格）
        看板    → 每 agent 的任务 / 提问 / 上下文余量
   → 会话页 · 透镜条  [ 对话 ｜ 终端 ｜ 改动 ｜ 文件 ]
        对话 = 现有聊天渲染 ＋ 任务清单 ＋ 行内 diff
        终端 = 屏文 ＋ 权限模式行 ＋ 按键栏
        确认卡停靠在底部（现有形态 ＋ 会做什么 / 倒计时 / 附言）
        Compose = 附件缩略行 ＋ 听写
   系统面：小部件 · 通知 · Live Activity
   设置：连接 · 设备与机器 · 通知 · 语音 · 按键栏 · 外观
```

结构上只有两处变化，其余都是往现有屏里加东西：

1. **胶囊第三格给看板**，设置挪进尾部 ⚙ 槽（pad 双栏现在就是这个形态，手机跟齐）。
2. **会话页标题栏下加一条透镜条**。

---

## 6. 路线图：一步一步怎么走

每一步 = 一个 `.scratch/<slug>/`，走既有流程：`/grill-with-docs` → `/to-spec` → `/to-tickets` → worktree 逐票 `/implement` → `/code-review`。
只做 Android；协议改动照硬规则「proto + 重生成 + 三端同一个 commit」，iOS 侧只保证仍能编译。规模是粗估（S ≈ 一两个会话，M ≈ 三五个，L ≈ 一周量级）。

### 并行侦察（不阻塞，开步 1 的同时派出去）

| 侦察 | 要回答的问题 | 影响 |
|---|---|---|
| 用量数据源 | Claude Code 的 5h / 7d 限额能从本机哪里读到？（已知上下文用量可从 jsonl 的 `usage` 算） | 步 4 用量面的范围 |
| 推送通道 | Android 前台服务在这台手机上能活多久（国产 ROM 的后台限制） | 步 3 的形态 |
| pane 地图 | `hc` 核心 API 没有布局查询（`hc ls --json` 只有 address/agent/cwd/state/turn/where），布局信息只在 herdr-app 里吗 | 步 5 做不做 pane 地图 |

### 步 1 · 看得见、找得到（`parity-1-discover`，规模 M）

> **spec 已出**（2026-11-28，三轮 grill 定稿）：`.scratch/parity-1-discover/spec.md`（ready-for-agent）。步 1 的细节以 spec 为准，本节只留概览。

- **做什么**（2026-11-28 grill 定稿）：未读标记（头像角白点，与 Mac 桌面共用已读；不另设组、分组序不动）；搜索 / 跳转；子会话（helper）在搜索结果里嵌套；胶囊角标；应用内横幅；演示模式；任务清单（TaskCreate/TaskUpdate）；会话头副行「项目 · 模型」。（原列的「最新动作」已撤：行标题就是终端 title，早就在。）
- **为什么第一**：不加任何新服务，只有几个字段（`Agent.parent` / `ToolCall` 入参 / `Agent.model`），
  却直接解决「会话多了以后找不到、不知道谁在干嘛」；产出的字段后面看板、通知、附件都要复用。
- **动什么**：proto 加字段（additive：`Agent.parent`、`Agent.model`、工具调用上的任务变更）+ bridge 归一化 + Android 列表 / 会话页（iOS 不动，additive 字段不影响它编译）；写已读走现有的 Label，不加新服务。
- **做完的标志**：搜索两下点到任意会话；任务清单在对话里是勾选列表；
  有 agent 转为「需要你」时当前页顶部出横幅；引导页能进演示模式逛完三个 Tab。

### 步 2 · 发得出（`parity-2-send`，规模 L）

- **做什么**：图片 / 文件附件；语音听写；终端透镜 + 按键栏；确认卡增强（会做什么 / 倒计时 / 附言）；Edit 的行内 diff。
- **为什么第二**：附件和语音是所有同类产品的标配，也是手机相对电脑唯一的短板——看不到屏幕、打字慢。
- **动什么**：新 RPC `Keys`（→ `terminal.keys`）；新 `UploadService`（客户端流 → `terminal.put_begin/chunk/finish`，
  落点路径拼进 prompt，与 Herdr 官方同语义）；`AnswerPrompt` 加可选 reason；语音先接系统语音。
- **做完的标志**：手机拍张照发给 agent，它能读图；按住说话出文字、改完再发；聊天里出现看不懂的场面时切到「终端」
  能用 esc / 回车 / 方向键应对；确认卡上有倒计时，拒绝时能写一句原因。

### 步 3 · 离得开（`parity-3-notify`，规模 L）

- **做什么**：Android 前台服务保活 + 本地通知（需要你 / 完成），通知上直接批或拒；小部件加用量行；静音开关。iOS 通知与 Live Activity 等 iOS 端恢复开发时再做。
- **为什么第三**：这是最痛的洞，但依赖步 1 的字段（通知文案要「谁 + 在干嘛」）和通道侦察的结论，所以排在后面而不是最先做。
- **通道**（推荐，详见 §8）：Android 用前台服务发本地通知，零中转。将来做 iOS 端时，推荐由 Mac bridge 自己当推送发送方直发 APNs——只经 Apple，不经我们架的任何服务器。
- **做完的标志**：手机锁屏、app 退到后台，agent 请求权限后 10 秒内通知到达，并在通知上直接批掉。

### 步 4 · 看得懂（`parity-4-insight`，规模 L）

- **做什么**：看板（胶囊第三格）；改动透镜（`git status` / `git diff`，只读）；用量面（上下文余量先上，限额压侦察结论）；文件透镜（只读）。
- **动什么**：bridge 侧维护每个会话的 任务清单最新态与上下文用量；新只读 RPC（改动列表 / 单文件 diff / 列目录 / 读文件 → `file.read`）。
- **做完的标志**：看板上一屏看到所有 agent 的任务进度与余量；agent 说「改了 3 个文件」时点开就能看到红绿 diff。

### 步 5 · 连得上更多（`parity-5-fleet`，规模 M–L）

- **做什么**：多机（手机侧设备列表 + hc 发现的其它机器，Inbox / Spaces 按机器分组、搜索跨机）；从手机新建终端 / agent
  （`terminal.run` + `templates.list`）；pane 地图（压侦察）；浅色主题；按键栏自定义；连接诊断屏。
- **为什么最后**：单 Mac 用户（现在的你）收益最小，但它改变存储结构（设备列表 + 当前设备），所以要和
  architecture-debt/04「配对格式共享」一起设计，别各做一套。

---

## 7. 明确不做 / 暂缓

| 项 | 理由 |
|---|---|
| Apple Watch | 我们没有推送服务器；Moshi 自己也把它限定为「快速分诊」。等步 3 之后再看 |
| dev server 预览、模拟器推流 | 要 bridge 起文件/端口服务，安全面与工作量都不小；与「遥控 agent」主线关系弱 |
| 真终端渲染引擎（libghostty 级） | 文字屏 + 按键栏已覆盖 95% 场景；渲染引擎是另一个项目 |
| Mosh 协议 | gRPC over Tailscale + keepalive 已够；重连语义有票（architecture-debt/03） |
| SSH 密钥管理、跳板机 | 我们不走 SSH；扫码即连是优势 |
| 滑动操作 | 见 §8 |
| 批量群发 / 行内评论 / Hand off | 第三方产品的巧思，先放备选池；等上面五步走完再评估 |

---

## 8. 待拍板的决策（每条带推荐）

1. **通知通道**。推荐不架中转服务器：Android 现在就用前台服务 + 本地通知；将来做 iOS 端时，由 Mac bridge 自己当推送发送方直发 APNs。
   Moshi 的 inbox 和推送都过它的服务器（所以才需要端到端加密这个补丁），我们的卖点恰恰是「不经任何人」。
   iOS 那一步的代价：需要开发者证书，通知内容会过 Apple。
2. **看板放哪**。推荐胶囊第三格（设置挪进尾部 ⚙ 槽）。理由：pad 双栏已经是这个形态，手机跟齐；放进 Inbox 顶部会把首页挤成两层。
3. **附件的落盘语义**。推荐 Herdr 官方的「传到 Mac，路径进 prompt」——`hc` 原生支持（`terminal.put_*`），
   Claude Code 认图片路径。Moshi 的短链方案要 bridge 起文件服务，更重。
4. **「完成且未读」排不排前**——**已定**（2026-11-28 步 1 grill）：不排前、不另设组。未读是独立于「会话状态」
   的一层标记（头像角白点），分组只看会话状态、顺序不动；同组内没看过的排前面。
5. **滑动操作**。你之前明确不要隐藏式交互（折叠、长按）。推荐不做滑动：左滑 Esc 的能力放进会话页已有的停止键和步 2 的按键栏。

---

## 9. 事实缺口与风险

| 项 | 现状 | 怎么补 |
|---|---|---|
| Moshi 定价矩阵（哪些要 Pro、价格） | 没读到（抓取超时） | 模型额度恢复后重读 `/pricing` |
| Herdr 官方 Android 版与 iOS 的差异、Google Play 截图 | 没核 | 同上 |
| Herdr 官方源码是否公开 | 没查 | 同上 |
| pane 地图的数据源 | hc 核心 API 无布局查询；events 快照的终端对象有 `cols/rows`、`parent`、`title`、`template`，但没有 pane 网格 | 侦察票 |
| 5h / 7d 限额数据源 | 未知 | 侦察票 |
| `seen` 的语义 | 实测 `herdr.seen` 恒等于 `turn`（277/277、15/15、0/0），首轮进行中 `turn` 为 0，所以未读 ⇔ `turn > seen` 自洽；桌面端何时写 `seen` 未核 | 开工前对一下桌面写入时机 |
| 任务清单的数据源 | 本机全部历史会话实测：`TodoWrite` 出现 0 次；`TaskCreate`、`TaskUpdate` 各 11 个会话文件。入参形状 `TaskCreate{subject, description, activeForm}`、`TaskUpdate{taskId, status}`（status 见过 pending / in_progress / completed）——清单要按调用顺序重建，不是一次性的快照数组 | `TaskCreate` 的返回里怎么给出 `taskId`，开工前实测 |
| 「拒绝附言」在 PermissionRequest hook 里的形状 | 未实测 | 步 2 开工前对照 `PermissionHookRouter` 实测 |
| Android 前台服务在国产 ROM 上的存活 | 未知 | 侦察票 |

**风险**

- **红海**：HerdrChat 开源且和我们几乎同形。护城河只在审批准确性与零配置直连，别在「终端渲染」上跟 Moshi / 官方拼。
- **协议膨胀**：五步下来 `bridge.v1` 会多五六个 RPC。每步都要过 architecture-debt/01（proto 类型别当领域模型）的线，别边加边欠。
- **在飞的线**：`feature/chat-ui-polish` 已于 2026-11-28 合并进 main（2607b21）；`android-widget/04`（2×1）仍在做，只动 `widget/`。
  步 3 的小部件改动要等它落地，否则撞 `WidgetRenderer`；步 1 现在没有阻塞。

---

## 10. 来源

- Moshi 官网 <https://getmoshi.app/>；文章 <https://getmoshi.app/articles/agent-hooks-live-activities-usage>、
  <https://getmoshi.app/articles/moshi-vs-ade>；文档 <https://getmoshi.app/docs/hooks>
- Moshi App Store（id 6757859949，v4.6.1，2026-11-26）：描述与 11 张截图（R11–R21）+ 官网 2 张设置页图（R31–R32）
- Herdr 官方手机 app 产品页 <https://herdr.dev/mobile>；App Store（id 6828898364，v1.0.7，2026-11-17）：描述与 8 张截图（R22–R29）+ 官网 1 张折叠屏图（R30）
- 同赛道其它：App Store id 6791874615（HerdrChat，<https://github.com/cobanov/herdrchat>）、6820441635（Corral）、
  6797263135（Heeler）、6792428012（Drover）、6830550859（Herdr: Agents on the Go）——仅读了商店描述
- 本机 `hc 0.1.22`：`hc --help`、`hc schema`（36 个方法）、`hc keys|put|run|machine|label|read --help`、`hc ls --json` 字段
