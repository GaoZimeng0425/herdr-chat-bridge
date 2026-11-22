# Spec: Android pad / 大屏适配（双栏 + 自适应断点）

Status: done（2026-11-23 全 5 票收官：01 8031bb6 / 02 ae3a5ec / 03 7facc5e+fddfdc1 / 04 2ef9396 / 05 2b33770；真机回归走查留用户——APK 随 main 重出包）

> 2026-11-21 原型裁决定稿（spike/pad-proto 分支，worktree `herdr-pad-proto`，15 张 Roborazzi 截图留档）。
> 用户逐轮拍板：A 双栏 → 导航去哪（左栏顶部胶囊+⚙）→ 顶部行挪到底部 → 600dp 及以下完全按手机 →
> 列表边缘渐隐（真 alpha mask）。被否变体：B 导航轨、C 保底约束列、D 三段式轨、手机同款底栏铺到 pad。
> 「不是媒体查询」：原生对应物是 window size class，全部自适应基于窗口宽度而非设备型号。

## Problem Statement

app 只有手机单栏布局。在 Android 平板 / 大屏 / 折叠屏展开 / 分屏拉宽时，界面被整行拉伸：会话列表全宽、聊天气泡拉满屏，看板和聊天之间来回切换；用户在 pad 上想要一眼同看「哪些会话需要我」和「当前会话在说什么」。

## Solution

- **单一断点 840dp**（window-core Expanded 下界）：≥840dp 呈现双栏（左=会话列表列、右=聊天常驻）；**<840dp 一律与现有手机布局完全一致**——含 600dp 中等宽度，刻意跳过 ListDetailPaneScaffold 默认的 Medium 双栏半宽挤压态（用户拍板「600 就跟手机一样」）。（01 票实证附注：adaptive **1.2.0** 的 `calculatePaneScaffoldDirective` 对 Medium 本就给单栏——「半宽双栏」是旧版/未覆写 directive 的行为；compact 假 info 强制保留，语义自持不随库版本阈值漂移。）
- **Expanded 左栏**：tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻）+ **底部 [Inbox|Spaces] 胶囊 + ⚙ 行**（复用筛选 chip 的样式语言，两端「导航在底」但不同形：pad=胶囊行、手机=现有三 Tab NavigationBar）；⚙ 让设置进右 pane，点会话即让位回聊天。
- **右 pane**：选中会话的聊天常驻（blocked 确认面板照常覆盖 Composer）；未选中显示空态。
- **列表边缘渐隐**：上下缘 alpha mask（Offscreen + DstIn，等价 CSS mask-image），挂 InboxScreen 的消息列表，手机端同享。
- 手机端（含 widget 直达、push 聊天、返回栈）行为零变化。

## User Stories

1. 作为 pad 用户，我想左侧看到全部会话的分组列表（需要你→置顶→回复中→空闲→完成）、右侧看到当前会话聊天，以便不用来回切换就能兼顾监控和对话。
2. 作为 pad 用户，我想点击左栏任一会话右侧立即切换，以便在多个会话间快速跳转。
3. 作为 pad 用户，我想未选会话时右侧显示空态提示，以便知道右侧区域等待选择而不是坏了。
4. 作为 pad 用户，我想通过左栏底部的 [Inbox|Spaces] 胶囊切换列表视图，以便用与手机一致的思维模型找到会话。
5. 作为 pad 用户，我想在 Spaces 模式点进某空间后左栏内下钻显示该空间的会话（带返回），以便按空间定位会话且不打断右侧聊天。
6. 作为 pad 用户，我想点 ⚙ 时右侧显示设置、点任一会话设置让位，以便偶尔改配置不必离开双栏结构。
7. 作为 pad 用户，我想列表滚动时条目在上/下缘渐隐而不是硬切，以便界面边缘不生硬。
8. 作为手机用户（<840dp，含 600dp 折叠/分屏），我想布局与现状完全一致，以便升级无感、肌肉记忆不失效。
9. 作为手机用户，我想点会话仍走全屏 push、返回键回列表，以便现有导航语义不变。
10. 作为 pad 用户，我想双栏下点会话不产生导航 push，以便系统返回键语义不被污染（双栏常显列表，无「返回列表」概念）。
11. 作为 pad 用户，我想旋转屏幕或拖动分屏跨过 840 断点时布局切换单/双栏且选中会话、tab、下钻状态不丢，以便窗口形态变化不重置我的上下文。
12. 作为 pad 用户，我想 blocked 会话的确认面板照常覆盖右侧 Composer，以便在 pad 上直接处理确认卡片。
13. 作为 pad 用户，我想发送、中断、看板分类、加载更早等既有会话操作在双栏下行为不变，以便功能无回归。
14. 作为手机用户，我想列表渐隐同样在我的设备上生效，以便两端视觉语言一致。
15. 作为通过 widget 直达会话的用户，我想 pad 上点击 widget 后双栏直接选中并显示该会话，以便直达语义在大屏也成立。
16. 作为维护者，我想断点策略（≥840 双栏）是一处纯函数并有单测，以便调整策略时一处改、测试先红。
17. 作为维护者，我想大屏各形态有 Roborazzi 基线，以便改坏布局机器门槛直接红。
18. 作为维护者，我想 DESIGN.md 的大屏形态表和渐隐 token 是唯一规范来源，以便后续 UI 不私开同义件。

