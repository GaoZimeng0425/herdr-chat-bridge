# 08: 收缩——删旧层（expand–contract 的 contract 阶段）

**What to build:** 全部客户端迁移完成后，一个 commit 删除：bun/TS bridge 全部、WS 协议层与帧定义、protocol/fixtures 体系、Android 端 WS 残件。文档惯例切换：AGENTS.md（「bridge 一律 bun」等条款废止、协议改动纪律改为 proto 惯例：改 .proto → 三端重新生成 → 同一 commit）、HANDOFF、docs/protocol.md 归档指向 proto。

**proto 改名（2026-11-21 用户拍板）**：`herdr.chat.v1` → **`bridge.v1`**——协议体已来源无关（Source 枚举/zcode），旧命名空间把契约绑死在 herdr 宿主上。随本票一起做：package 行 + 目录 `herdr/chat/v1/` → `bridge/v1/` + `scripts/gen-proto.sh` 重生成 + 三端限定名引用 + 两端手机「关于」文案（herdr.chat.v1 字样）+ `docs/技术方案.md` §5。仓库/app 名（herdr-chat-bridge/HerdrChatBridge）不连坐。**协调点：zcode 03/04 未开工前改名最省；若已动 proto 则并入本票。**

**Blocked by:** 06, 07

**Status:** done（2026-11-23，两轴 APPROVED @224a80c；真机冒烟留用户，见尾注）

- [x] 仓库构建只剩 Xcode + gradle 两条链（无 bun）——bridge/、protocol/、scripts/dev.sh
  单 commit 删除（854a0d9→amend 224a80c，86 文件净删 3409 行）
- [x] grep 无 WS 帧类型/OkHttp WebSocket/ws 库残留（两轴评审亲跑零命中）
- [x] AGENTS.md、HANDOFF、docs 惯例更新（拆分原则：代码删删在 worktree 单 commit、
  文档换轨走主仓 docs 提交——AGENTS 构建链/proto 纪律/平台门槛、HANDOFF cutover 速览
  +bridge//protocol/ 行改历史、根/kit README、docs/protocol.md 归档、技术方案 §5 注记）
- [x] proto 改名 bridge.v1：package/目录/gen-proto.sh/Swift 重生成（归一化 diff 零漂移）/
  27 Swift+4 Kotlin 前缀替换（Herdr_Chat_V1_→Bridge_V1_）/两端「关于」文案；herdr.chat.v1
  字样清零（.scratch 历史档案除外）
- [ ] 真机冒烟一轮（三端各一次全链路）——**待用户**（合并后 build.sh 部署 + APK/Xcode 连机）

## 评审记录（2026-11-23）

- Standards 首轮 APPROVED 附 P3×2（kit README 旧路径/旧字样——分支内修复随 amend；
  HANDOFF WS 描述——主仓换轨项）；亲验：重生成幂等零漂移、fixture R100 逐字节一致、
  #filePath 删层计数、symlink→bridge/v1、gradle 编译过。
- Spec 首轮 APPROVED（条件：两处 README 处置）——kit README 并入 224a80c、根 README
  归主仓换轨清单；亲验：gradle clean 全量 exit 0、替换中性抽查、无多删（agent/、
  skills-lock.json 未动）、单 commit 保持。
- 复检双 APPROVED 绑定 224a80c。
- **途中真坑入档**：kit 的 Normalize/TranscriptReader 测试一直借用 bridge 树 fixture
  （硬规则「fixtures 共同输入」的隐性依赖），删除后 guard-else-[] 静默吞缺件 → 下标
  越界崩在远处（三连崩险些误判大回归；main 对照跑定位）。修法=fixture 迁入
  Tests/Fixtures + 缺件 fatalError 大声死。剩余 signal 13 崩溃=票 09 存量 SIGPIPE 间歇
  假红（复跑即绿）。
