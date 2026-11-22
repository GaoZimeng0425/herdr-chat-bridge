# 07: iOS 呈现收口——同 06 的 iOS 侧

**What to build:** iOS 端与 06 对等的呈现收口：ZCode 会话混排 + 来源徽章 + Spaces 按 cwd 分组 + 围观置灰「会话进行中」+ 确认卡/只通知卡。iOS 照 Android 抄结构（既有惯例），协议类型侧 source 枚举解码同步。

实现要点：

- 本机无 iOS 模拟器 runtime：逻辑验证走 swiftc 临时 harness（含 source 枚举解码、状态分组纯逻辑），UI 走真机手动走查（循迁移 07 惯例）。
- UI 规范照搬 DESIGN.md 徽章条目（06 落的表，两端一致）。

**Blocked by:** zcode 06（Android 侧先行定形，iOS 抄结构）、swift-grpc-bridge 07（iOS 客户端上新架构）

**Status:** done（2026-11-23，两轴复检 APPROVED @0e2f909；真机走查留用户在场勾，见尾注）

- [x] swiftc harness → **落 SPM 包测试**（InboxGrouping/ProtoMapping 本就在
  HerdrChatClient 包内，host 跑无需模拟器 runtime——评审判定等价且优于一 次性
  harness）：source 三态解码（zcode/缺省按 claude/显式 claude）+ 两源混排同分组
  单测绿；kit 全量 235 绿
- [ ] 真机手动走查清单过（同 06 清单的 iOS 版本）：混排/徽章/分组/围观置灰/卡片
  ——**待用户**（Xcode 连机 Run；代码面已双轴 APPROVED + BUILD SUCCEEDED）
- [x] 断线重连：迁移 06 grpc 层架构覆盖（源无关重连+重开），同 06 票判定；真机
  专项随走查

## 实现记录（2026-11-23，worktree herdr-zcode-ios / feature/zcode-ios，0e2f909）

- Kit：`Source` 枚举 + `Agent.source` + proto 解码（UNSPECIFIED 按 claude，对齐
  Android 同判）；混排与 Spaces 分组零客户端分支（服务端已派生 where/space）。
- UI：SourceBadge 品牌胶囊（Canvas 直绘逐顶点照 Android 复刻：赤陶橙 12 辐条
  星芒 / 深灰倒角 Z；HarnessMark 分发单点）两挂点（会话行恒挂 + 会话页头部）；
  zcode busy 围观置灰（「ZCode 会话进行中…」+ 发送禁用）；PromptCard 来源分流
  （「ZCode 在等桌面确认」+ 空 options 尾行，与 Android 逐字对齐）；blocked
  占位符 zcode=「等待确认中…」。

## 两轴评审记录（2026-11-23）

- 首轮双 CHANGES_NEEDED：Spec P2 徽章挂点嵌条件行（claude 空 where 会消失，US1
  要求恒挂）+ P3×2（blocked 占位符误导/头部缺徽章挂点）；Standards P1 头部挂点
  违 DESIGN.md source-badge 两挂点明文 + P2 占位符违输入栏范式 + P3 三元连写。
- 返修 0e2f909（amend 归拢）：三处全修 + isZcode 收拢。复检双 APPROVED（Standards
  亲验 pbxproj 重生成逐字节一致、几何无漂移；Spec 认可 iOS 徽章保守挂法——快照
  未达不挂，比 Android 的 Claude 兜底更不闪错身份）。
