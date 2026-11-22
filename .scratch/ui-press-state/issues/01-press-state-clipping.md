# 01: 按压态裁形审计——所有可点组件的反馈裁进圆角

**What to build:** 按 `DESIGN.md` 总规矩 7（交互态裁形，2026-11-21 用户拍板）审计并修复全部可点组件：按压/涟漪/选中底必须被组件形状裁剪，消灭「直角反馈盖圆角卡」。已实锤的反模式：`RowCard` 的 modifier 链是 `background(Surf, 16dp 圆角)` 后直接 `clickable`，中间缺 `clip(shape)`——背景圆角、反馈矩形。审计范围至少：RowCard（修一处全列表受益）、SettingsScreen 断开行、ChatScreen 的 ✋/⋯/发送钮/「加载更早」/重试/看板 sheet 选项行、Onboarding、Inbox/Spaces 全部 clickable。非卡片的小图标点击（✋/⋯）按形状裁（CircleShape/自身圆角），不要求无反馈处硬加。

**Blocked by:** 无（可立即开工）

**Status:** done（2026-11-23，merge eecdc9e；两轴 APPROVED @c55fd3f+5110c62。按压手感留真机走查——静息视觉基线像素级 diff 证明无回归）

- [x] 逐处核对：grep 全部 clickable/combinedClickable/toggleable/Surface 用法（评审交叉复核 18 处），三处违规全修——RowCard（票面实锤）、SettingsScreen 断开行、InboxScreen chips；其余站点 clip 先行既有已合规（发送钮/工具簇/确认卡选项/FloatingTabBar/PadShell ⚙）；票面点名的 ChatScreen ✋/⋯ 已随输入栏范式化删除，按现存代码审计
- [x] RowCard 修复后截图验证：静息视觉基线 6 对新旧像素级 diff ≤0.15%（全在圆角 AA 缘，评审亲跑）——**按压反馈是交互态，Robolectric 静息帧不可验，留真机**（会话行/空间行按压看 16dp 圆角内）
- [x] 发送钮（38dp 圆底）CircleShape clip 既有已合规；设置行本票修；sheet 选项行（确认卡 14dp）既有已合规
- [x] 顺手项：Theme.kt 新 `S.rowCard`（16dp 单点），RowCard 与 Settings 断开行同引；DESIGN.md 已知偏差补「其余 rounded 内联值待逐票迁入 S」记账
- [x] worktree herdr-ui-press-state / feature/ui-press-state 实施完合并删净；两轴 code-review（评审含基线像素 diff + audit 交叉复现）
