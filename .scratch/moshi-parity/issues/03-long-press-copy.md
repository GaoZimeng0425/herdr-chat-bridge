# 03 长按复制 AI 正文 / 用户气泡

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi Chat View 的长按消息。按住 AI 正文或用户气泡 → 原文进剪贴板，Toast「已复制」（同工具行）。只认长按，不占点击、不画按压底。

## Touches

- `ui/chat/WorkRows.kt`：`Modifier.longPressCopy(text)`
- `ui/ChatScreen.kt`：`AiRich` 包一层
- `ui/chat/UserBubble.kt`：气泡 Surface 挂上
- `DESIGN.md`：`long-press-copy` 条目

## 验收

- 长按一段 AI 回复 / 自己发的气泡 → 「已复制」，粘贴出来是原文（markdown 符号保留）。
- 长按链接、「展开全文」行、工具行不触发（各自先吃到按下）；长按中滑动列表照常滚。
- 样式改动不加测试。
