# 06: 小部件暗色文字在黑底上看不清（状态文案 / 空态 / 计数行）

Status: done（2026-11-28 合并 main，merge d405578；真机眼验留用户）

**现象**（用户 2026-11-28 约 18:55 在 Pad 上摆 2×1 后的原话：「颜色不对，黑色背景 + 黑色文字我什么都看不清」）：
Pad 未配对 → 小部件是空态，整块只有顶栏「未连接」、空态文案「未连接 · 打开 app 检查」、「刷新」几处字。
其中前两处与底部计数行用的是 text-tertiary `#5F5F66`，在黑底（深色壁纸上 45% 黑承底≈纯黑）上
对比度仅约 3.1:1，11.5–12sp 的小字几乎不可读——看起来就是「黑底 + 近黑的字」。

**根因**：小部件布局把「分组小标题」那一级（tertiary）用到了承载正文的三个位置——

- 顶栏状态文案（在线点旁的「刚刚 / 离线 · N 分钟前」）：app 里对应的标准件是 `DotLabel`（secondary）；
- 空态文案：app 里对应 `EmptyState`（secondary，13sp）；
- 底部「未展示 · 需要你 N · …」计数行：原型里的摘要行用的也是 secondary。

tertiary 在 app 里只用于 `SectionHeader` 这种「短标签、不承重」的位置。两种尺寸共用布局，4×2 同病。

**What to build**

1. 这三处文字色改为 text-secondary `#9B9BA3`（黑底对比度约 7:1）；字号与其余不动
   （行题本就是 primary，行副标题与「刷新」本就是 secondary）。
2. 测试钉住：渲染后这三处的文字色 = secondary。
3. DESIGN.md 补一行 widget 的镜像口径（状态文案 / 空态 / 计数行 = secondary），防再被当成分组标题那一级。

**Blocked by:** 无

**Done when**

- [x] 测试先红后绿（`StatusWidgetTest`「状态文案 空态文案 计数行用 secondary 色」：改色前红）；
      全仓 203 条单测全绿（`--rerun-tasks`）、`spotlessCheck` + `assembleDebug` 绿
- [ ] 真机：深色壁纸下空态、在线态、离线态三处文字都读得清（留用户）

## 实施与评审记录（2026-11-28）

- 改动只有三处颜色值 + 一条用色测试 + DESIGN.md 的 `widget` 一行；字号与其余用色未动
  （行题 primary、行副标题与「刷新」本就是 secondary）。
- 诊断依据：Pad 日志显示用户 18:55:44 摆了 2×1（`bindAppWidgetId` → `CompactStatusWidgetReceiver`），
  Pad 未配对 → 空态；空态里的字全是 tertiary。在纯黑底上按真实渲染出的修复前后对比：
  `/tmp/herdr-widget-compact/shots/{before,after}/`（临时文件，不入仓）。
- 评审：两轴评审子代理仍因模型 5 小时额度用尽（22:11 重置）未能运行，由实施者自评——
  Spec：三处颜色、测试、DESIGN.md 口径齐；无蔓延。Standards：只用既有 token（text-secondary），
  无新组件、无新色值；与 `DotLabel` / `EmptyState` 两个标准件对齐即 DESIGN.md 总规矩 1 的方向。
  需要独立复核的话额度恢复后补一轮（diff 共 3 个文件 21 行）。
- 同一时间线上的另一件事（非本票）：18:58:52 与 20:09 另一个并行会话两次往 Pad 装了它自己分支的构建
  （不含 04–06）；19:13:46 用户打开 app 时崩溃一次，栈正是 05 票修的「multiple DataStores」
  ——说明旧代码下这个 bug 不只是刷新失败，**小部件刷新过之后再打开 app 会直接闪退**。
  21:04:50 已把 main（d405578，含 04–06）的包装回 Pad。
