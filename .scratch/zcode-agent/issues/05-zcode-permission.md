# 05: Zcode 权限确认——blocked 卡片与代答

**What to build:** ZCode 会话在等权限确认时，手机上看到确认卡（在等什么、哪个会话），并能放行/拒绝——完整远程确认，映射现有 PromptCard 语义（US 6）。这是全案**最后一个未实测验证的链路**：spike 01 证明了「能写」（发消息续推），但没证明「能答权限请求」。

**票内先做 ≤30 分钟 mini-spike**（用自建会话，规矩同 spike 01）：

1. `-p` 配方下把会话置入 guarded/build 等会请求权限的模式，观察权限请求在 headless 的行为（挂起？自动拒绝？超时？）。
2. 检验代答候选路径：写 permission 表（按项目一行 JSON 的规则库）是否等于对该请求放行；`-p` 有无对应输入通道；app-server 的 `interaction/requestPermission` 在账号墙下是否可达（预判不可达，见 samples/01）。
3. 结论回写本票与 spec Further Notes：可行 → 走完整远程确认；不可行 → 触发 spec 既定的降级开关落**只通知**（GLOSSARY 已定义：手机只展示在等什么，放行/拒绝必须在桌面完成），并同步更新 Q3 开关状态记录。

实现要点：

- blocked 态数据源 = permission 表 + 会话 pending 状态（读路径 02 已派生 blocked；本票补「在等什么」的卡片内容）。
- 确认动作（若可行）走写路径 04 的 spawn 通道；只通知卡片则纯读侧渲染，无确认按钮。
- 卡片复用现有确认卡组件语义（覆盖 Composer 的面板），文案区分来源。**形态注意（2026-11-22）**：android-chat-v2/04 已把 Claude 侧确认卡改为「停靠输入栏上方」——本票实施时对齐同一形态（ZCode 依据：权限卡必须与输入框共享 bottom dock，SessionPane.tsx:6534-6551）。
- ZCode 参考两则（详见 `../android-chat-v2/benchmark-zcode.md` 策略节）：①yolo/高权限切换用警示图标+二次确认弹窗（useYoloModeConfirmation，防重入）——若本票 mini-spike 涉及 guarded/yolo 模式切换，手机端同款；②权限卡预览区复用工具卡渲染器（PermissionDialog.tsx:862-875「权限卡=工具卡+选项」）——卡片里「在等什么」用工具摘要行呈现而非纯文本 dump，待 06/后续有结构化数据时落地。

**Blocked by:** 02（blocked 态派生）、04（写路径通道）

**Status:** wontfix（2026-11-24，zcode 整体放弃；本行为旧状态，实际进度见文末 done 行）

## Mini-spike 结论（2026-11-22，实测 ZCode.app 3.19.1 / CLI 0.18.0 + 开源仓源码考古 + 真库活数据）

**总裁决：Q3 落「只通知」——完整远程确认不可行（代答无通道），只通知卡可行且已实现**
（信号源 = `tool_usage` 观测镜像；此前 02 票「blocked 无 pending 标记」的悲观预警被推翻——
标记不在 part/tool state，而在观测表）。只覆盖 Desktop 驱动的会话：手机自驱回合永不等待
（见①），故卡片的真实价值场景是 **AskUserQuestion 等用户答话**（yolo 也会等）与非 yolo
会话的权限弹窗。

三问实测（活体三探针 g1/g2/g3 于 /private/tmp/zcode-perm-spike/proj，四 env 配方同 spike 01；
源码引证来自开源仓 ~/Documents/Learn/macos/ZCode）：

1. **`-p` headless 从不弹权限**。`--mode guarded` 会落 `session.permission` 并写
   `session_entry(runtime/execution_state)`，但 0.18.0 实测策略不拦：Bash `rm -f` 项目外、
   Write 往 `/tmp` 写均直接执行、工具结果 `permissionWaitMs:0`。开源仓 HEAD 行为更严格
   （prompt-command.ts:249-253 固定注入 headless deny broker，ask 即同步 deny 不挂起——
   「不是挂起、不是超时」），两版殊途同归：**手机驱动回合（spawn 缺省 yolo）永不 blocked**。
