# 对标 Moshi：功能与 UI 差异清单与抄录计划

Status: in-progress · 2027-01-01 立项。第一批 01–07（纯 Android）已合 main（ff 到 `80c8629`，真机眼验待用户）。08 / 09 挪到第三批（见「抄录计划」）。

## 用户原话（2027-01-01）

> https://getmoshi.app/ 看下这个应用, 查看功能与 UI 上的不同, 开始全面抄袭

## Moshi 是什么（2027-01-01 查官网 / 文档 / 功能截图）

手机上的 SSH / Mosh 终端 + agent 感知层。闭源、独立团队、iOS / Android / 桌面三端；免费层是完整 SSH 终端，Pro（$14.99/月）解锁 Mosh、Chat View、贴图、diff、浏览器预览。Mac 上跑一个 `moshi-hook` 守护进程装各家 agent 的 hook，事件经 Moshi 服务器中继推送到手机（可开端到端加密）。支持 19 个 agent（Claude Code / Codex / OpenCode / OMP / Cursor / Gemini…），对 Herdr / tmux / Zellij 有深度集成。

与本仓的关系：**同一问题的另一种解法**——Moshi 是「终端 + hook 层」，本仓是「hc 协议 + gRPC bridge」。Moshi 的 Chat View 与本仓会话页是同一类东西。

## 两边对照（✅ 已有 · 🟡 有但形态不同 · ❌ 没有 · ⛔ 不抄）

### 列表 / 看板

| 能力 | Moshi | 本仓 Android | 判定 |
|---|---|---|---|
| 看板分组 | WORKING / DONE / ARCHIVED 三段可折叠带计数 | 需要你 → 置顶 → 回复中 → 空闲 → 完成（折叠） | 🟡 本仓分得更细；缺「已归档」与自动归档规则 |
| 卡片上下文用量 | 左侧 36dp **环 + 剩余百分比数字**，绿 / 黄 / 红 | 底部 3dp **横条**（已用百分比，同分档） | 🟡 形态不同（票 04） |
| 卡片「You: 上一句」 | 标题下一行灰字写你最后发的那句 | 没有（三行：标题 / 空间 · tab / 分支 · 模型 · effort） | ❌ 协议 `Agent` 上没有这个字段（第二批） |
| 卡片 chip 行 | 项目名绿签 · agent 名品牌色 · 相对时间 | 空间头像（身份色）+ agent 小角标 · 相对时间 | ✅ 等价 |
| 会话 / 用量切换 | 顶部分段钮 Agents \| Usages | Inbox 标题行右侧用量小条，点进用量页 | ✅ 等价（本仓入口更轻） |
| 用量页 | 每个账号一张卡，窗口画成环 + 「上次更新」 | 5 小时 / 7 天各一行横条 + 重置时间 | ✅ 等价（本仓只有一个账户） |
| 项目分组 | 按工作目录分组，有待审批的组上浮 | 按空间（Spaces）分组 | ✅ 等价 |
| 自动归档 | 完成后 10 分钟沉到 ARCHIVED；6 小时未动自动归档；滑走归档 | 「完成」组折叠，不自动 | ❌（票 05） |
| 保持屏幕常亮 | Settings → Agents → Keep Screen On | 没有 | ❌（票 01） |
| 长按菜单 | Reply / Mute notifications / Make Chief of Staff · New pane / Rename… / Hand Off… / Move to… · Copy session id / Copy tmux id · Close agent（2026-01-02 按文档截图更正，原先记成 Pin / Git 是错的） | 长按：置顶 / 关闭标签页 | 🟡 缺复制会话 id（纯 Android，便宜）、静音通知（等 09）、重命名 / 新标签页（第二批）；Hand Off / Move to / Chief 是多路复用器与编排层的事，不抄 |
| 搜索 | 搜工作空间 / tab / 会话名 | 搜标题 / 空间 / tab / 目录 | ✅ 等价 |
| 新建 | + 新工作空间 / 新标签页 / **新 worktree** / 选 agent 启动 | + 新建会话（现有空间 / 新空间） | 🟡 缺 worktree、选 agent（第二批） |

### 会话页（Chat View）

