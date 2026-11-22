# android-chat-v2 — 聊天页对标 ZCode 升级（composer / markdown / 工具卡片 / 策略）

> 2026-11-22 拍板。对标源码：ZCode 开源仓 `~/Documents/Learn/macos/ZCode`（官方 web 远控与
> Desktop 共享同一套 UI，其手机适配清单即现成的最佳实践）。调研要点蒸馏在
> `benchmark-zcode.md`（含 file:line，实施时直接查原码）。

## 一句话

以 ZCode composer/渲染/策略为蓝本，把我们聊天页的输入语义、流式渲染、工具簇信息量、
确认面板形态四块补到「手机遥控」该有的水平；协议（WS/gRPC 帧）**零新增**——数据都已在
协议里或由 harness 自带语义承担。

## 决策清单（本会话拍板）

1. **发送键三态**（idle=发送 / working+空草稿=停止 / working+有草稿=发送=排队）：两端
   harness 自带排队（Claude REPL busy 时 Enter 入队；ZCode inputRouting enqueue），
   我们只改 UI 判定 `showStop = working && 草稿空`（ZCode 原式
   `ConversationComposer.tsx:1453` `canStop && !hasDraftToSubmit`）。
2. **「已工作 Xs」放 composer 占位符**，不放头部——绕开 2026-11-21「移除聊天页头部
   状态行」拍板；ZCode 同款（ConversationComposer.tsx:2125-2143 占位符联动计时）。
3. **流式态/完成态分离渲染（grill 后升级为两段式）**：流式中的消息按块拆——已闭合块
   memoized Markdown、仅末块纯文本；完成边沿整条收口切完整渲染。解决每 delta 全量重解析
   + 未闭合围栏闪烁。依据：ZCode streaming-markdown-reveal.md「文本从第一帧就是完整的」+
   流式关高亮（message.tsx:2202）。
4. **ConfirmPanel 从「替换输入栏」改「停靠输入栏上方」**：ZCode 注释明确「必须与输入框
   共享 bottom dock，外层渲染挤占下半屏」（SessionPane.tsx:6534-6551）；iOS 现状已是
   叠加式，Android 对齐。**此条修订 DESIGN.md:135-143 交互模式表，随票同 commit。**
5. **工具簇组头双态**：运行中=当前工具摘要；闭合后=动词化统计（「浏览 3 · 执行 2 ·
   改 1」），替代现「Bash ×3 · Read ×1」计数式（ZCode ConsecutiveSummaryGroup +
   QueuedSummaryContent，ToolSummaryRow.tsx:261-387）。
6. **失败态收敛纯错误视图**（错误摘要+可复制，不摊参数 JSON；ZCode toolDisplay.ts:322-331）。
7. **链接白名单**：仅 http(s) 可点 tint，其余协议渲染为纯文本 span（ZCode a renderer
   2127-2134；自定义协议链接在 Android 点了会炸）。
8. **grill Round 1 补充拍板（2026-11-22，用户「继续」= 六项推荐全按拍板）**：流式两段式
   （升级决策 3）；「已工作」占位符替换不加独立行（blocked 让位等待确认文案）；blocked
   输入框可编辑不可发；两线并行实施；iOS 欠账维持不立票；工具簇组头接受两源精度差。
   ZCode 2s 轮询是结构性的——app-server 订阅接口（session/subscribe）对账号模型
   fail-closed、Desktop 内嵌宿主不外露、云 relay=官方远控与本地直连前提冲突，SQLite 跨
   进程无行级推送；若将来要降延迟，第一招=fs 盯 -wal 文件变化唤醒混合拍（块级粒度下暂
   不值得加机制）。
9. **排队呈现=透传标记（2026-11-22 grill Round 2 拍板，选 B）**：jsonl `promptSource:
   "queued"` 发出即落盘、消费不重写（探查实锤，390 文件 3 例铁证）→ proto 消息加
   optional `queued` bool，手机端「queued && working」显示「排队中」小标、idle 自然消失。
   「协议零新增」仅此一处破例（additive 可选字段）；数据链拆 **00 前哨票**（Normalize
   透传 + 两端生成码同 commit，旧 TS 层不动），01 票消费。zcode 排队可见性随 zcode/04。
   随项落定 GLOSSARY「排队（Queued Input）」词条。
