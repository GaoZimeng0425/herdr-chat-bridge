# 04: widget 直达大屏语义 + 回归收官

**What to build:** 把直达入口和收官回归补齐：widget/深链的 pendingTerminal 在双栏下 = 设选中并显示 detail pane（compact 维持现状 push）；随后全量回归走查（双栏 + 手机两端），销账收尾。

**Blocked by:** 02（双栏 shell）、03（渐隐——回归覆盖它）

**Status:** ready-for-agent

- [ ] widget 点行在 ≥840 窗口：双栏直接选中该会话并显示；<840：现状 push 直达，行为不变
- [ ] 真机回归清单走查过（双栏 + 手机各一遍）：发送 / 中断 / blocked 确认面板 / 看板 chips（只读）/ 加载更早 / 断连重连恢复
- [ ] 全部单测 + 截图 verify 绿；spotless 绿
- [ ] spike worktree `herdr-pad-proto` 与分支 `spike/pad-proto` 删除（留档使命完成，结论已在 spec/工单/记忆）
- [ ] HANDOFF.md 现状表更新销账