## Implementation Decisions

- **断点策略收纯函数**：窗口宽度（或 WindowAdaptiveInfo）→ 双栏/手机 两态；唯一断点 840dp。双栏 directive 用真实 adaptiveInfo，手机态**用 compact 假 info 计算 directive**（原型验证的手法：跳过 Medium 中间态，600dp 也渲染成单栏 push 流）。
- **组件与依赖**：`ListDetailPaneScaffold` + `rememberListDetailPaneScaffoldNavigator`（material3.adaptive **1.2 线**：`adaptive` / `adaptive-navigation` 锁 1.2.0）。1.3+ 需要 compileSdk 37 + AGP 9.1（当前 36/8.9.1），升 AGP 是独立前置票、本 feature 不做。navigation-suite **不需要**（只有被否的 B/D 变体用它）。
- **导航结构**：compact 保持现有 NavHost push 语义不动；expanded 下「选中会话」是 shell 内部状态而非路由 push。`openChat` 的 `LaunchedEffect(terminal)` 恰好开一次的语义在 detail pane 原样复用（防「无限重开清空消息」历史坑复发）。
- **左栏底部行（expanded）**：[Inbox|Spaces] 胶囊 + ⚙，胶囊样式复用 InboxScreen 筛选 chip 的 token（浅底选中/表面色未选中/18dp 圆角）；⚙ 进右 pane 时清空选中。compact 底部行=现有 NavigationBar 三 Tab（设置是第三个 Tab 占内容列）。
- **ChatScreen 双栏适配**：detail 顶栏在双栏下不放返回箭头（列表常显，返回无意义）；compact 保留。原型截图里箭头仍在是因为复用未改，实施时按此决策处理。
- **fadingEdges 收编标准件**：`Modifier.fadingEdges(top, bottom)`（graphicsLayer Offscreen + drawWithContent + BlendMode.DstIn）进 Common.kt；fade 长度进 DESIGN.md token（原型值 top 20dp / bottom 28dp）。挂 InboxScreen 列表；聊天消息列表是否同挂留实施票判断。
- **DESIGN.md 补表**：大屏形态（双栏结构、左栏底部胶囊行、右 pane 空态、断点 840dp、单断点无 Medium 态的理由）+ 渐隐 token。总规矩不变：胶囊行=chip 语言复用，不私开新件。
- **widget/直达入口**：pendingTerminal 在 expanded 下=设选中并显示 detail pane；compact 现状 push。
- 无协议、无 bridge、无 iOS 改动。

## Testing Decisions

- 好测试只测外部行为：渲染形态（截图）与断点策略（纯函数），不测内部组合结构。
- **缝一（纯函数）**：断点策略单测，先例=GroupingTest/ChatStoreTest 纯函数系；覆盖 839/840 边界、600 回手机、旋转高度无关。
- **缝二（Roborazzi @Preview）**：新 shell 在 `dev.local.herdrchat.ui` 包挂 Preview（600/840/1280 × 常态/空态/Spaces/设置），基线入仓 verify 守门，先例=StandardPreviews 机器门槛。Preview 注入**假 WindowAdaptiveInfo** 保证确定性（不依赖 Robolectric 窗口测量）；DstIn mask 在 hardware 渲染模式可用已由原型验证。
- 手机回归：现有单测全绿 + 真机眼验（项目惯例）。

## Out of Scope

- iOS 端 pad 适配（后续照 Android 结构抄，另立 feature）。
- Spaces 免下钻（按空间分组直铺全部会话）——留增强票。
- 升 AGP/compileSdk（adaptive 1.3 API 的前置）——独立票。
- compose-ui-test 交互测（本轮不做，截图+纯函数够）。
- chips 行「叠背景色渐隐」统一收编到 fadingEdges——顺手票，不强制。
- 聊天消息列表渐隐（可随实施票顺手做，非验收项）。

## Further Notes

- **原型第一手资料**：worktree `herdr-pad-proto`（分支 spike/pad-proto，至 53916bd），15 张截图全量入分支；被否变体 B/D 的实现也在（NavigationSuiteScaffold 用法备用）。拆票/实施时以它的假数据铺法（全状态 agent + 工具簇 + markdown）为 Preview 数据参考。
- adaptive 1.2 线 API 与公开文档差异大（`currentWindowAdaptiveInfo()` 无参 @Composable、`WindowSizeClass` 来自 androidx.window.core、`AnimatedPane` 是 pane scope 扩展、scaffold 参数为 directive+scaffoldState）——踩坑记录在记忆 android-adaptive-versions 与 spike 注释里，实施票别按 1.3 文档写。
- 断点检测用 `windowSizeClass.minWidthDp >= 840`（window-core 常量 `WIDTH_DP_EXPANDED_LOWER_BOUND`），不要用设备型号判断。
