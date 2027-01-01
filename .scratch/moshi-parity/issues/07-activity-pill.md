# 07 会话页活动 pill

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi 右上角的 activity pill。会话页头部标题右边一颗玻璃胶囊：机器人图形 + 在跑的数（`Agent.tools`：子代理与后台命令），有在跑的事才出。点开面板列这条会话的直接子会话（图标 + 名 + 状态点，点了打开那条）与「另有 N 个后台命令在跑」。

## Touches

- `chat/SessionActivity.kt`：`SessionActivity` / `activityFor`（纯函数，`ActivityTest` 3 条）
- `ui/chat/ActivitySheet.kt`：`ActivityPill` / `ActivitySheet` / `ActivityContent`（+ 截图基线一张）
- `ui/ChatScreen.kt`：`onOpenAgent` 参数、头部 `trailing` 槽放 pill、面板
- `MainActivity.kt` / `ui/MainShell.kt`：`onOpenAgent` 接 `agentRoute` / `onSelect`
- `DESIGN.md`：`activity-pill` / `activity-sheet`、`chat-header` 的 trailing 说明

## 验收

- 空闲会话头部没有 pill；派了子代理 / 跑着后台命令的会话头部有，数字 = bridge 报的在跑的数。
- 点开面板列子会话；点一条 agent 子会话进它的会话页、普通程序进只读终端画面；面板收起。
