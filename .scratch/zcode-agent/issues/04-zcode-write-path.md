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
- slash 命令注入语义（手机发 `/name` 走前置展开还是模型经 Skill 工具加载）→ 验证票 08；结论落地后发送侧按其结论决定是否特判 `/` 前缀。
- 多端流所有权注意（2026-11-22 android-chat-v2 调研带入）：手机写路径放开后多设备同时在线时，ZCode 官方做法=每轮由发送端持有 ownerClientId、非 owner 端不渲染流式正文只显示「另一台设备正在发送…」（docs/web-remote-control/single-owner-stream-rendering.md）防重复尾块。我们读路径 SQLite 全量直读无此问题；此项是手机端**渲染层**注意（Desktop 驱动时手机照常全量渲染=等价 owner 视角），非本票验收项。

**Blocked by:** 02（挂点与状态派生；不需要 03——发送前置的「空闲」判定用 02 的快照状态即可，实时性由 03 叠加）

**Status:** done（2026-11-22，两轴评审 APPROVED @385d4b9；手机 UI 眼验项待用户在场勾，见尾注）

- [x] 假子进程单测：发送 → 流式帧解析 → 块级追加 → 终态/usage 正确；子进程非零退出/超时的失败路径有明确手机端反馈
- [x] 四 env setup 单测：钥匙串读取、env 重加密、standalone 键补齐、副本失效重生成（keyId 变化场景）
- [x] 真机全链路（Mac 侧 live 集成全绿）：`ZCODE_LIVE=1` 真钥匙串+真 CLI+真库——
  send 24.8s（受理→增量 append→completed tokens≈29.7k→finish 落定→闸重开）、
  interrupt 17.0s（SIGTERM→cancelled→interrupted→死 pid presence 失效）；
  手机端 UI 眼验（输入栏放开/围观置灰）待用户在场勾
- [x] 活会话：发送拒绝（在途+活 presence 双条件）有 fixture 单测；UI 侧
  「ZCode 会话进行中…」置灰已实现——真机眼验同上待勾
- [x] 打断实测结论入档（两路各一段，见下）；可行路径（①自产回合信号终止）
  live 集成验证通过
- [x] 嗅探：禁用条件族单测（Select a model/Unknown option/Bundled/credential/
  builtin 缺失/keyId 失配→prepare 抛错）；**场景级实证**（评审 P2-3）：
  `writeDisabledBySniffLeavesReadPathIntact`——builtin 缺失禁用写路径后，同库
  列表快照/会话打开完全无恙（US12）；外加计划外 live 实证：spike 遗留凭据
  过期（钥匙串换代）复现 "Select a model" 即禁用路径

## 打断两路实测（2026-11-22，spike 自建会话 sess_d6d94456，真 CLI + 信号）

**① 自己 spawn 的回合（`-p` 子进程）= 信号终止，机制验证通过。**

- 机制：ZcodeWriter 持有子进程 pid，`interrupt()` 发 SIGTERM（宽限后 SIGKILL 升级）。
- 实测（长回合 mid-turn SIGTERM）：进程死于信号（shell 报 143=128+15）；CLI 在死前
  走了优雅取消——stderr 打 `Error: Turn was cancelled.`，stream-json 尾帧
  `turn.completed` 带 `resultType:"cancelled"`。
- db 终态：`session.last_outcome = interrupted`；**但**尾行为 user/finish NULL 的残留
  （CLI 打断不落尾行 finish），且 `session_runtime_presence` 行**不清理**（pid 已死）。
- 由此产生的读路径影响已修：presence 按 pid 探活（`kill(pid,0)`，死 pid 不算在场）——
  否则被打断的会话按旧派生会永久幻影 working、send 忙闸卡死；忙闸改为「回合在途
  **且** 有活 presence」双条件，打断后立即可再发。
- Desktop 表现：自己 spawn 的回合与 Desktop 无关（standalone runtime），Desktop 侧
  该会话只是「被外部续推过」——列表可见同一会话的历史，无异常。

**② Desktop 驱动的活回合 = 无安全手柄，首期置灰（UNIMPLEMENTED）+ 结论记录。**

- 机制侦察：Desktop 的 runtime 是 `zcode-host-local-1` 宿主下的 `zcode-cli` 子进程
  （presence 行带 pid，实测全部指向该宿主）。信号**机械上可送达**该 pid，但那等于
  直接杀宿主 runtime 的一个会话进程——对宿主内**其它会话**的连锁影响未验证
  （可能整组 runtime 重启），风险不可控，本票不做。
- app-server 路线也救不了：CLI 的 app-server 宿主是另一个 runtime 实例，管不到
  Desktop 内嵌 runtime 的回合（spike 01 结论：账号源 fail-closed，且无宿主推送）。
- 服务端语义：`interrupt` 对非自产回合抛 UNIMPLEMENTED（文案说明无手柄）；手机端
  停止键保持可点、失败 Toast 报错可见（用户偏好：失败要可见）。
- 复评钩子：若要「遥控打断 Desktop 回合」，路径 = 对 presence 指向的宿主 runtime pid
  发信号——需要一次专门的破坏性实验（在用户知情下杀 Desktop 的 zcode-cli 观察宿主
  行为），收益/风险比另议。

## 两轴评审记录（2026-11-22）