2. **Desktop 等确认的落库信号存在**：`tool_usage` 观测镜像行 `approval_status='requested'
   AND status='running'`（源码 usage-observability.ts:240-264：PermissionRequested→requested、
   Resolved→allowed/denied；upsert 不走 sequence 游标，全表过滤读 86k 行 ~10ms 级）。
   卡片内容取等待期 part（AskUserQuestion 实测 part 已落库、`state.input.questions[]`
   带问题与选项文本；部分工具 part 等收尾才写→退化为工具名行）。**权威请求体只在宿主
   进程内存**（MEMORY_ONLY_EVENT_TYPES，transcript-hydration.ts:669-688）——镜像无
   options/input 全量，够只通知、不够代答。僵尸行过滤靠 presence 活性（runtime 死于
   等待则 resolution 永不落笔）。真库活证据：2 行 AskUserQuestion requested|running、
   presence 活、part 问题文本完整可读（live 测试现场渲染过卡片文案）。
3. **代答三路全死（源码实锤）**：app-server 反向 RPC 只发给**单一 messageSink**
   （server.ts:1126-1140，无客户端即 -32020）——外部进程无法旁挂 Desktop 的 app-server，
   且账号墙未破（spike 01）；写 permission/local_setting 规则**不触发重评**
   （permission-flow.ts:147-161 请求时加载一次、无 watcher、reannounce 仅传输层重发），
   已弹请求必须由宿主应答面回答；`-p` 输入排队卡在冻结回合后（samples/04）。
   剩余理论路径 = Accessibility 自动化点 Desktop 对话框（TCC+脆弱+超范围，否决）。

## 实现记录（2026-11-22，worktree herdr-zcode-perm / feature/zcode-perm）

- **信号链**：`ZcodeDb.pendingAsks()`（tool_usage 过滤读；缺表→`ZcodeMirrorGoneError`
  降级为无信号，读写路径不受牵连）→ poller 每拍全读进批次（瞬时读失败保持上拍防闪卡）→
  Agent 源派生 blocked（`pendingAsk && presence`，僵尸过滤）+ Chat 源集合差分推
  `ChatPrompt`（screen=格式化文案，**options 恒空 = 只通知语义**，proto 注释已记；
  解除不推事件——客户端卡片可见性由 blocked 态门控，状态翻走自动藏卡）。
- **卡片文案**（`zcodeAskScreen`）：首行「ZCode 等桌面确认（手机不能代答）」自证来源
  与不可代答；AskUserQuestion 显问题+选项标签，其余工具取 command/file_path/description/
  title 摘要行（票面拍板：不 dump 结构化数据）；坏 JSON/缺 part 静默降级。
- **Android 零改动**：ConfirmPanel 对空 options 已有守卫（不画按钮）、卡片可见性
  `blocked && prompt != null` 状态驱动——只通知卡直接复用；「停靠输入栏上方」形态即
  chatv2/04 现状。iOS 卡片随 07 presence 票补齐。
- **`answerPrompt` 恒 UNIMPLEMENTED**（文案指向本结论）；`deriveZcodeState` 的
  `pendingPermission` 恒 false 占位参数换名 `pendingAsk` 接真信号（02 票预警闭环）。
- 测试：ZcodeAskTests 10 条（blocked 派生/僵尸/open 出卡/差分推卡/解除静默/解除翻态/
  迟 part 刷文案/重开重算/镜像降级不牵连）+ ZcodeViewTests 格式化与派生 + fixture 补
  tool_usage 真形状；live `realDbPendingAsksSmoke` 真库出卡（2 行 AskUserQuestion）；
  全量两轮 196/201+35 全绿；mac app Release 编译过；Android testDebugUnitTest 绿
  （ZcodeNotifyPreview 基线新增、旧基线零漂移）。

