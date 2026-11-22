# 01: Composer 基础升级——发送键三态 + 草稿持久化 + 已工作计时 + 链接白名单

**What to build:** 四个独立小改集，把输入区的语义补到「手机遥控」水平。依据与 ZCode 对照见
`../benchmark-zcode.md` Composer 节；spec 决策 1/2/7。

1. **发送键三态**：判定从「working→停止」改为 `working && 草稿空 → 停止；working && 有草稿
   → 发送（=排队）`（现 ChatScreen.kt:216-238 的分支优先级要重排：zcode 围观分支保持最前）。
   两端 harness 自带排队（Claude REPL busy 时 Enter 入队；ZCode inputRouting enqueue），
   **协议零改动**。working+有草稿时占位符切「继续输入将排队…」。ZCode 原式
   `showStopControl = canStop && !hasDraftToSubmit`（ConversationComposer.tsx:1453-1460）。
2. **草稿持久化 + 按会话隔离**：现 `remember { mutableStateOf("") }`（ChatScreen.kt:93）退出
   即丢。改 per-terminal 存储（DataStore 或 ViewModel 层 Map<terminal, draft>，
   `rememberSaveable` 只兜进程内旋转）。本票只修 Android；iOS 同病（ChatScreen.swift:10）
   记在 spec Further Notes 的 iOS 欠账清单，随 iOS 聊天页跟进。
3. **「已工作 Xs」计时**：working 时**占位符替换**显示（「发一句话…」→「已工作 Xs…」，
   2026-11-22 grill 拍板：不加独立行；blocked 时让位给「等待确认中…」与 04 票衔接），
   idle 即隐。计时起点（2026-11-22 补）：从状态事件时间起算，断连重连可续算（参照 ZCode
   chat-loading.tsx:177-202 initialElapsed）——Claude 侧 hc status 事件不带 status_ms（实测），
   起点用该会话 jsonl 末行记录自带 timestamp 近似；ZCode 侧用会话表 updatedAt（03 票 finish
   维度已交付）。**计时锚事实（2026-11-22 探查）**：hc 事件仅 `finished` 带 `finished_ms`，
   status/turn 均无时间戳；protocol 的 `stateSince` 来自 `Terminal.status_ms`（语义=最近一次
   上报时间，非状态迁移时间）不作锚——活连接用 bridge 收到状态迁移的本地时间；断连重连
   用 jsonl 末行 timestamp 近似（票面既有方案确认成立）。
4. **链接白名单**：AiRich 的 Markdown 渲染中，仅 http(s) 链接可点（C.Tint+下划线），其余
   协议（file://、自定义 scheme）渲染为纯文本 span——现 commonmark 默认全可点，自定义协议
   点击在 Android 炸 ActivityNotFound。改法：stringStyle.linkStyle 只配 http(s)；或自定义
   link renderer 判 scheme。
5. **排队标签（grill Round 2 拍板，压 00 票）**：消费 00 票的 `queued` 字段——「消息
   queued && 会话 working」时用户气泡带小标「排队中 · 本轮结束后处理」（Tag 样式），
   working→idle 标签自然消失（消费不重写 jsonl，逐条消费标记不可行，idle=全部消费）。
   zcode 侧排队消息何时进 SQLite 未知，标签先 Claude，zcode 随 zcode/04 实施对齐。

**DESIGN.md 同步**：交互模式表（135-143 行）补「发送键三态」与「已工作计时占位符」两行，
同 commit。

**Blocked by:** 无

**Status:** done（2026-11-22，merge b64d46b；两轴评审 CHANGES_NEEDED→返修后过 @ed34f4d。
机器项全绿；真机项留用户眼验：三态对 busy 会话发一条验证 harness 排队、断连重连计时不
归零、草稿进程重启存活）

- [x] 发送键三态单测/截图：idle 发送 / working+空草稿停止 / working+有草稿发送
  （ComposerTest 5 例钉三态判定；Roborazzi ComposerStatesPreview 四景含 zcode 置灰，
  已眼验；**真机对 Claude busy 会话发一条验 harness 排队留用户**）
- [x] 草稿：退出会话再进文本还在；两个会话草稿互不串；进程重启后仍在（DataStore 档）
  （DraftStoreTest 6 例——per-terminal 隔离/restore/flush 空串删键；VM 装配 DataStore
  + 300ms 去抖 + openChat 前补 flush 旧会话；评审返修拆「内存即时/flush 落盘」）
- [x] 已工作计时：working 起跳、idle 消失；断连重连不归零；截图入档
  （服务端锚=状态迁移本地时钟：HcAgentSource anchors 表 + hc 重建不归零测试 + 冷启
  jsonl 末行兜底 lastRecordTs；手机 workingElapsed 纯函数 + 每秒跳钟；占位符与截图
  同 ComposerStatesPreview；**真机断连重连续算留用户**）
- [x] 链接白名单：含 `file://` 与自定义 scheme 链接的 markdown 消息渲染为不可点纯文本；
  http(s) 照常可点；Roborazzi verify 过（LinksTest 8 例文本层剥链 + SafeMarkdown 内
  LocalUriHandler 白名单兜底；LinkWhitelistPreview 已眼验）
- [x] DESIGN.md 交互模式表两行新增与本实现同 commit；zcode 围观三处 Toast 分支行为不回归
  （「发送键三态」「已工作计时占位符」两行 + 输入栏范式行改引用；zcode 分支优先级
  保持最前，ComposerTest zcodeWorkingAlwaysStop 钉死；Toast 三处未动）

评审记录：Standards 轴 CHANGES_NEEDED（P2 protocol.md stateSince 语义注释过时——已同步；
P3 发送键未裁圆角/去抖窗口丢输入/formatter 循环内建——均已返修）；Spec 轴
CHANGES_NEEDED（P2 Roborazzi 时间差红——基线已重录；P2 swift 全量不稳——5 轮复跑定性
全部可见测试通过、3 轮 swiftpm-testing-helper 收尾 SIGPIPE，同模式在 9226c82 merge-base
已被两名评审员独立复现=预存基建 flake 非本票引入，**建议另立票**；P3 草稿丢尾/首帧串显
——均已返修）。合并冲突解决：vs 线B 票02（同碰 ChatScreen）——AiRich 采 02 两段式，
白名单收口 SafeMarkdown 单点，两侧基线全保留。
