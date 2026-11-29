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
- [04 2×1 紧凑尺寸](issues/04-compact-2x1.md)（2026-11-28）
- [05 刷新 Worker 撞 bridge DataStore](issues/05-worker-datastore-collision.md)（2026-11-28，04 真机核对时发现）

## 真机返修与重设计（2026-11-21，用户逐条拍板）

首批真机验证暴露 5 处 + 1 次重设计，全部落 widget 分支：

1. 真机返修：「打开 app 完成配对」文案误导（快照 null≠未配对）；空态整幅可点（h-100%，修为仅空态文案行可点开 app）；按压蓝色块（app 主题 Light 的 colorControlHighlight → receiver 挂暗主题）；添加后不自动拉取（onEnabled enqueue）；前台写快照不触发重绘（补 push）。
2. **实时性分层**（用户问「怎么实时」）：app 存活 = WS 推送秒级（前台写快照→push）+ 15min 周期兜底（PeriodicWork，仅 widget 存在时排）+ 手点刷新；FCM 维持排除。前台写加守护：连不上且本地无 agent 时不冲掉最后已知好数据（对齐 Worker 失败路径语义）。
3. **重设计（4×2 · 方案 A「同构 Inbox」· 无组头）**：原型三方案见 `prototype/widget-mockup.html`，用户选 A 并去掉「需要你」类组头（色点+排序即分组）、不要 4×1。**Glance 行内元素做不了圆角 → 渲染层换经典 RemoteViews**（行卡=shape drawable 16dp 圆角、色值镜像 DESIGN.md token、Glance 依赖整体摘除）；未展示行折叠为底部计数摘要。
4. **顶栏三态**：未连接（无快照）/ 离线（有历史数据拉取失败，数据保留+真实年龄）/ 在线（绿点+年龄）；0 agent 在线=「全部安好」。
5. 遗留验证：blocked 黄点置顶未真机过（断网），映射一行事风险低；4×1 不做。

6. 评审二轮修复（2026-11-21 晚）：行卡按压=bounded ripple+圆角 mask（总规矩 7，弃主题方案——remote views 由 launcher 按宿主主题 inflate，receiver 主题管不到）；root 补 45% 黑 16dp 容器（方案 A 原型 .wg.wash）；onDisabled 取消周期；dotOf 未知态→灰对齐 stateColor；where/summary 字号对齐 typography 表（12sp secondary / 11.5sp tertiary）；RowIds 收编四 when；goAsync 协程 runCatching；红测试断言随天分支更新。

## 2×1 紧凑档（2026-11-28 用户拍板，[04 票](issues/04-compact-2x1.md)）

4×2 之外再加一档 2×1（2026-11-21 否的是 4×1，不冲突）。独立 provider「Herdr 状态（小）」，
竖向可缩放同 4×2；与 4×2 **同构**——顶栏 + 行卡 + 折叠计数行，点行直达/刷新/空态三态同源，
数据通路零改动。尺寸单点登记在 `WidgetSize`（receiver + launcher 没报高度时的默认行预算：
4×2 = 4、2×1 = 1）。窄幅下年龄/计数行靠省略号收尾。

**行预算跟格子高度走**（04 票实施中由「按尺寸写死行数」改掉）：两种尺寸共用一份布局；固定
「一行 + 计数」的自然高度约 116dp，手机一格约 110dp 会裁到计数行、pad 大格又大片留白，4×2 在
矮格里第四行同样被截（旧现象同根因）。现改为 launcher 报多高就按多高裁定——真实 inflate 量高，
**行数优先**：装得下几行出几行；装不下就减行，同一行数下计数行留得住就留（「多一行」胜过
计数行）；连一行都放不下也只出一行。不截断。launcher 报的是高度范围（下限≈横屏格子、上限≈竖屏
格子），横竖屏各渲染一份由 launcher 按当前方向取用。高度范围变了即重排，原样重复回报去重。

周期任务改为「两种尺寸都不在桌面才撤」（原 onDisabled 无条件撤，共存时删一种会误停另一种）。
推送（`WidgetRenderer.push`）内部的失败一律留痕不抛——调用方里有前台 app 的协程。

## 已修的既有问题（[05 票](issues/05-worker-datastore-collision.md)，merge 5d7e33e）

`AppViewModel` 与 widget 刷新 Worker 曾各持一个指向 `bridge.preferences_pb` 的 DataStore 实例；
app 开过之后 Worker 一读配置就抛「multiple DataStores active for the same file」，
周期兜底刷新与手点刷新在该进程存活期间全部失败。自小部件诞生起就在，2026-11-28 Pad 实锤。
现统一用 `BridgePrefs.bridgePrefs`，回归测试 `RefreshWorkerTest` 钉住。

## 数据通路保持两条（2026-11-29 用户拍板）

用户发现小部件有两条拿数据的路（见「架构：数据通路」）时没被告知，要求只留一条。摆出代价后用户选「都保留」：
只留 Mac 一条，Android 后台定时任务下限 15 分钟，app 开着时小部件也不再秒级；只留 App 一条，app 被杀后
小部件停在旧状态。两条各补对方的短板，维持现状。今后给同一个功能加第二套实现（哪怕是兜底），先作为决定
摆给用户选。
