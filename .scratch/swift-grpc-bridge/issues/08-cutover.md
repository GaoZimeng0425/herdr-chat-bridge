# 08: 收缩——删旧层（expand–contract 的 contract 阶段）

**What to build:** 全部客户端迁移完成后，一个 commit 删除：bun/TS bridge 全部、WS 协议层与帧定义、protocol/fixtures 体系、Android 端 WS 残件。文档惯例切换：AGENTS.md（「bridge 一律 bun」等条款废止、协议改动纪律改为 proto 惯例：改 .proto → 三端重新生成 → 同一 commit）、HANDOFF、docs/protocol.md 归档指向 proto。

**proto 改名（2026-11-21 用户拍板）**：`herdr.chat.v1` → **`bridge.v1`**——协议体已来源无关（Source 枚举/zcode），旧命名空间把契约绑死在 herdr 宿主上。随本票一起做：package 行 + 目录 `herdr/chat/v1/` → `bridge/v1/` + `scripts/gen-proto.sh` 重生成 + 三端限定名引用 + 两端手机「关于」文案（herdr.chat.v1 字样）+ `docs/技术方案.md` §5。仓库/app 名（herdr-chat-bridge/HerdrChatBridge）不连坐。**协调点：zcode 03/04 未开工前改名最省；若已动 proto 则并入本票。**

**Blocked by:** 06, 07

**Status:** ready-for-agent

- [ ] 仓库构建只剩 Xcode + gradle 两条链（无 bun）
- [ ] grep 无 WS 帧类型/OkHttp WebSocket/ws 库残留
- [ ] AGENTS.md、HANDOFF、docs 惯例更新完毕（含平台门槛 macOS 15+/iOS 18+ 记录）
- [ ] proto 命名空间改为 `bridge.v1`，三端生成物与引用同步，`herdr.chat.v1` 字样清零（含手机「关于」文案与技术方案）
- [ ] 删除动作在单一 commit 完成，之后真机冒烟一轮（三端各一次全链路）确认无回归
