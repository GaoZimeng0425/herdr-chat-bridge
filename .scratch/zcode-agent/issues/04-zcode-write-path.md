# 04: Zcode 写路径——续推（per-turn spawn）与打断

**What to build:** 手机上对一个**空闲** ZCode 会话发消息续推：发送 → 回复流式长出 → 回合完成回到 idle，全链路真机可用（US 3）。对**活会话**（有宿主在场）围观全部内容、发送置灰显示「会话进行中」、打断按钮可用（US 4/5，围观优先拍板）。

实现要点（spike 01 结论，配方细节与复现命令在 `samples/01`、`samples/02`、`samples/04`）：

- 写路径 = **per-turn spawn**：`zcode.cjs --resume <sessionId> -p "<text>" --output-format stream-json`（CLI 路径与 node 解释器见 samples/01；**参数序陷阱：`-p` 会吞后续旗标**）。
- **四 env 配方产品化**（缺一即 "Select a model"）：凭据店副本（钥匙串 os 方案读出 → env 方案重加密 → 补 standalone 三键 `identity`/`auth-source`/`api-key`）、`ZCODE_CREDENTIAL_SECRET`、builtin release 副本（真件在 `~/.zcode/v2/runtime/provider/…/zcode-builtin.json`）、personal 配置（`defaultModelSelection`；此 env 与 builtin 必须成对）。副本的生成、缓存与失效（钥匙串 keyId 变化 → 重新生成）是本票的持久化职责。
- 流式解析：stream-json 事件族 `session.resumed → turn.started → model.streaming(块级 delta，按 assistantMessageId 聚合) → turn.completed → result`（samples/02 有全形状）；json/result 帧给 usage 与终态。
- **打断两路**：① 自己 spawn 的回合 = 信号终止子进程，实测钉死语义（db 终态、Desktop 侧会话表现）；② Desktop 驱动的活会话 = 实测验证外部打断是否可行（预判大概率无手柄——runtime 在 Electron NodeService 里）；失败则该场景打断置灰 + 结论记录，**不阻塞本票其余验收**。
- 并发语义按 samples/04（排队 + 尾部 ~10s 重叠，无严格串行保证）：首期只对空闲会话开放发送，天然避开重叠窗口；排队/插话是二期（Q6 开关已记录）。
- 嗅探守卫（US12）：CLI 版本/flag 变化（如 `--output-format` 消失）、keyId 对不上、builtin release 缺失 → 禁用 Zcode 写路径 + 通知，读路径与 Claude 源不受影响。
- 测试 seam：假 CLI 子进程脚本（回放录制的 stream-json fixture）照 test/hc 假子进程先例。

**Blocked by:** 02（挂点与状态派生；不需要 03——发送前置的「空闲」判定用 02 的快照状态即可，实时性由 03 叠加）

**Status:** ready-for-agent

- [ ] 假子进程单测：发送 → 流式帧解析 → 块级追加 → 终态/usage 正确；子进程非零退出/超时的失败路径有明确手机端反馈
- [ ] 四 env setup 单测：钥匙串读取、env 重加密、standalone 键补齐、副本失效重生成（keyId 变化场景）
- [ ] 真机全链路：手机对自建空闲 ZCode 会话续推，回复流式长出、回合完成回 idle（可复用 spike 遗留会话）
- [ ] 活会话：Desktop 驱动自建会话期间，手机围观全内容、发送置灰「会话进行中」
- [ ] 打断实测结论入档（两路各一段：机制、db 终态、Desktop 表现）；可行路径真机验证
- [ ] 嗅探：伪造 CLI 失效场景（改坏副本/挪走 builtin）→ 写路径禁用 + 通知，读路径不受影响
