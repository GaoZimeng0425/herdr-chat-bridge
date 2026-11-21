# 02: Zcode 读路径——快照、状态派生与 schema 嗅探守卫

**What to build:** 手机端会话列表里出现 ZCode 会话，与 Claude 会话同屏混排（同一套 Inbox/Spaces/Index 三视图），带来源（source=zcode）数据；点开任意 ZCode 会话看到完整历史快照。列表只显示活会话（presence 存在或 7 天内更新过），状态分组 working/blocked/done/idle 的派生规则与 Claude 侧同一套。若 ZCode 库结构不认识（升级变了样），禁用 ZCode 来源并明确通知，Claude 侧不受任何影响（US 1/2/8/9/12）。

实现要点（spec + spike 事实）：

- `~/.zcode/cli/db/db.sqlite` **只读**打开（WAL 并发读安全），session / message / part 三级表；本票只做全量快照，`sequence` 列留给 03 做增量。
- 状态派生（spec 拍板）：presence 有活进程 + 近期消息活动 = working；permission 待确认 = blocked；presence 退场 = done/idle 按 last_outcome。派生逻辑纯函数，单测直接钉。
- Spaces 分组按会话 cwd（session 的 workspacePath）。会话 id 形如 `sess_<uuid>`。
- fixture 坑（spike 实测）：`message.data` 里的模型字段是 **`providerID`/`modelID`（大写 ID）**，与协议侧 `providerId`/`modelId` 不同形，fixture 用真实形状+虚构内容（照 transcript fixtures 先例）。
- 嗅探守卫（US12 首 installment）：schema 版本/表结构不认识 → 禁用 ZcodeAgentSource/ZcodeChatSource + 通知；照 AgentSource/ChatSource 既有抽象挂第二组实现（HcAgentSource/HcChatSource 的对侧）。

**Blocked by:** swift-grpc-bridge 05（mac app 收编；外部流程闸——proto 的 source 枚举与 source 抽象其实已随迁移 01–03 落地，等 05 是「新架构成为部署现实」的拍板）

**Status:** done（2026-11-21，两轴评审 APPROVED @037de9b，随本票合并入 main）

- [x] 假 SQLite fixture 库（真实 schema 采样、虚构内容）驱动：agents.list 混排出 zcode 会话、chat.open 出完整快照、状态派生纯函数全绿（swift-testing 套件 ZcodeViewTests/ZcodeSourceTests/MultiSourceTests，26 条）
- [x] 列表过滤正确：无 presence 且 7 天外更新的会话不出现；Spaces 按 cwd 分组正确
- [x] 嗅探守卫：构造「未来 schema」fixture → 源禁用 + 通知可见，Claude 源行为零变化
- [x] 真库冒烟：`ZCODE_LIVE=1 swift test --filter ZcodeLiveTests`——71 个活跃会话、13 空间、spike 遗留会话（/private/tmp/zcode-spike/proj）开 14 条消息、presence 读取后 Desktop 无扰动（2026-11-21）

## 实现记录（2026-11-21）

- **复合层**：`MultiAgentSource`/`MultiChatSource` 包在 BridgeServer 前（`mac/HerdrChatBridge/BridgeRuntime.swift` 接线）。关键点：子源 snapshot 事件是整表替换语义，必须拦下重合并再发（直接转发会把手机端另一侧的行洗掉，回归测试钉住）；Chat 路由 = hc 先问、nil 再问 zcode（终端 id 空间不相交：hc 地址 vs `sess_<uuid>`），hc 报 notAnAgent 原样上抛不落到 zcode。
- **状态派生**（`ZcodeView.deriveZcodeState`）：pendingPermission 参数保留但 02 恒 false——真库无 pending 标记（permission 表实为空、语义是项目级模式配置；tool state.status 只有 completed/error/running；CLI bundle 里 pending 只属 workflow 机器），blocked 检测留给 05 票 build 模式活体观察。working 用 session.time_updated 近 5 分钟窗口（回合级时间戳的近似，03 票增量可精化）。
- **列表过滤**：`task_type='interactive'` 且未删未归档，presence 或 7 天窗口。subagent_child（真库 919/1460 条）不滤会淹列表——票面没写，按 US9「活跃会话」语义拍板滤掉。
- **schema 守卫**：必需表/列清单（`zcodeRequiredSchema`）逐表 PRAGMA 校验；列新增不炸、删改才禁用。禁用 = 空快照 + disabledReason + log 一次 + mac 菜单栏橙字；恢复自动清状态（有测试）。
- **fixture 坑**（真 schema 虚构内容、运行时建库不入仓）：SQL 单引号串里反斜杠是字面量——JSON 的 `"` 不能转义成 `\"`（首版全库 JSON 因此解析全败、消息被静默跳过，症状是「按 id 查得到会话但快照 0 条」）；SQL 转义只需翻倍 `'`。
- ticket 原文的 `providerID/modelID` 坑与现实不符：真库 message.data 实测是 `providerId`/`modelId`（camelCase）；本票不动模型字段，ZcodeModels.swift 已备忘。
- 写路径占位：send/interrupt/answerPrompt 抛 UNIMPLEMENTED（04 票 `-p --resume`）；setLabel 返回 nil（zcode db 只读，label 持久化未设计，服务层 NOT_FOUND）。

## 两轴评审记录（2026-11-21）

- **第一轮（a73f635）**：request-changes——P2×2 + P3×5。P2-1 zcodeSpaces 空间计数硬编码 1（真库 octok-client 23 会话只显 1，`mergeSpaces` 相加语义向下传播）；P2-2 ZcodeDb.query 吞 sqlite3_step 错误码（BUSY/CORRUPT 静默截断结果集当完整返回）。专项验证为干净的：SQL 注入面（全 `?` 绑定）、snapshot 拦截重合并不变量（所有路径成立）、订阅生命周期无泄漏、每快照开新连接性能（真库 1.1s 全套）。Spec 轴验收全覆盖，唯一实质缺口=计数偏差。
- **返修（037de9b）**：P2×2 修复（计数累加 + step rc 分流抛错）+ P3×2（读失败 log、订阅生命周期测试——共享不放大/单退不影响/全退拆除/重建）。转后续票：zcodeIsoTs formatter 缓存与 zcodeDisabled 运行中回流 → 03 票；send 未知终端 UNIMPLEMENTED 语义 → 04 票。
- **复检（037de9b）**：**APPROVED**——全量 133/133 + ZCODE_LIVE 真库冒烟亲跑通过，逐项核对修复正确。备忘（不计 finding）：readPage/readParts 的 catch-all 在库坏时每次 open 一行日志，噪音层面无害。
- 评审风险预警（05 票开工前要处理）：若活体观察也找不到 blocked 的 pending 信号，zcode 侧 blocked 分组将永远为空——05 票须把「blocked 无信号时的降级呈现」列为显式验收项。