- 首轮 REQUEST_CHANGES（@68712b3）：无 P1；P2×3 = 忙闸 db 读 fail-open（吞错放行
  写入）、受理后失败无反馈无用例、嗅探票面项未闭环；P3×8（打断文案/事件缓冲/
  孤儿进程/recognizer 分支/Collector 锁/两处重复/空 command 防御/api-key 注释）。
- 返修 385d4b9：P2×3 + P3×8 全处置（fail-closed 三 helper、drainTurnEvents +
  `postAcceptFailureIsVisibleAndDoesNotDisable`、`writeDisabledBySniffLeavesReadPathIntact`
  场景实证）；173 单测绿。
- 复检 **APPROVED**（@385d4b9）：两轴通过，为合并背书。亲跑 9 次全量（6 绿 3 败，
  败因均为预存 SIGPIPE 间歇假红——基线对照证明非本票引入，bug 票 09 跟踪）、
  live 2/2 绿、mac/android 编译过。附收尾：删票面旧未勾行（本 commit）、drain
  打断措辞降级（已入合并前 commit）。

## 尾注

- 手机 adb 未连：**UI 眼验项**（输入栏放开、「会话进行中」置灰、停止键 Toast）
  待用户在场装 APK 勾验；bridge 侧验收全绿（live 集成 + 173 单测 + 评审 APPROVED）。
- 并行写（排队/插话）按 Q6 开关留二期；slash 前缀语义留票 08；权限应答留票 05。
  **票 08 已裁决（2026-11-22，samples/06）**：zcode 会话 `/name` 裸发被 command center 白名单拦
  （不进模型），发送侧需改写成 `/skill name <args>` 或 `$name` 点名（两者实测等价可用）；
  04 票的 writer 现状透传原文即「裸发被拦」——命令面板/前缀特判落在二期发送侧改写。
- **Desktop 显示语义（2026-11-22 用户实测 + db 实证）**：外部续推的回合**不会实时
  渲染**进 ZCode Desktop 开着的会话窗（窗口只消费自家宿主进程的事件流，从不
  重读库；切走切回无效）。但**上下文不分叉**——宿主跑新回合时重建上下文
  （parent 链连续 + 回复内容接续手机轮实证），模型全看得见。操作法：Mac 侧
  补跑一回合或关窗重开即可看到手机轮历史；需要 Desktop 实时双屏的推送走
  官方 web 远控（云 relay 注入宿主本尊，源码契约「桌面 continuous 与手机
  replayable 由原 Host owner 交付」）。产品上不提示（手机端无法区分「Desktop
  开着的空闲会话」与「从未打开的会话」，可靠提示需协议带 presence——待用起来
  真困惑再加）。长线钩子：官方若开放本地宿主注入，writer 换挂点即双屏实时。


**真机实锤补记（2026-11-22，chatv2 线 A 会话真机走查抓到）**：手机对空闲 ZCode
会话发消息 → 写路径回合失败 `Select a model before sending a message`
（traceId 91eac698，bridge 日志 10:26:34Z）。对用户表现为「发了没回应」。

**根因已定性（2026-11-22 晚，本会话排查，推翻上面两条嫌疑）**：**coding-plan
账号 429 配额/限流**，不是配方问题。证据链：①凭据店 22 条全 os 方案无漂移、
coding-plan api-key 条目在；②钥匙串/店 keyId 一致（prepare 未抛失配，回合正常
受理）；③Desktop 未升级（3.19.1/CLI 0.18.0）；④spike 配方全新副本最小回合
探针 → provider 返回 `responseStatus: 429` → `Turn execution failed`。
「Select a model」是 429 在 standalone CLI 的面孔之一（账号栈校验过不了）。
当日 190 万 token 大回合 + chat-v2 两线 + zcode 线同账号狂跑，配额见底。
**处置**：等配额窗口重置后重发即可；代码零改动（429 属回合中失败，受理后
不禁用写路径是正确行为——瞬时限流不该熔断）。体验留痕：这类失败手机只见
Failed 占位+重试，错误详情只在 Mac 日志（协议无 error 事件的诚实上限，
工单尾注已记）。

**多 plan 追修（2026-11-22 晚，965f1af+54b96ff，探针机制闭环）**：用户切到
start-plan/Flash 后手机续推仍炸——两轮根因：
1. spike 配方只补 individual/team 两个写死 id，start-plan 无 identity 键 →
   resume 沿用会话存的模型选择时解析不了（"Select a model"）；
2. 修成 6 家族全补后新探针实锤**跨家族路由劫持**：standalone 账号栈把
   「内置 enum 序第一个有 identity 键的 provider」当当前账号——zai-individual
  （enum 首）劫持一切路由，指定 bigmodel-* 的请求全被送到 zai。
   路由机制三探针钉死：**resume 按会话存的 modelSelection 路由（要求该
   provider 有键）；新会话按 enum 序选当前账号，personal defaultModelSelection
   的 providerId 不参与路由**（昨日 2 键配方成功纯属 first==default 巧合）。
3. 终版 = family(ofApiKeyEntry:) 从 api-key 条目路径解析家族，只补本家族
   3 个 plan id（f3edd48）。resume 探针实证：spike 会话（存 individual 选择）
   正确路由 bigmodel-individual 并撞其 429（=抵达 API，解析层通）。
**遗留事实**：individual-coding-plan 配额 20:25:59 重置——其上的会话在那之前
手机发送仍会 429（start-plan 会话不受影响）。评审：965f1af APPROVED（P2 测试
字面量锚定已随 54b96ff 补）；54b96ff+f3edd48 = 探针机制闭环的修正轮。
