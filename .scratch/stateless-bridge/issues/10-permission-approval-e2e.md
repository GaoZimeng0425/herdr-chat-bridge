# 10: 权限审批端到端（tracer bullet）

**What to build:** Claude 要执行工具需要批准时，所有开着这个会话的设备弹出确认卡片，显示它要做什么；电脑终端里同时弹框；手机、平板、电脑任一端作答，Claude 照此继续，其他设备的卡片随即撤掉（spec「确认流程」）。

**Blocked by:** 01, 03, 09

**Status:** done（2026-11-24，真机验收通过）

- [x] proto：ChatPrompt 扩展为带 requestId 和三类内容（工具权限 / 选择题 / 屏幕兜底）的结构，本票只实现工具权限；新增 prompt.resolved（answered、answeredElsewhere、timedOut、cancelled）；PromptOption 的 keys 不再下发
- [x] AnswerPrompt 改为按 requestId 作答，载荷为批准或拒绝；服务端翻译成 hook decision（阻塞式）或按键（通知式，按 01 结论）
- [x] 服务端挂起审批表只在 actor 内写，作答时原子取出并删除；对已处理的 requestId 再次作答返回"已被处理"错误码，无副作用
- [x] 结束信号任一出现即 resolved 并广播：设备作答、hook 连接关闭、jsonl 出现该工具调用的 tool_result、hc 状态离开 blocked、超时
- [x] 新打开的 Open 流在首个快照之后补推仍挂起的 prompt.shown
- [x] 06 里 blocked 的计时改为挂起审批的产生时刻
- [x] 测试走 seam：POST 权限负载 → 两条流都收到 shown → 一条流作答 → hook 响应体为对应 decision、两条流都收到 resolved → 第二次作答返回已处理；hook 连接断开触发 resolved；tool_result 触发 resolved；新流补推
- [x] Android、iOS：卡片按新结构渲染（工具名加入参摘要），作答按 requestId，收到 resolved 撤卡，作答失败给出提示；两端 blocked 判定都以挂起的 prompt 为准
- [x] proto、生成码、Android、iOS 同一个 commit
- [x] 真机验收：手机和电脑同时可见确认；手机批准后 Claude 继续、终端里的框消失；电脑上作答后手机撤卡
- [x] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## 实施记录（2026-11-24）