| 能力 | Moshi | 本仓 Android | 判定 |
|---|---|---|---|
| AI 正文 | 无气泡、markdown、等宽字体 | 无气泡、markdown、系统字体 | ✅（字体是 DESIGN.md 既定，不抄） |
| 工具卡 | Shell / Patch / Read 等卡，点开展开；**Patch 卡展开直接看红绿 diff** | 工作日志行，点行开整屏详情才看 diff | 🟡 缺内联 diff（票 06） |
| 工具过滤 | Show All / Hide Successful / Hide All / Zen | 全部显示 / 隐藏成功的 / 全部隐藏 / 仅最终回答 | ✅ 等价 |
| 子代理 | 头部下 tab；右上角 **activity pill** 计子代理 / 后台 shell，点开面板 | 单层子会话挂父卡下；卡片有 tools 角标，会话页没有 | 🟡 缺会话页 pill（票 07） |
| 提示行 | Interrupted / Conversation compacted / 耗时 / recap | 已打断 / 已压缩上下文 / API 出错 / 队友消息 / 时间 · 耗时 | ✅ 等价 |
| 跳到底部 | 滚上去时右下浮出圆形 ↓ | 只有自动跟底（TailFollow），没有显式按钮 | ❌（票 02） |
| 审批 | 浮动审批栏 Approve / Deny，点开看全文 | 确认卡盖住输入栏 | ✅ 等价 |
| 提问 | 结构化选项 + 自定义回答 + Recommended 标 | 选择题卡：单选 / 多选 / 填空 / 自由文本 | ✅ 等价 |
| 回退 | 长按某句 → Rewind to here | 没有 | ❌ 需 bridge（第二批） |
| 图片 | 全屏查看器（缩放 / 分享） | 全屏查看器（缩放，无分享） | ✅ |
| 宽表 / 代码块 | 宽表横滚可全屏；代码块部分选择 | 表格窄屏偏挤（DESIGN.md 已知偏差） | 🟡 |
| 指示条 | 右缘刻度轨，点跳、长按滑看卡堆 | 左缘指示条，点跳、按住滑看开头 | ✅ 等价 |
| 长按消息 | 复制 | AI / 用户正文没有长按复制 | ❌（票 03） |
| 内嵌可视化 | Claude / Codex 回 HTML 图表、表格 | 没有 | ⛔ 要装 skill 让 agent 写 HTML，改动面大、收益窄 |
| 行评论 | 代码行 → Yes / No / Explain / Not sure / Custom 引进 composer | 没有 | ❌ 依赖 diff 查看器（第二批） |

### 输入

| 能力 | Moshi | 本仓 Android | 判定 |
|---|---|---|---|
| 贴图 / 文件 | 相机 / 相册 / 文件 / 剪贴板 → SCP 到 Mac → 路径进 prompt；可涂鸦标注 | 只能接收展示，不能发 | ❌ 需协议 + bridge（第二批） |
| 语音 | Parakeet / Whisper / Apple / 云端；chat 模式先审再发 | 没有 | ❌（第三批票 08：Android 系统语音识别，零依赖） |

### 「看它干了什么」

| 能力 | Moshi | 本仓 Android | 判定 |
|---|---|---|---|
| diff 查看器 | Browse / Changes / History / Branches 四 tab；标记已看；行评论 | 只有单个工具调用的 diff | ❌ 需协议 + bridge（第二批） |
| 文件浏览 | 文件树 + 语法高亮 | 没有 | ❌ 需协议 + bridge（第二批） |
| 浏览器预览 | SSH 转发打开 Mac 上的 dev server | 没有 | ⛔ 本仓没有 SSH 通道 |
| Git 操作 | Pull / Push / Fetch / 复制分支名 | 没有 | ❌ 需 bridge（第二批） |

### 系统表面

| 能力 | Moshi | 本仓 Android | 判定 |
|---|---|---|---|
| 通知 | 经 Moshi 服务器推送；锁屏 / 灵动岛 / 手表上直接批 | app 内顶部横幅 + 桌面小部件；**app 退到后台就没有提醒** | ❌（第三批票 09：Android 本地通知，不走外网） |
| 锁屏常驻 | Live Activity 显示当前轮 | 没有 | ⛔ iOS 专属 |
| 手表 | Apple Watch 审批 | 没有 | ⛔ iOS 专属 |
| 深链 | `moshi://herdr?workspace=…&tab=…` | widget 行直达会话 | ✅ 等价 |
| 诊断 | Doctor 页逐项 Ready / Partial / Broken | 只有 hc 连接状态 | 🟡（第二批，可选） |
| 主题 / 字体 / 图标 | 可换主题、字体、app 图标 | 固定纯黑 + 四档字号 | ⛔ 与 DESIGN.md 单点规范冲突，不抄 |

