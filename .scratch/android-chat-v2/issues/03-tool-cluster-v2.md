# 03: 工具簇 v2——resultPreview 消费 + 失败态错误视图 + 组头双态

**What to build:** 工具簇信息量升级，数据全部已在协议里（bridge `summarize.ts` 已产出
resultPreview 前 500 字符，Android 未消费），纯 UI 票。对照 `../benchmark-zcode.md` 工具卡片节。

1. **resultPreview 消费**：ToolCluster 展开态每工具行 name+summary 之下，有结果时加
   预览区（resultPreview 已是 500 字截断+省略号，直接展示；等宽小字号、Surf 底、限高
   内部滚动——ZCode 用 CSS max-h 限高不二次截断，ToolCallBody.tsx:109）。失败（result.ok
   ==false）时预览区就是错误视图：错误文本+长按可复制（不摊参数 JSON，ZCode
   toolDisplay.ts:322-331 失败态收敛原则）。
2. **组头双态**（ToolCluster 折叠行，ChatScreen.kt:306-341）：
   - 运行中（簇内有未回结果工具）：摘要行显示**当前正在跑的工具摘要**（最新一个
     pending/running 工具的 `tool.summary` 单行省略）+ 既有 11dp 转圈保留；
   - 全部闭合：换**动词化统计**「浏览 N · 执行 M · 修改 K」（Read/Glob/Grep→浏览、Bash→
     执行、Edit/Write/NotebookEdit→修改，其余不计入；全都不认识时兜底「工具 ×N」）。
     替代现「Bash ×3 · Read ×1」计数式（Segments.kt:41-44 改造，纯函数带单测——沿用
     displayBlocks 的测试先例）。
3. **成功态瘦身**：全部成功时展开行不显示冗余状态词（✓ 保留）；只有失败行有可辨错误态。

**注意**：簇折叠/展开交互与 18dp token 不动；本票不碰 ConfirmPanel。组头「当前工具」摘要的
实时性**接受两源精度差**（2026-11-22 grill 拍板：Claude jsonl 块级实时 vs ZCode 2s 轮询回填，
差 2-4s 用户无感，不为此加机制——DESIGN.md「两来源同判」先例）。**两源兼容（2026-11-22
补）**：resultPreview 500 字目前仅 Claude 侧（bridge summarize 产）——ZcodeView 工具部件若
未产出同款 preview，二选一：ZcodeView 补产（对齐 Part.Tool 形状）或 UI 对 zcode 会话优雅
降级不显示预览区（「无预览不出现空区」验收项兜底）；动词映射按 Claude 工具名
（Read/Glob/Grep→浏览、Bash→执行、Edit/Write/NotebookEdit→修改），ZCode 工具名不同走
「工具 ×N」兜底，勿为单一来源硬编码全表。

**Blocked by:** 无（与 01/02 可并行）

**Status:** done（2026-11-22，merge 35d93a9；两轴评审 Standards 返修后过 + Spec「忠实实现可过」@3186d67）

- [x] 展开态：Bash 工具行下见命令结果预览（500 字+…）；失败行见错误文本可复制；截图入档
  （ToolClusterPreview.png：成功/失败/无预览三形态；失败长按复制 Toast 反馈）
- [x] 组头：运行中显示当前工具摘要（随工具推进变化）；闭合后显示「浏览 N · 执行 M ·
  修改 K」；动词映射单测（含不认识的工具名兜底）
  （headline() 双态 6 单测；运行态截图 ToolClusterRunningPreview.png）
- [x] 纯函数改造走测试先行（Segments.kt 变更红绿）；Roborazzi verify 流水过
- [x] 无结果预览的工具（如纯确认类）不出现空预览区（isNotBlank 哨兵 + WebSearch 用例）
- 机器项全绿（spotless + testDebugUnitTest 含 verify）；真机眼验项（预览区手感/复制反馈/
  组头随工具推进变化）留用户装机后看
- 两源兼容：ZcodeView 已产同款 500 字 preview（并行会话先行落地），UI 侧仅空白兜底，
  未动 Swift 侧