- **proto**：`ChatPrompt` = `request_id` + `created_at` + oneof content（`ToolPermission{tool_name, summary, description}` / `QuestionPrompt` / `ScreenPrompt`，后两类定义了、11/12 票实现）；旧 screen/options 字段号 reserved；`PromptOption.keys` reserved。新增 `ChatEvent.resolved`（`PromptResolved{request_id, outcome}`，ANSWERED / ANSWERED_ELSEWHERE / TIMED_OUT / CANCELLED）。`AnswerPrompt` 改为 `request_id` + oneof answer（本票 `PermissionAnswer{allow}`）；已结束或未知 → **ABORTED**（`prompt_resolved:`），缺载荷 → INVALID_ARGUMENT。作答不先查终端表：终端没了它的确认也已结束，回 ABORTED。
- **服务端 `PendingApprovals`**（actor，唯一写入者）：hook 进来 → 挂起 + 向该终端所有 Open 流广播 shown，hook 连接阻塞；结束信号任一即原子 `removeValue` + 广播 resolved：设备作答（hook 拿 decision）、jsonl 出现关联 tool_use 的 tool_result、hc 离开 blocked（1.5s 宽限期，防连续两个请求间 blocked→working→blocked 误撤）、hook 连接关闭（cancelled）、超时（hook timeout − 10s，timedOut）。后四者给 hook 空响应。新 Open 流订阅时同步补推挂起的 shown（服务层先写快照）。挂起增删回调 `HcAgentSource.refresh` 重推该终端，blocked 的 `state_since` = 最早挂起的产生时刻。
- **关联 tool_use**（`ToolUseCorrelation.swift`，易碎逻辑独立模块+测试）：倒读末尾 ≤8MB，取最后一个无 tool_result、name+input 一致、且未被同终端其他挂起认领的 tool_use；关联不上短重试 8×250ms，仍不行只靠 hc 信号。之后 `ToolResultScanner` 从该行行首只读新增完整行。
- **hook 端点**：关掉 NIO 的 pipelining 辅助（它在响应发出前压住 read，挂起期间读不到 EOF）；`channelInactive` 取消 handler 任务 → cancelled。
- **hook 脚本**：curl 改后台 + `trap TERM INT HUP` 带走 curl（Claude 打断只给 sh 发 SIGTERM，孤儿 curl 会让连接一直不关）；trap 先于 curl 安装（评审发现的窗口竞态）；负载经 fd 3 转交（后台进程 stdin 默认 /dev/null）。bridge 启动时 `refreshScriptIfInstalled()` 把旧版脚本刷新（只动脚本不碰 settings.json）。
- **客户端**：Android/iOS（kit ChatStore 共用）`prompts` 按 requestId 归档、显示最新一条，resolved 撤卡；reset 不清挂起（只由 resolved 撤）；会话页 blocked = 有挂起 prompt；作答失败：ABORTED → 撤卡 +「这个确认已在别处处理」，其他 →「作答没送达，请重试」，提示在卡撤后仍挂在输入栏上方。Android 卡片拆出 `ConfirmPanel.kt`（DESIGN.md `confirm-panel` 行同步改写），Roborazzi 基线重录 1 张。
- **测试**：`PermissionApprovalTests`（seam：fake hc + 临时 claude 目录 + loopback gRPC + hook 端点，真 curl / 真脚本）9 条——两条流 shown → 作答 allow/deny → hook 响应体 decision、两流 resolved → 二次作答 ABORTED；连接断开 → cancelled；tool_result → answeredElsewhere（不相干 tool_result 不触发）；hc blocked→working → answeredElsewhere；超时；新流补推；blocked state_since（快照 + 已开 Watch 的 updated）；只给 sh 发 SIGTERM → cancelled。变异检查：去 trap、去补推各自变红（注意 Foundation `Process.terminate()` 会连带进程组，测不出漏杀，测试改用 `kill(pid)`）。`ToolUseCorrelationTests` 4 条、安装器刷新脚本 1 条、ChatStore 两端各 3 条。门禁：swift test 191 + 45 全绿；Android `testDebugUnitTest` 167 全绿（含截图 verify）；iOS xcodebuild 通过；`/code-review` 两轴已过（修复见 commit efe6726）。
- **评审未采纳**：「`sawBlocked` 插入时一律记 false」——hook 是弹框后才 POST，hc 的 blocked 往往先到，一律 false 会让最常见情况失去 hc 信号（关联不上时卡会挂到超时）；继承上一条残留 blocked 的风险由宽限期兜住。取舍写在 `PendingApprovals.insert` 注释里。

## 真机验收（2026-11-24，部署分支 efe6726 + 装 debug APK）

临时 `--permission-mode default` Claude 开在 Herdr 终端（scratch 目录，验后已删）：
- 挂起时终端权限框与手机确认卡**同时**显示（卡：「Claude 想执行 Bash / Create empty file c3.txt / touch c3.txt / 拒绝 | 批准」，输入栏「等待确认中…」）。
- **手机批准** → 日志 `answered`，终端显示 `Allowed by PermissionRequest hook`，c3.txt 已建，手机撤卡。
- **电脑终端作答** → 3s 内 `answeredElsewhere`，手机撤卡、输入栏恢复（前后截图对照）。
- **打断（Esc）** → 立即 `cancelled`，无残留 curl / hook 进程。
- 顺带：AskUserQuestion 目前也会被挂起（手机显示「去 Mac 处理」卡），30 分钟后按设计 timedOut 交回终端——选择题作答是 11 票。

## Comments

**01 spike 结论对本票的影响（2026-11-23，协调者补）：**
- decision 格式（2.1.330 实测）：`{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}`；拒绝为 `{"behavior":"deny","message":"…"}`，message 会成为 Claude 读到的 tool_result 错误文本。hook 先答时终端框自动撤掉。
- **在电脑上作答时 hook 不会被杀**，会一直挂着。所以"已在别处作答"的**主信号**是 jsonl 出现 tool_result（终端作答后约 0.5s 写入）或 hc 状态离开 blocked，不能靠连接关闭。判定之后 bridge 给 hook 回空响应让它退出。迟到写入的 decision 会被 Claude 静默忽略，不会误答下一个确认框。
- **打断时 hook 立即收到 SIGTERM**，bridge 侧表现为连接关闭，归为 cancelled。
- 挂着的 hook 不阻塞下一个权限请求（新请求起新的 hook 进程），所以 pending 表里同一终端可能同时有多条，要按 requestId 区分。
- **关联 tool_result**：负载没有 tool_use_id。hook 触发前 130–230ms，jsonl 已写入该 tool_use。取 transcript 里最后一个还没有 tool_result、且 name 和 input 与负载一致的 tool_use，用它的 id 作关联键。