### 底座

| 能力 | Moshi | 本仓 | 判定 |
|---|---|---|---|
| 连接 | SSH / Mosh / ET，多主机，jump host | 扫码配对，Tailscale / 飞连 / 局域网直连 bridge | ⛔ 架构不同，不抄 |
| 终端 | 完整终端模拟器 | 普通程序只读终端画面 | ⛔ 不抄 |
| agent 数 | 19 个 | Claude Code / omp / opencode | ⛔ 每加一家要写词典 + 探头，另立票 |
| 推送中继 | 经 Moshi 服务器 | 没有、不加 | ⛔ 不加外网中继 |
| 手势绑定 / 快捷键 / D-pad | 终端手势可绑 | 没有 | ⛔ 没有终端 |

## UI 盘点补漏（2026-01-02）

第一批立 spec 时只对着官网功能截图做了功能级对照，没有逐屏看。2026-01-02 把公开材料里的界面全看了一遍：App Store 8 张 iPhone + 6 张 iPad、Google Play 8 张 Android（和 iOS 是同一套设计）、文档截图 8 张（Inbox / Spaces / 长按菜单 / Chat View / Chief / 侧栏 / 主机页 / 设置 › Voice / 用量 sheet）、以及 `agents-usages`、`chat-view`、`chat-view-claude-code` 三页正文。下面是原表漏掉或记错的。

### 漏掉的（按值不值得抄排）

| 能力 | Moshi 的做法 | 本仓 | 判定 |
|---|---|---|---|
| 列表行里直接批 | 待审批的行下面就是「Run it + 命令」和 ✕ / ✓ 两个圆钮，不点进会话就能答 | 要点进会话页才有确认卡 | ❌ 要协议给 `Agent` 加待审批摘要（命令 / 问题 + 选项），第二批 |
| 评论选中的文字 | 选中回复里一段 → Comment → Yes / No / Explain to me / Not sure / Custom → 引用作为 chip 进输入框，可改可发（Android 是底部卡片） | 没有；原表只写了 diff 行评论 | ❌ 纯 Android，便宜 |
| 每条回复下一行显式「Copy」 | AI 消息底下常驻一行「Copy」（Chief 页还有朗读 / 分享） | 只有长按（票 03） | ❌ 纯 Android，很便宜 |
| 任务清单卡 | TodoWrite 每批改动显示当时整张清单：勾选框 + 删除线 | `todo-write` 归 `ToolKind.Plan`，画成一行工具行 | ❌ 纯 Android（投影层已认得这种行） |
| 筛选与分组 | 搜索框旁 Filter（按 agent / 主机 / 项目）+ 一键 chips；Group by 状态 / 主机 / 项目；「显示已归档」开关；左滑归档 | 只有搜索 | ❌ 纯 Android：按空间 / agent 筛选、空闲组可折叠；左滑归档要先有「用户归档」状态 |
| 复制会话 id | 长按菜单里一项 | 没有 | ❌ 纯 Android，很便宜 |
| 下一句建议 | Claude Code 猜的下一句显示在输入框上方，点一下填入不发送（4.8.4 新增，靠 moshi-hook 装的小插件） | 没有 | ❌ 要 Mods 读 Claude 的建议 → 协议 + Mods，第二批 |
| 用量 Cost 页 | 每个账号每天按模型分色的 token 费用柱状图，7d / 30d，美元 / token 切换 | 用量页只有 5h / 7d 两条 | ❌ 要 bridge 汇总 transcript 里的 usage，第二批 |
| 活动面板细节 | Running 在前，结束的折进「Finished (N)」；点 agent 读它自己的对话（只读，Back to main）；点 shell 看输出尾部、可 Stop；「Show in chat」滚到发起它的卡；退出码显示 | 票 07 做的是轻量版：列子会话 + 「另有 N 个后台命令在跑」 | 🟡 面板的折叠与「Show in chat」纯 Android 可补；shell 输出 / Stop 要协议 |
| 空间卡计数 | 空间卡带分支名 + 「shell 数 · 待批数 · 进行数」，展开看 agent 行；主机分组头；「N 个空闲空间」折叠 | Spaces 一列空间行 | 🟡 纯 Android |
| 用量小部件 | 桌面 widget：环 + 「88% used」+ 重置时间；会话状态 widget | 有状态小部件，没有用量 widget | 🟡 纯 Android |
| 通知的细项 | 通知里直接回复；静音某个 agent；Mac 解锁时不推 | 没有（等 09） | 并入票 09 的范围：静音单个会话、Mac 在用时不打扰 |
| 分组头计数 / 头部带分支 | 分组头右侧写「2 need you」「3」；Chat View 头部「项目 · 模型 · 上下文% · 分支」 | 分组头无计数；会话页头部没分支 | 🟡 小件 |

