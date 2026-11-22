# 02: 双栏 shell（Expanded 形态票）

**What to build:** 窗口 ≥840dp 时 Main 呈双栏：左列 = tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻，下钻在左列内、带返回）+ **底部 [Inbox|Spaces] 胶囊 + ⚙ 行**（**2026-11-22 用户拍板更新：改用 05 票 floating-tab-bar 同款悬浮玻璃胶囊标准件**——liquid glass 拟态、不贴底不贴左右、左栏列表穿行其下并留 glass.list-clearance 底隙；1280 与手机端同形同件；⚙ 让设置进右 pane，点任一会话设置让位回聊天）；右 pane = 选中会话聊天常驻（blocked 确认面板照常停靠 Composer 上方）/ 未选中显示空态。选中会话是 **shell 内部状态而非路由 push**（双栏下系统返回键语义不被污染）。窗口 <840dp 一切照旧（含 600dp=手机、push 聊天、返回栈）。DESIGN.md 大屏形态表随本票同 commit 落。

**Blocked by:** 01（依赖接入 + 断点策略/directive 选择器）✅ 已并（8031bb6）；floating-tab-bar 依赖 05 票

**Status:** ready-for-agent

- [ ] Roborazzi 基线入仓且 verify 绿：600/840/1280 × {常态（选中会话）、空态、Spaces（含下钻）、设置态}；预览注入假 WindowAdaptiveInfo 保确定性（spike 已验证可行）
- [ ] 600 及以下与现状一致：预览基线对比 + 手机真机走查零回归
- [ ] 点左栏会话右侧即换；双栏下无导航 push（返回键行为验证）
- [ ] ⚙ 设置进右 pane、点会话即收回；compact 下设置仍是第三个 Tab 占整列
- [ ] Spaces 模式左列内下钻带返回，右侧聊天不被打断
- [ ] ChatScreen 双栏下不显示返回箭头；compact 保留
- [ ] openChat 恰开一次（LaunchedEffect(terminal) 纪律——历史「无限重开清空消息」坑，详见 HANDOFF）
- [ ] 旋转/跨 840 断点：选中会话、tab、下钻状态不丢（saveable）
- [ ] DESIGN.md 补大屏形态表：双栏结构、左栏底部胶囊行（=chip 语言复用）、右 pane 空态、断点 840dp 及「单断点无 Medium 态」的理由
- [ ] 既有单测全绿

> 参考实现在 spike 分支 `spike/pad-proto`（worktree `herdr-pad-proto`）的 PadProtoScreen.kt：假数据铺法（全状态 agent + 工具簇 + markdown）、suspend navigateTo 要 scope.launch、AnimatedPane 是 pane scope 扩展。折进时按生产结构重写，不搬运原型文件。
