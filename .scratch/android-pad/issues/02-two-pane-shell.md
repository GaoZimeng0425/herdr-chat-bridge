# 02: 双栏 shell（Expanded 形态票）

**What to build:** 窗口 ≥840dp 时 Main 呈双栏：左列 = tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻，下钻在左列内、带返回）+ **底部 [Inbox|Spaces] 胶囊 + ⚙ 行**（**2026-11-22 用户拍板更新：改用 05 票 floating-tab-bar 同款悬浮玻璃胶囊标准件**——liquid glass 拟态、不贴底不贴左右、左栏列表穿行其下并留 glass.list-clearance 底隙；1280 与手机端同形同件；⚙ 让设置进右 pane，点任一会话设置让位回聊天）；右 pane = 选中会话聊天常驻（blocked 确认面板照常停靠 Composer 上方）/ 未选中显示空态。选中会话是 **shell 内部状态而非路由 push**（双栏下系统返回键语义不被污染）。窗口 <840dp 一切照旧（含 600dp=手机、push 聊天、返回栈）。DESIGN.md 大屏形态表随本票同 commit 落。

**Blocked by:** 01（依赖接入 + 断点策略/directive 选择器）✅ 已并（8031bb6）；floating-tab-bar 依赖 05 票

**Status:** done（2026-11-23，merge ae3a5ec；两轴 APPROVED @a2a0548+ce9814b。真机走查留用户：600 零回归、返回键手感、跨 840 断点接管——foldable/分屏拖宽）

- [x] Roborazzi 基线入仓且 verify 绿：840/1280 × {常态（选中会话）、空态、Spaces、下钻、设置} = 10 张 + 600 手机形态 4 张；预览注入假 WindowAdaptiveInfo 保确定性（hazeState=null 跳过 blur 通道，基线=veil 形）（评审 S1 注记：票面字面的 600×「常态选中/下钻」在手机形态是路由 push，shell 预览表达不了——实质覆盖达标）
- [x] 600 及以下与现状一致：预览基线对比（4 张入仓钉住；既有基线重录零像素变动）+ 手机真机走查零回归（真机留用户）
- [x] 点左栏会话右侧即换；双栏下无导航 push（选中=shellSelected 状态写，无 nav.navigate；返回键语义不被污染——navigator 只供 directive/scaffoldState 不导航）
- [x] ⚙ 设置进右 pane、点会话即收回（onSelect 内 settingsOpen=false）；compact 下设置仍是第三个 Tab 占整列
- [x] Spaces 模式左列内下钻带返回，右侧聊天不被打断（drilledSpace 左列内状态）
- [x] ChatScreen 双栏下不显示返回箭头（showBack=false）；compact 保留
- [x] openChat 恰开一次（MainShell LaunchedEffect(selected) + openTerminal≠selected 守卫；手机 push 回写/展开接管不重开——评审核查无双重开路径）
- [x] 旋转/跨 840 断点：选中会话、tab、下钻状态不丢（shell 四态收 RootNav 根级 rememberSaveable；Chat/Space 手机 push 回写 selected/drill，展开双栏无缝接管）
- [x] DESIGN.md 补大屏形态表（large-screen：断点/双栏结构/胶囊行/选中语义/phone-unchanged/AnimatedPane 豁免注记）
- [x] 既有单测全绿（147/147，含 14 新截图回归）

> 评审 P3 顺延项：①PadSettingsCog 与 FloatingTabBar chip 语言同值手抄——第二个调用方出现即抽共享（D1）；②leftTab:Int+settingsOpen 拆散 MainTab enum——FloatingTabBar selected 是 Int 序语言，捆型等真痛点再动（D2）；③MainShell detail 装配与预览 stub 形状重复（D5）。⚙ 触达已修（48dp 分层，胶囊内容自适应 64dp）。

> 参考实现在 spike 分支 `spike/pad-proto`（worktree `herdr-pad-proto`）的 PadProtoScreen.kt：假数据铺法（全状态 agent + 工具簇 + markdown）、suspend navigateTo 要 scope.launch、AnimatedPane 是 pane scope 扩展。折进时按生产结构重写，不搬运原型文件。
