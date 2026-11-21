# 03 Glance widget 实装

Status: code-done（2026-11-20，feature/android-widget；APK 已出，真机验证清单见下，待手机连接）
Blocked by: 01, 02

把 01 的快照 + 02 的短连接拼成桌面 widget，真机验证。

## What

1. **依赖**：`libs.versions.toml` 加 `androidx.glance:glance-appwidget:1.1.1`（BOM 外单版本）。
2. **UI**：`widget/StatusWidget.kt` — `GlanceAppWidget` + `GlanceAppWidgetReceiver`，
   manifest 注册 receiver（`APPWIDGET_UPDATE`）+ `res/xml/widget_info.xml`（约 2×3，
   `resizeMode="vertical"`）。渲染按 spec「显示」节：
   - 顶部 bridge 状态点 + 数据年龄（01 的格式化函数）。
   - 每 terminal 一行：状态色点 + title + where 小字；**blocked 行置顶加底色**。
   - 行点击 → deep link；刷新按钮 → 通路 2。
3. **Deep link**：`MainActivity` `launchMode="singleTop"`，intent extra `terminal` →
   onNewIntent/onCreate 读出 → 导航到该 terminal 的 ChatScreen（Navigation Compose）。
4. **刷新 action**：Glance action → expedited `OneTimeWorkRequest`（CoroutineWorker）→
   `fetchAgents()`（02）→ 成功写 WidgetState（01）→ `GlanceAppWidgetManager.updateAll`；
   失败置离线标记（保留旧快照）。网络在 Worker 里跑，不占 broadcast 窗口。
5. **空态**：从没连过 bridge（无快照）→ "打开 app 完成配对"提示，点击打开 app。

## Tests

- deep link 路由参数解析（纯逻辑单测：extra → 目的会话）。
- Glance UI 本身不上单测（compose 测试对 Glance 支持差），靠真机验证。

## 真机验证（Done when）

gradle 带 `JAVA_HOME=/opt/homebrew/opt/openjdk@17` + `ANDROID_HOME=~/Library/Android/sdk`。

1. 装 app、连 bridge、退到后台 → 桌面添加 widget：各 session 状态正确、数据年龄显示。
2. Mac 上把一个 claude 会话置为 blocked（等确认）→ app 前台刷新后 widget 中该行置顶 + state-warn 黄点。
3. 点 blocked 行 → 直达该会话 ChatScreen。
4. 点刷新（手机在 Tailscale）→ 数据年龄变"刚刚"；关 Tailscale 再点 → 离线标记 + 旧数据保留。
5. 从未配对的新装场景 → 空态提示。

## Out of scope

- blocked → 确认卡片直达（步骤⑥ 后的增强，届时只改 deep link 目的地）。
- 多尺寸 / 锁屏 widget。
