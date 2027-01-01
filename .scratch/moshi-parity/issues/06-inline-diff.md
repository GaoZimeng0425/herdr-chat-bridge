# 06 改动类工具行内联看 diff

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi 的 Patch 卡展开红绿块。Edit / Write / apply-patch 这类改动工具的行，点一下在行下展开这次调用的改动段（红绿 diff，限高内滚），再点收起；不再从行上直接跳整屏详情页，详情页从内联块末尾的「完整详情 ›」进。其它工具行为不变。

## Touches

- `chat/ToolPresentation.kt`：`showsInlineDiff` / `inlineDiffSections`
- `ui/chat/WorkRows.kt`：`ToolLogGroup` / `ToolLogRow` 加 `loadDetail`；`InlineDiff`
- `ui/ChatScreen.kt`：把 `loadToolDetail` 接进 `ToolLogGroup`
- `DESIGN.md`：`inline-diff` 条目、`tool-log` 补一句

## 验收

- 测试（`ToolPresentationTest` 新增 2 条）：只有改动类且已落盘的卡开内联；只取 Diff 段、按先后。
- 点一条 Edit 行 → 行下出红绿 diff；点 Bash / Read 行照旧开详情页；进行中的卡点不开。
- 拿不到详情时「点按重试」；没有改动段时只剩「完整详情 ›」。
