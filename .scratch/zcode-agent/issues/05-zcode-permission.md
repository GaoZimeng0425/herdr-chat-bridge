# 05: Zcode 权限确认——blocked 卡片与代答

**What to build:** ZCode 会话在等权限确认时，手机上看到确认卡（在等什么、哪个会话），并能放行/拒绝——完整远程确认，映射现有 PromptCard 语义（US 6）。这是全案**最后一个未实测验证的链路**：spike 01 证明了「能写」（发消息续推），但没证明「能答权限请求」。

**票内先做 ≤30 分钟 mini-spike**（用自建会话，规矩同 spike 01）：

1. `-p` 配方下把会话置入 guarded/build 等会请求权限的模式，观察权限请求在 headless 的行为（挂起？自动拒绝？超时？）。
2. 检验代答候选路径：写 permission 表（按项目一行 JSON 的规则库）是否等于对该请求放行；`-p` 有无对应输入通道；app-server 的 `interaction/requestPermission` 在账号墙下是否可达（预判不可达，见 samples/01）。
3. 结论回写本票与 spec Further Notes：可行 → 走完整远程确认；不可行 → 触发 spec 既定的降级开关落**只通知**（GLOSSARY 已定义：手机只展示在等什么，放行/拒绝必须在桌面完成），并同步更新 Q3 开关状态记录。

实现要点：

- blocked 态数据源 = permission 表 + 会话 pending 状态（读路径 02 已派生 blocked；本票补「在等什么」的卡片内容）。
- 确认动作（若可行）走写路径 04 的 spawn 通道；只通知卡片则纯读侧渲染，无确认按钮。
- 卡片复用现有确认卡组件语义（覆盖 Composer 的面板），文案区分来源。

**Blocked by:** 02（blocked 态派生）、04（写路径通道）

**Status:** ready-for-agent

- [ ] mini-spike 结论入档（机制 + 最小复现 + 打码输出），spec Further Notes 的 Q3 开关状态按结论更新（维持「完整远程确认」或改判「只通知降级」）
- [ ] 完整确认路径（若可行）：真机自建会话触发权限请求 → 手机确认卡 → 放行/拒绝 → 会话继续/中止，全链路验证
- [ ] 只通知路径（若降级）：真机看到「在等什么」卡片、无确认动作、会话在桌面放行后卡片消失
- [ ] 手机端卡片呈现与 Claude 侧确认卡同语义（blocked 时覆盖 Composer），来源可辨
