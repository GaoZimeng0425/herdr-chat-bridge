# 01 设置页「保持屏幕常亮」

Status: ready-for-human · 代码在 `feature/moshi-parity`（第一批一起合）

## 做什么

对标 Moshi 的 Settings → Agents → Keep Screen On。设置页新增「屏幕」分组，一行开关「保持屏幕常亮」；开着时配对后的整棵树挂 `Modifier.keepScreenOn()`，列表页与会话页都不熄屏。引导 / 扫码期间不挂。

## Touches

- `BridgePrefs.kt`：`keepScreenOnKey`
- `ui/AppViewModel.kt`：`Snapshot.keepScreenOn`、`setKeepScreenOn`
- `ui/SettingsScreen.kt`：「屏幕」分组 + 开关行
- `ui/MainShell.kt`：两处 `SettingsScreen` 接线
- `MainActivity.kt`：根 Box `.keepScreenOn()`
- `DESIGN.md`：交互模式「保持屏幕常亮」

## 验收

- 设置页能看到开关，点一下「关 → 开」出现 tint 对勾，杀进程重开仍是开。
- 开着时手机停在 Inbox 或会话页超过系统熄屏时间不锁屏；切到别的 app 照常。
- 样式改动，不加测试（2026-12-04 拍板）；截图基线里设置页那张重录。
