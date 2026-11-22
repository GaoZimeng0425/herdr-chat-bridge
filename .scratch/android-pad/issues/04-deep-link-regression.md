# 04: widget 直达大屏语义 + 回归收官

**What to build:** 把直达入口和收官回归补齐：widget/深链的 pendingTerminal 在双栏下 = 设选中并显示 detail pane（compact 维持现状 push）；随后全量回归走查（双栏 + 手机两端），销账收尾。

**Blocked by:** 02（双栏 shell）、03（渐隐——回归覆盖它）

**Status:** done（2026-11-23，merge 2ef9396；两轴 APPROVED @f9663d1+728e309。**feature 全 5 票收官**。真机回归清单留用户，见下）

- [x] widget 点行在 ≥840 窗口：双栏直接选中该会话并显示；<840：现状 push 直达，行为不变——分流 02 票已落（RootNav pendingTerminal LaunchedEffect twoPane 分支，评审逐字核对 spec 吻合）；本票回归核查**实锤并修复 activity 存活时 onNewIntent 丢 extra 的真回归**（singleTop+CLEAR_TOP 复用实例，原消费点只读首帧 intent → widget 只在冷启动生效；gRPC 06 重写弄丢旧分支 onNewIntent 的第三度丢失）——修法 pendingTerminal 提 activity 级 + onNewIntent/consumeTerminal 单点 + SideEffect 首帧消费。真机复验留用户（冷启动 + app 在前台两种时机各点一次）
- [ ] 真机回归清单走查（双栏 + 手机各一遍）：发送 / 中断 / blocked 确认面板 / 看板 chips（只读）/ 加载更早 / 断连重连恢复——**留用户**（APK 随 main 重出包后走；onNewIntent 修复含在内）
- [x] 全部单测 + 截图 verify 绿；spotless 绿（147/147 + compareRoborazziDebug 绿，评审两轴亲跑非缓存）
- [x] spike worktree `herdr-pad-proto` 与分支 `spike/pad-proto` 删除（留档使命完成，结论已在 spec/工单/记忆；分支刻意未合并按票 -D）
- [x] HANDOFF.md 现状表更新销账

> 评审顺延项（P3 不动）：compact 下双击同 terminal 会双 push Chat（与列表行连点现状一致、无消息清空坑，twoPane 路径幂等）；"url/token adb 直通"保持冷启动语义（onNewIntent 不碰）。
