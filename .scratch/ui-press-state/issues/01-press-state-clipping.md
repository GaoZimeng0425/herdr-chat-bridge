# 01: 按压态裁形审计——所有可点组件的反馈裁进圆角

**What to build:** 按 `DESIGN.md` 总规矩 7（交互态裁形，2026-11-21 用户拍板）审计并修复全部可点组件：按压/涟漪/选中底必须被组件形状裁剪，消灭「直角反馈盖圆角卡」。已实锤的反模式：`RowCard` 的 modifier 链是 `background(Surf, 16dp 圆角)` 后直接 `clickable`，中间缺 `clip(shape)`——背景圆角、反馈矩形。审计范围至少：RowCard（修一处全列表受益）、SettingsScreen 断开行、ChatScreen 的 ✋/⋯/发送钮/「加载更早」/重试/看板 sheet 选项行、Onboarding、Inbox/Spaces 全部 clickable。非卡片的小图标点击（✋/⋯）按形状裁（CircleShape/自身圆角），不要求无反馈处硬加。

**Blocked by:** 无（可立即开工）

**Status:** ready-for-agent

- [ ] 逐处核对：grep 全部 `clickable`/`Surface(onClick` 用法，每处的按压反馈与自身形状一致（clip 先于 clickable，或 Surface/标准件自带）
- [ ] RowCard 修复后真机（或截图）验证：会话行/空间行按压反馈为 16dp 圆角内
- [ ] 发送钮（38dp 圆底）按压反馈圆形；sheet 选项行/设置行反馈按各自圆角
- [ ] 顺手项：把 16dp 从 RowCard 内联值收编到主题 shape token（`DESIGN.md` rounded.row-card 单点），与 Theme.kt 同 commit
- [ ] 按 AGENTS.md worktree 规则实施（`herdr-ui-press-state` / `feature/ui-press-state`），合并前 `/code-review`