10. **信息量补齐三件 + 间距统一（2026-11-22 真机眼验后拍板）**：thinking 折叠卡
   （两源数据实锤——ZCode reasoning part 本会话 142 条 / Claude jsonl thinking
   block，归一化层「跳过」的历史拍板就此作废，proto Part 加 reasoning 类型，
   「协议零新增」第二/三处 additive 破例）+ MCP 标识（判据=tool part
   `metadata.providerExecuted`，内置工具无此标记——DB 实锤；ZCode Desktop 的
   "MCP server" 标签对应物）+ turn 耗时小签（ts 已在协议，客户端算 user→末
   assistant 差，**零协议改动**）。块间距统一：现 0/6/12/18/24dp 五档不一致 +
   User↔AI 不对称（0 vs 18dp）实锤，收编列表层统一净距（约 10dp，票 05 内做）。

## 工单

| 票 | 内容 | 依赖 |
|---|---|---|
| 00-protocol-queued-flag | proto 消息加 optional `queued`（jsonl promptSource 透传） | 无 |
| 01-composer-basics | 发送键三态 + 草稿持久化/会话隔离 + 已工作计时 + 链接白名单 + 排队标签 | 无（标签子项压 00） |
| 02-markdown-streaming | 流式两段式 + 未闭合围栏 + 错误边界 | 无 |
| 03-tool-cluster-v2 | resultPreview 消费 + 失败态错误视图 + 组头双态 | 无 |
| 04-confirm-panel-dock | ConfirmPanel 停靠式改造 + DESIGN.md 修订 | 无 |
| 05-thinking-card | proto Part 加 reasoning + 两源产出 + 折叠卡 UI + 块间距统一 | 无（动 ZcodeView/Normalize 前查 zcode 并行会话状态） |
| 06-mcp-badge | proto ToolCall 加 provider_executed + ZcodeView 产标 + MCP 小签 | 可与 05 并行（proto 改动建议合 commit 铺） |
| 07-turn-duration | turn 耗时小签（纯客户端 ts 计算） | 无 |

**两线并行（grill 拍板）**：线 A = 00→01→04（协议前哨→底部输入区，串行）；线 B = 03→02
（消息渲染链 Segments/displayBlocks，串行）；两线区域不相交。

## Further Notes（不建票的记入项）

- **记入 zcode-agent/03、04**：ZCode 源多端在线时注意「非 owner 端过滤」——多端流所有权
  （ZCode 文档 single-owner-stream-rendering.md：非 owner 端只显示「另一台设备正在发送…」），
  读路径 SQLite 全量无此问题，写路径多设备场景要防重复尾块。Claude jsonl 源是权威全量，无此问题。
- **记入 zcode-agent/05**：yolo 切换警示图标 + 二次确认弹窗（ZCode useYoloModeConfirmation
  + ShieldAlert 图标语义）；权限确认卡预览复用工具卡渲染器（PermissionDialog.tsx:862-875
  「权限卡和聊天区工具卡长得一样，只多选项」）——⑥ promptParser 出结构化数据后同款。
- **iOS 范式欠账**（不建票，iOS 聊天页跟进时照此清单）：iOS 现状 working 期间发送键仍可发、
  打断是独立按钮、草稿不持久、无 markdown 渲染、无工具簇——至少 send→stop 三态与草稿
  两项要与 Android 对齐（票 01 的 iOS 对照位：ChatScreen.swift:10、104-144）；markdown/簇
  随 iOS 聊天页后续票补。android-pad 是 Android 票，不含 iOS 项（原稿误挂，已收回）。
- **远期蓝图（不立项）**：附件预传事务（ready 门禁+adopt+撤回不重传，ZCode
  useComposerAttachments）、队列面板（逐项编辑/删除/立即发送/拖排）、服务端字段级截断+
  refId 按需补拉（ZCode snapshot-byte-budget.md 200KB 预算）、流式打字机透明度动画
  （streaming-markdown-reveal.md）。实施时 benchmark-zcode.md 有全部入口。
- 我们领先项别丢：**跨消息工具合簇**（ZCode 只是「连续段」聚合，我们真跨消息）、
  SourceBadge 双源标识、发送变停止范式（已对齐 ZCode）。
