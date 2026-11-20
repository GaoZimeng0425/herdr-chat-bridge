# Android 桌面小部件 — session 状态一览

> 2026-11-20 用户拍板。核心诉求：**哪个 session 在等待（blocked），桌面上一眼可见**。

## 目标

手机桌面 widget 一览所有 Claude session 状态：bridge 在线与否、每 terminal 一行状态，
blocked 的置顶高亮，点击直达对应会话。

## 非目标

- widget 内聊天 / 文本输入（RemoteViews 输入受限，API 31+ 且 Glance 支持不完整）。
- push 实时推送（不做 FCM，Tailscale 直连架构不变）。
- blocked → 确认卡片直达（依赖步骤⑥ promptParser；首期点击只跳到会话，⑥ 完成后增强）。
- WorkManager 周期轮询（点击刷新已够用，后续按需再加）。

## 状态语义

hc 的 `Agent.state` 字符串，与 `chat/Grouping.kt` 状态分组共用同一套判定：

| state | 含义 | widget 呈现 |
|---|---|---|
| `blocked` / `error` | **在等人（确认/输入）** | 「需要你」置顶，state-warn 色点（与 app `stateColor()` 同映射） |
| `working` | 跑着 | tint 色点 |
| `idle` / `done` | 空闲 / 刚跑完 | state-ok 色点 |
| null / 未知 | 与 app Inbox 同：白名单外不产生行（stateColor 的 else 灰仅是渲染层防御） | — |

色值一律走 `Theme.kt` 的 `C`（DESIGN.md 单点；widget 用 `ColorProvider(C.xxx)` 消费，不复制 hex）。
分组语义复用 `Grouping.kt`（「需要你」= blocked/error，blocked 在前）。

## 架构：数据通路

widget 不是常驻进程，用不了 `BridgeClient` 的长连接 + 重连模型。三层：

1. **快照落盘（主通路）**：app 前台时把 agents 快照 + 时间戳写 DataStore（kotlinx JSON），
   widget 渲染"最后已知状态 + 数据年龄"。
2. **点击短连接刷新**：widget 刷新按钮 → expedited `OneTimeWorkRequest` → 一次性 WS
   （connect → auth → agents.list → 收齐 → close）→ 更新 DataStore → `updateAll`。
   网络在 Worker 里跑，不占 Glance action 的 broadcast 窗口（防 ANR）。
3. ~~WorkManager 周期兜底~~：暂不做（非目标）。

`BridgeClient` 本体不动，短连接只复用 `Frame.kt` 的编解码，不共享连接状态。

## 显示

- 顶部：bridge 连接状态点（在线/离线）+ 数据年龄（"刚刚 / N 分钟前 / N 小时前"）。
- 主体：每 terminal 一行——title（空则 where）+ where 小字 + 状态色点/角标；
  **「需要你」（blocked/error）置顶**，其余按现有顺序（pinned 优先）。
- 交互：点行 → deep link 打开 app 定位该 terminal 的 ChatScreen；点刷新 → 通路 2。
- 尺寸：先做一种（约 2×3），`resizeMode = vertical`。

## 依赖与限制

- 现有：`Frame.kt` 序列化、DataStore preferences、okhttp。
- 新增：`androidx.glance:glance-appwidget`（1.1.x；Kotlin 2.1 / compileSdk 35 / minSdk 29 均满足）。
- 手机不在 Tailscale 网时短连接失败 → widget 显示缓存 + 离线标记（与 app 本身同一限制，非新增）。

## 工单

- [01 WidgetState 快照模块](issues/01-widget-state-snapshot.md)（纯逻辑 + 测试）
- [02 一次性 bridge 客户端](issues/02-oneshot-bridge-client.md)（测试）
- [03 Glance widget 实装](issues/03-glance-widget.md)（真机验证）— blocked by 01, 02
