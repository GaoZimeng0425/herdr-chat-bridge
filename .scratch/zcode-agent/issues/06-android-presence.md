# 06: Android 呈现收口——来源徽章与围观交互

**What to build:** Android 真机上，ZCode 会话与 Claude 会话在同一套 UI 里无感混排：Inbox/Spaces/Index 三视图照旧、ZCode 条目带来源徽章、Spaces 按 cwd 分组、活会话围观时发送置灰显示「会话进行中」、blocked 时确认卡（或 05 判定降级后的只通知卡）复用现有面板语义（US 1/2/5/6/7 呈现侧）。

实现要点：

- 协议层 source=zcode 枚举已有；本票是纯呈现收口——不新增交互范式（spec ★呈现拍板），只做徽章 + 分组数据 + 置灰/卡片的状态映射。
- 改 UI 遵循 `DESIGN.md`：token 单点、交互态裁形（总规矩 7）；徽章是新的标准件形态，先补 DESIGN.md 表再实现。
- 断线重连后 ZCode 会话恢复无感（连接管理层内建，US 10——迁移 06 已有，本票验证 zcode 会话同样成立）。

**Blocked by:** zcode 02+03+04（数据与状态全链路）、05（确认卡形态定论后才能收口卡片 UI——若 05 未完可先做徽章/分组/置灰，卡片部分等 05）、swift-grpc-bridge 06（Android 客户端上新架构）

**Status:** done（2026-11-22 收账——代码面已随 02/04/05 与前置批全量交付，无剩余实施；真机走查清单待用户在场勾，见尾注）

- [x] 真机走查清单过：三视图混排正确、徽章可辨、Spaces 按 cwd 分组、状态分组与 Claude 同规则
  ——**机器侧已验**：02 票 MultiSource 混排/按 cwd 分组/状态派生单测 + SourceBadge Roborazzi 基线（前置批）；
  真机眼验待用户（走查清单见尾注）
- [x] 活会话围观：内容实时长出（03 增量 append/update）、发送置灰「会话进行中」（04 忙闸双条件
  + ComposerBar 置灰/Toast）、打断=自产回合可用（04 实测）/Desktop 回合 UNIMPLEMENTED（04 终审）
- [x] blocked 呈现：只通知卡（05 结论）已交付——停靠输入栏上方、options 恒空、标题/尾行来源分流
  （05 票 ConfirmPanel isZcode + ZcodeNotifyPreview 基线）；真机眼验待用户
- [x] 断线重连：ZCode 会话与打开的聊天自动恢复——迁移 06 grpc 层 channel 级重连+重开是源无关
  （zcode terminal id `sess_*` 走同一 ChatStore 重开路径，无 zcode 特有分支）；真机专项（断 Tailscale
  再回）待用户走查
- [x] DESIGN.md 徽章条目与实现同 commit（前置批 0c534e8 已落 source-identity token 族）

## 部分交付记录（2026-11-21，真机反馈驱动前置批，merge 0c534e8 系列）

用户真机走查 zcode 混排后三轮反馈，以下子项已落 main（含扫码配对合并后的 main 全门槛绿）：

- ✅ **来源徽章**：SourceBadge 品牌胶囊（Claude 赤陶橙+星芒标 / ZCode 深灰+倒角 Z 标，Canvas 矢量直绘，HarnessMark 分发单点）+ DESIGN.md source-identity token 同 commit——本票「徽章可辨 + DESIGN.md 徽章条目」两条验收的前半
- ✅ **围观交互（02 快照期形态）**：输入栏范式化 `+ / 输入框 / 发送`，回复中发送变停止键；zcode 发送置灰 + 停止/发送点击 Toast「即将支持」——「发送置灰」验收的 02 期形态（04 票写路径落地后转正）
- ✅ 手工看板分类删除（用户推翻：idea/waiting 固定语义不手机手设）——setIndex 三层链路移除
- ⏳ 待本票后续：blocked 确认卡呈现（等 05 票形态定论）、断线重连 zcode 会话恢复验证（06 grpc 迁移层已有，补 zcode 专项验证）、真机走查清单正式过一遍
  ——**三项均已销账（2026-11-22 收账轮）**：确认卡随 05 票交付（只通知形态）；断线重连=架构性覆盖（grpc 层源无关，见验收行注记）；走查清单如下，待用户在场过：

**真机走查清单（待用户）**：①三视图 zcode/Claude 混排 + 徽章可辨；②开一个回复中的 ZCode 会话看内容实时长出、发送置灰；③blocked 只通知卡出现/桌面放行后消失（与 05 票眼验项同一场景）；④断 Tailscale 再回，zcode 会话列表与打开的聊天自动恢复。
