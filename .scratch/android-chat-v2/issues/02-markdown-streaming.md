# 02: Markdown 流式/完成态分离渲染 + 错误边界

**What to build:** 解决两个实锤问题：①流式期间每 delta 全量重解析整段 markdown
（ChatScreen.kt:95 `remember(snapshot.messages) { displayBlocks(...) }` + Rich 块全量
Markdown() 重解析，长回复性能面）；②未闭合 ``` 围栏在流式中反复开合闪烁。
方案=学 ZCode 的「流式期间降级、完成态升级」（`../benchmark-zcode.md` Markdown 节）：

- **流式态=两段式（2026-11-22 grill 拍板，替代原「整段纯文本」方案）**：流式中的消息按块
  拆——**已闭合块各自 Markdown 渲染且 memoized（每块只解析一次）**，仅**末块**纯文本
  （secondary 色、同字号行高，代码围栏等宽原样、不做块级样式）——保住已成形段落的排版
  （加粗/列表/表格不裸露语法符号），性能面=增量块数而非全消息重解析。与「AI 无气泡
  secondary 文本流」设计契合；StreamingCursor 照旧尾随。
- **完成边沿**：state working→idle/done 的那次 update，末块收口、整条切完整 AiRich 渲染
  （一次性解析+布局，此后不再变）。
- **自动滚动**：现 lastSig 用 text.length 触发（等长更新不触发）——分离后流式态触发条件
  改为「行数或末行长度」，纯文本态测量便宜。
- **错误边界**：单条 Markdown 解析崩溃降级纯文本渲染（ZCode MessageResponseMarkdownBoundary
  同思想，message.tsx:723-763），不炸整个 LazyColumn。compose-richtext 无内建边界，在
  displayBlocks→Rich 组合处包降级（try/catch 解析或 fallback composable）。
- **历史消息**（chat.history 前插的、打开会话首屏的）一律直接完成态渲染，不走流式分支。

**注意**：本票不动 DESIGN.md 的 md 排版刻度（31-36 行）——完成态渲染与现状同源，只是
流式期间不再让未成形 markdown 进 AiRich。

**Blocked by:** 无（与 01 可并行；都碰 ChatScreen.kt 但区域不同）

**Status:** done（2026-11-22，merge 3aaa310；两轴评审 Standards 无硬违规 + Spec 主体忠实，返修 @148df3a）

- [x] 长回复（>2000 字含代码块）流式期间无卡顿劣化（对比现状帧率或 Macrobenchmark 粗测）
  ——架构面已消「每 delta 全量重解析」：未变块 key() 整体 skip、重组成本=增量块数；
  帧率粗测留真机眼验（本机无 Macrobenchmark 模块）
- [x] 流式中未闭合 ``` 不再整块开合闪烁（Roborazzi 序列截图对比）
  ——AiRichStreamingT1（未闭合围栏等宽原样）/ T2（闭合码块+正文尾）序列基线入档
- [x] 两段式：流式期间已闭合块 markdown 正常渲染（加粗/列表/成形表格不裸露 `**` 与管道符），仅末块纯文本（Roborazzi 序列截图对比）
- [x] 完成边沿一次性切换无跳动（流式态与完成态字号/行高一致，视觉无突驳）
  ——两态同源 14.5sp/23sp（ProvideTextStyle），瞬态与完成态刻度一致
- [x] 构造一条含非法 markdown 的消息（如未闭合表格/深层嵌套），列表不崩、该条降级纯文本
  ——markdownSafe：同渲染路径三扩展预跑解析 catch Throwable + 迭代 AST 深度≤500
  防渲染递归爆栈；2 万层引用嵌套降级 false 单测锁定
- [x] 打开历史会话首屏直接完成态渲染；流式光标只在末条 working 时出现（回归）
- 真机眼验项：长回复帧率手感、完成边沿视觉、OpenCode 等宽瞬态观感（机器基线已锁像素）