### 公开材料里没有、还是没看到的

diff 查看器的界面（文档页没有图）、文件浏览器、贴图 / 涂鸦标注、通知横幅、设置页里 Voice / 主题 / 许可以外的各页、首次配对（Easy Pair）、Chief 的完整流程。要看只能装 app，而 Chat View / diff / 贴图这些是 Pro（$14.99/月）才解锁。

## 抄录计划

### 第一批：纯 Android、协议数据已有（本 worktree）

| 票 | 做什么 | Moshi 的做法 | 数据来源 |
|---|---|---|---|
| 01 | 设置页加「保持屏幕常亮」开关；开着时列表页 / 会话页 `keepScreenOn` | Keep Screen On | 无 |
| 02 | 会话页不在底部时右下浮出圆形「跳到底部」钮，点回底并恢复跟底 | Jump-to-bottom control | 列表滚动状态 |
| 03 | AI 正文 / 用户气泡长按 → 复制纯文本（含「已复制」反馈） | Copy | 块文本 |
| 04 | 会话卡左侧加上下文**环 + 剩余百分比**（与底部横条同一分档），底部横条撤掉 | Context ring | `Agent.context_used_tokens / context_window_tokens` |
| 05 | Inbox「完成」组拆成「完成」（10 分钟内）与「已归档」（更早，折叠带计数） | Active / Archived + decay rules | `Agent.state / state_since` |
| 06 | Edit / Write 类工具行展开时内联显示红绿 diff（限高内滚，超出点开详情） | Patch card mini diff | `ToolDetailProjected` 的 DIFF 段 |
| 07 | 会话页头部右上角活动 pill「N 个在跑」，点开列子会话 / 后台事 | Activity pill | `Agent.tools / parent` |

第一批到此为止（工单 `issues/01–07`，2026-01-01 做完）：下面两张也是纯 Android、协议不用动，但要新开基础设施
（麦克风权限与识别结果生命周期；前台服务或 WorkManager + 通知渠道 + 后台判定），各自是一块独立的活，另开工单再排。

### 第三批：纯 Android、要新基础设施（另开工单，未排期）

| 票 | 做什么 | Moshi 的做法 | 数据来源 |
|---|---|---|---|
| 08 | 输入栏加麦克风钮，Android 系统语音识别 → 填进草稿 | Voice-to-terminal | 系统 `SpeechRecognizer` |
| 09 | app 在后台时「需要你 / 出错 / 完成」发本地通知，通知上直接「批准 / 拒绝」 | Push approvals | Watch 流（前台服务或 WorkManager） |

### 第二批：要改协议 + bridge（另开 worktree，三端同 commit）

- `Agent.last_prompt`：卡片「You: 上一句」。
- `UploadAttachment` RPC + bridge 写 Mac 临时文件：贴图 / 贴文件（相册 / 相机 / 文件 / 剪贴板，涂鸦标注）。
- `GitStatus / GitLog / GitBranches / ReadFile` RPC + bridge 跑 git：diff 查看器四 tab、文件浏览、行评论引进 composer。
- 会话重命名（看 hc `terminal.label` 能否改 title）、新标签页、Git 操作（Pull / Push / Fetch）。
- Rewind to here（bridge 发 `/rewind`，要核对 Claude Code 版本）。
- Doctor 诊断页（可选）。

### 不抄（理由见上表 ⛔）

SSH / Mosh 终端与多主机、外网推送中继、Live Activity / Apple Watch / Siri / CarPlay（iOS 专属，当前范围只做 Android）、浏览器预览（无 SSH 通道）、内嵌 HTML 可视化、主题 / 字体 / 图标定制与浅色模式（与 DESIGN.md 单点规范冲突）、手势绑定与 D-pad（没有终端）。

## 验收

- 第一批每票：行为逻辑（归档规则、diff 行分色、pill 计数）有纯函数 + 测试；样式改动不加测试（2026-12-04 拍板）；新标准件进 DESIGN.md，token 与 `Theme.kt` 同 commit；截图基线只重录受影响的张。
- 整块做完一次两轴 `/code-review`，合回 main，推送，APK 出包装机。
