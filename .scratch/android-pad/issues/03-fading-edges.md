# 03: 列表边缘渐隐收编标准件

**What to build:** 把原型验证过的列表上下缘渐隐折进生产：`fadingEdges` modifier 收进 Common 标准件（真 alpha mask：Offscreen 合成 + DstIn，等价 CSS mask-image，不依赖背景色），fade 长度进 DESIGN.md token，挂到 Inbox 会话列表——手机端同享同一效果。与 01/02 无文件交集，可并行。

**Blocked by:** None（可立即开工，与 01/02 并行）

**Status:** done（2026-11-22，merge 7facc5e；两轴 APPROVED @ad0857a；**真机反馈返修 merge fddfdc1**：用户实锤空间内列表/Spaces 主列表未挂（票面字面只挂 Inbox）——补挂两处 + bottom 16dp，快评 APPROVED @5ef45d2。顺延项：Spaces/SpaceInner 无专属 Roborazzi 基线（评审 P3，非本票义务，后续动到时补））

- [x] `fadingEdges(top, bottom)` 进 Common 标准件，带 @Preview 变体（内容超出时上下缘渐隐可见）；按压裁形等总规矩不因此票新增违例（FadingEdgesPreview 基线已录已眼验——首版透明画布致分析黑图，补 C.Bg 背景重录；Offscreen+DstIn 整层 mask 不改子组件 clip，无裁形违例）
- [x] DESIGN.md token：列表渐隐 top 20dp / bottom 28dp（token 表与组件实现同 commit）（fade 段 + components.fading-edges 行；Theme.kt 未动——C 色板无 dp 刻度，fade 与 spacing 族同法「表+默认参数」单点，评审判定合规）
- [x] Inbox 会话列表挂上；手机视图生效；相关截图基线重录后 verify 绿（InboxScreen 无既有基线=零漂移，仅新增 1 张；全量 111 测试绿）
- [x] 聊天消息列表是否同挂：**不挂**——聊天=最新在底语义，底部渐隐会弱化最新消息（最关键内容）清晰度；顶部紧贴头部单行行，上缘 fade 与 header 视觉打架；得不偿失（spec 非验收项）
- [x] chips 行的「叠背景色渐隐」**不**强制换成本件（out of scope，留顺手票）（diff 未触碰 chips）
- [x] 既有单测全绿

> 原型（spike/pad-proto，53916bd）已验证：`drawWithContent` 在 `androidx.compose.ui.draw` 包（不是 graphics.drawscope）；DstIn mask 在 Roborazzi hardware 渲染模式可正常出图，能进截图守门。