## 两轴评审记录（2026-11-22）

- **Standards 首轮 CHANGES_NEEDED**：P2 proto 生成文件未随注释改动同 commit（kit README
  成文规则；评审实证重跑 gen-proto.sh 会补 bridge.pb.swift 注释行）；P3×3（askByTerminal
  双层 optional 脆点/快照路径吞 MirrorGoneError 静默/Set 同形两处可不抽）。
- **Spec 首轮 CHANGES_NEEDED**：P1「来源可辨」被 Android 硬编码标题违反
  （ChatScreen.kt「Claude 在等你确认」盖在 zcode 卡上——「零改动复用」声明只对了结构
  一半）；P2 真机链路证据缺（建议 Roborazzi 基线替代机器门 + 真机眼验留用户）；
  P3×2（samples/05 缺档/同 callId 迟 part 不刷文案）。
- **返修（worktree 1f823e7，amend 归拢）**：gen-proto.sh swift 生成文件入 commit；
  ConfirmPanel 加 isZcode（标题「ZCode 在等桌面确认」、空选项尾行「手机不能代答 ·
  放行/拒绝请在 Mac 桌面完成」与 Claude 的「没有解析出选项」分流）+ ZcodeNotifyPreview
  Roborazzi 基线；差分判据扩成 callId 变化**或**文案变化（迟 part 刷新）+ 重开重算与
  迟 part 两条测试；快照路径 MirrorGone 一次性 log；askByTerminal 一律 updateValue。
  samples/05-permission-notify.md 入档（复现命令 + 打码输出 + 源码引证）。
- 复检（2026-11-22，两轴均亲验返修 commit 1f823e7）：**Standards APPROVED**
  （gen-proto 幂等零 diff、Android 强制重跑绿 + ZcodeNotifyPreview 用例实证执行、
  新范围 ChatScreen/基线补审合规；遗留可选 P3 = DESIGN.md 补 zcode 变体条目——
  已随 4a8745d 补上）＋ **Spec APPROVED**（P1 来源分流/P2 双基线/samples/迟 part
  刷新逐条亲验过，无新发现）。合并条件成立。

**Status:** done（2026-11-22，两轴复检 APPROVED @1f823e7+4a8745d；真机眼验项待用户在场勾，见下）

## 验收清单

- [x] mini-spike 结论入档（票面三问 + samples/05 复现与打码输出；spec Further Notes
  Q3 已改判「只通知」，GLOSSARY 同步）
- [x] 完整确认路径：**判不可行**（代答三路全死，源码实锤见 samples/05③）——spec 既定
  降级开关生效，非未做
- [x] 只通知路径（降级形态）：bridge 侧全链路（镜像→派生→卡片→解除）单测 + live 真库
  出卡实证；**真机眼验（看到卡片、桌面放行后消失）待用户在场勾**（同 04 票 UI 眼验
  惯例；Roborazzi ZcodeNotifyPreview 基线作机器门）
- [x] 手机端卡片呈现与 Claude 侧确认卡同语义（停靠输入栏上方、blocked 门控），
  来源可辨（标题/尾行按来源分流 + screen 首行「ZCode 等桌面确认」双保险）

- [ ] mini-spike 结论入档（机制 + 最小复现 + 打码输出），spec Further Notes 的 Q3 开关状态按结论更新（维持「完整远程确认」或改判「只通知降级」）
- [ ] 完整确认路径（若可行）：真机自建会话触发权限请求 → 手机确认卡 → 放行/拒绝 → 会话继续/中止，全链路验证
- [ ] 只通知路径（若降级）：真机看到「在等什么」卡片、无确认动作、会话在桌面放行后卡片消失
- [ ] 手机端卡片呈现与 Claude 侧确认卡同语义（blocked 时覆盖 Composer），来源可辨
