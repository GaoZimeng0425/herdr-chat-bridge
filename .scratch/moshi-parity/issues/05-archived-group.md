# 05 Inbox「完成」拆成「完成」与「已归档」

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi 的 Active / Archived decay：完成的会话完成至今超过 10 分钟**且已读**就沉进「已归档」组（最后一组，默认收起、标题行带条数与箭头、点开才放卡片）。没看过的完成留在「完成」；stateSince 取不到（旧 bridge）不归档。归档只是列表收起，不关会话、不改标签。

## Touches

- `chat/Grouping.kt`：`isArchived` / `DONE_ARCHIVE_AFTER_MS` / `ARCHIVED_GROUP`；`inboxGroups(agents, nowMs)`
- `chat/SessionCardModel.kt`：`SessionCardGroup.collapsible`；`inboxSessionGroups` / `spaceSessionGroups` 带 `nowMs`
- `ui/InboxScreen.kt`：`CollapsibleGroupHeader`、`rememberExpandedGroups`、`sessionCardItems` 收起时不放卡片
- `ui/SpacesScreen.kt`：空间内页同样接上
- `DESIGN.md`：Inbox 分组序、`collapsible-group-header`

## 验收

- 测试（`GroupingTest` 新增 4 条）：10 分钟内留完成、超过且已读归档、未读留着、stateSince=0 不归档、已归档在最后且最近完成在前、可折叠标记。
- Inbox 上「已归档 N」默认收起，点开列出卡片；空间内页同样。
- widget 行的顺序不受影响（归档组排在最后）。
