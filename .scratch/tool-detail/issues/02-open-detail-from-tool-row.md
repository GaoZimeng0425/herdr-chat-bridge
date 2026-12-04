# 02: 点工具行看详情

**What to build:** 会话页里点任何一张已经落盘的工具行，整屏打开这次调用的详情：顶栏（返回 + 工具标签 + 复制），下面按段竖排
「小标题 + 等宽正文」——Bash 的命令与输出、Edit / Write 的改动（加的行、删的行着色）、Read 的文件内容、其它工具的参数与结果；
失败的调用标出「失败」并给完整原因。几万字滑得动，超长处写明省了多少；一键复制整份。返回后会话页还在原来的位置。
原来 210dp 的行内展开删掉；进行中的工具卡点不开；长按行复制不变。

来源：`.scratch/tool-detail/spec.md`「手机（Android）」；2026-12-03 用户拍板「整屏详情页，替换行内展开」。

**Blocked by:** 01

**Touches:** Android 会话页（工具行的点击 → 详情页；详情页本身）；协议 → 模型映射、gRPC 客户端、ViewModel 的取数入口；单栏与 pad 双栏两个宿主；
DESIGN.md（`tool-detail` 新条目、`tool-log` 去掉行内展开）；截图基线。iOS 不跟界面，只保证编译。

**Status:** done（2026-12-03 合并 main；2026-12-04 真机走查通过）

- [x] DESIGN.md 先补 `tool-detail`（详情页）、改 `tool-log`（工具行点 = 打开详情，删「再点某行看输出」与 `md-tool-detail-max`），再实现；
      新增 token 与 `Theme.kt` 同一提交
- [x] 已落盘的工具行带展开箭头，点 = 打开详情并按调用号向 bridge 取；进行中的工具卡不带箭头、点了没反应、不取；长按仍是复制摘要与预览；
      行内展开与它的限高 token 删除
- [x] 详情页整屏：取的时候标准加载态「加载中…」；取到后顶栏（标准件 chat-header）= 返回 + 工具标签（单行省略）+ 右侧复制，标签下一行小字「工具名 · 成功 / 失败 / 没有结果」，
      正文按段竖排（小标题 + 等宽正文，折行不横向滚动）；改动段逐行着色（+ 成功色、- 失败色、`@@` 点缀色），失败段小标题失败色，说明段次级色；
      省略处显示「…（中间省略 N 字）…」
- [x] 失败 = 「拿不到这次调用的详情 · 点按重试」，点按重取，不自动重试；返回键或返回箭头收起；开着时只取一次，关掉再开重取
- [x] 复制：整份详情（每段「标题 + 正文」）进剪贴板，顶栏亮「已复制」（与工具行同一个反馈、同一个时长）
- [x] 长文分块懒加载：一段几万字时不塞进一个文字件
- [x] pad 双栏里同样整屏，返回后会话页的滚动位置不变
- [x] 映射单测（协议 → 模型）；`ChatScreen` 用例：点已落盘的行 → 取 → 显示分段、进行中的卡不取、长按仍复制、失败 → 重试、复制进剪贴板；
      每条做过变异验证
- [x] 截图基线：详情页两态（Bash 输出 / Edit 改动）600 / 840；`ToolLogPreview` 等受工具行改动影响的基线逐张看过后重录
- [x] Android 全量全绿 + `spotlessCheck`；真机走查（2026-12-04 用户验过）：Code Mode 会话里点 Bash / Edit / Read 各一行、实时刚发生的调用点开、复制

## Out of scope

- iOS 界面；桌面小部件；详情里的搜索 / 语法高亮 / 分享；打开另存的完整输出文件。

## Comments

### 实施记录（2026-12-03）

- **入口**：`ToolLogRow` 点 = `onOpen`（进行中的卡 `isLiveTool` → 不给），行尾箭头说明「查看详情」；行内展开、`S.toolDetailMax` 与 DESIGN.md 的
  `md-tool-detail-max` 删除。`ChatScreen` 新增必传参数 `loadToolDetail`（单栏 `MainActivity`、双栏 `MainShell` 接 `vm::toolDetail`；
  预览给 `previewToolDetail`，行尾照常出箭头）。
- **详情页** `ui/chat/ToolDetailPage.kt`：`ToolDetailDialog`（整屏 bg 对话框，同 image-viewer；打开即按调用号取一次，关掉再开重取）+
  `ToolDetailContent`（顶栏 = 标准件 `ChatHeader`，本次给它加了 `trailing` 槽放「已复制」与复制钮；加载态 = 标准件 `LoadingState`；
  失败 = 居中「点按重试」）。正文 `LazyColumn`：每段 = 标题 + 若干块，`detailChunks` 按行切块（每块 ≤ 2000 字），`diffText` 逐行着色，
  `detailText` 拼复制用的纯文本。
- **模型**：`ToolDetail(name, ok, sections)` / `ToolDetailSection(kind, title, text)`——协议里的摘要与省略字数不映射（标题用卡片同一个 `toolLabel`，
  省略说明已在正文里）。
- **DESIGN.md**：新增 `tool-detail` 条目与 `tool-detail-section-gap` / `tool-detail-title-gap` 两个 spacing token（与 `Theme.kt` 同一提交）；
  改 `tool-log`、`md-caption`；总规矩 5 补上详情页里的三处状态色用法。
- **截图基线**：新增 `ToolDetailBashPreview` / `ToolDetailDiffPreview` 600 / 840 四张；`ToolLogPreview` 重录（行尾只剩箭头）。
  `recordRoborazziDebug` 会把 `PhoneTabs*600` 等无关基线重写成像素微差的版本，已逐张对过、还原成 HEAD 的。

### 验证

- `ChatScreenToolDetailTest` 7 条（点行 → 取 → 分段显示、进行中的卡点不开、长按仍复制、失败 → 重试、复制进剪贴板、返回再开重取、长输出分块）、
  `ToolDetailTextTest` 5 条、`ToolDetailMappingTest` 2 条；变异 14 个全杀。
- Android 全量 558 条全绿 + `spotlessCheck`。
- 评审：Standards 轴指出加载态没用 `LoadingState`、顶栏手写了 `ChatHeader`、总规矩 5 没补——已按标准件改。
- 真机走查：2026-12-04 用户报验过、没问题（Pad，装的是 main `d731344` 出的包；手机当天没连）。走查项：Code Mode 会话里点 Bash / Edit / Read 各一行；实时刚发生的调用点开
  （文件没写到时是「点按重试」）；复制；长按行仍复制。
