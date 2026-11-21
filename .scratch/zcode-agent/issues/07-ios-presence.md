# 07: iOS 呈现收口——同 06 的 iOS 侧

**What to build:** iOS 端与 06 对等的呈现收口：ZCode 会话混排 + 来源徽章 + Spaces 按 cwd 分组 + 围观置灰「会话进行中」+ 确认卡/只通知卡。iOS 照 Android 抄结构（既有惯例），协议类型侧 source 枚举解码同步。

实现要点：

- 本机无 iOS 模拟器 runtime：逻辑验证走 swiftc 临时 harness（含 source 枚举解码、状态分组纯逻辑），UI 走真机手动走查（循迁移 07 惯例）。
- UI 规范照搬 DESIGN.md 徽章条目（06 落的表，两端一致）。

**Blocked by:** zcode 06（Android 侧先行定形，iOS 抄结构）、swift-grpc-bridge 07（iOS 客户端上新架构）

**Status:** ready-for-agent

- [ ] swiftc harness：source=zcode 解码、状态分组/过滤纯逻辑全绿
- [ ] 真机手动走查清单过（同 06 清单的 iOS 版本）：混排/徽章/分组/围观置灰/卡片
- [ ] 断线重连后 ZCode 会话恢复无感
