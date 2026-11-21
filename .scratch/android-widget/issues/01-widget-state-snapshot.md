# 01 WidgetState 快照模块

Status: done（2026-11-20，feature/android-widget；真机 DataStore 落盘留待 03 一并验证）

Widget 数据通路 1（快照落盘）的纯逻辑层，不含任何 widget UI。

## What

`android/app/src/main/kotlin/dev/local/herdrchat/widget/WidgetState.kt`：

1. **视图模型**：`List<Agent>` + bridge 连接状态 → widget 行数据。
   - 排序：复用 `Grouping.kt` 的 `inboxGroups()` 拼接（「需要你」= blocked/error 置顶，blocked 在前；其余 置顶→working→idle→done）。
   - 每行：terminal、title（空则用 where）、where、state（原样保留；白名单外状态不产生行，同 app Inbox）、stateSince。
   - 顶部：bridge 在线标志 + snapshotAt（epoch ms）。
2. **序列化**：视图模型 → JSON 字符串 → DataStore preferences，及反向 round-trip
   （kotlinx-serialization，已有依赖；坏 JSON 反序列化失败返回 null，不抛）。
3. **数据年龄格式化**：纯函数（"刚刚" <1min / "N 分钟前" <60min / "N 小时前"）。
4. **挂点**：AppViewModel 里 agents 快照变化时节流（约 1s）写盘。

## Tests（TDD）

`app/src/test/.../widget/WidgetStateTest.kt`：

- blocked 行置顶，多个 blocked 保持相对顺序。
- title 空回退 where；null state 不产生行（同 app Inbox 白名单分组）。
- 序列化 round-trip；坏 JSON → null 不抛。
- 年龄格式化边界（59s→刚刚、61s→1 分钟前、59 分→、61 分→1 小时前）。

## Out of scope

- widget 渲染（03）、短连接（02）。
- ChatStore / BridgeClient 改动（只读消费）。

## Done when

`testDebugUnitTest` 绿；AppViewModel 挂点后 `adb shell` 里能看到 DataStore 文件更新（03 真机验证时一并看）。
