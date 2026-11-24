# 12: 读屏兜底，改写技术方案 §6

**What to build:** hook 覆盖不到的终端弹框（例如信任文件夹）出现时，手机上仍能看到屏幕原文，能解析出选项时可以直接按键作答，不会被卡住；技术方案文档与新架构一致（spec「确认流程」兜底一条）。

**Blocked by:** 10

**Status:** done（2026-11-24，真机验收通过）

- [x] hc 状态为 blocked 且没有对应的挂起审批时，推 prompt.shown（屏幕兜底类）：屏幕原文，能解析出选项时附带选项；作答时服务端翻译成 hc keys
- [x] 读屏解析作为独立模块加测试，未知格式退回到只显示屏幕原文，不报错（AGENTS.md 易碎逻辑规则）
- [x] ReadScreen 不再返回 UNIMPLEMENTED
- [x] 测试走 seam：fake hc 报 blocked 且无挂起审批 → 流上收到屏幕兜底类 prompt；作答 → fake hc 收到对应按键
- [x] docs/技术方案.md：第 4 节补"服务端无共享游标、翻页游标在客户端"；第 6 节改为"PermissionRequest hook 为主、读屏兜底"，写明禁止 claude -p 续推；HANDOFF 现状表同步
- [x] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## 实施记录（2026-11-24，merge e97b1f4）

- **实测样本**：信任文件夹框（Claude Code 2.1.331）hc 状态 `{state: blocked, kind: permission, msg: "trust this folder"}`，选项**无编号**：`❯ No, exit` / `Yes, I trust this folder`（默认光标在 No）。存为 `Tests/HerdrBridgeKitTests/Fixtures/screens/trust-folder.txt`（路径脱敏）；带编号权限框按已知样式手写 `bash-permission.txt`（本机装了 hook，真权限框会被 hook 接走，不便抓）。hc `terminal.read` 返回 `{text, how, complete}`；`terminal.keys` 先等约 3 秒无人打字再按。
- **proto**：`AnswerPromptRequest.answer` 加 `ScreenAnswer screen = 6`（选项下标；5 给了 11 票的 QuestionAnswer）；`ReadScreen` 透传 `terminal.read`（`lines` = 屏幕之上带几行历史，0 = 只要可见屏），不再 UNIMPLEMENTED。
- **`ScreenPromptParser`**（易碎逻辑独立模块 + 6 条测试）：取最靠下的「❯ 文字」行为光标项，同列相邻为兄弟项、更深缩进为折行（跳过）、空行或更浅即结束；编号全无或从 1 连续，否则 nil；剥盒线 `│`。`keys(toSelect:)` = 从光标上下移 + `enter`。`tidyScreen` 去行尾空白与首尾空行。
- **`PendingApprovals`**：屏幕兜底条目与 hook 条目同表（`Kind .hook(continuation) / .screen`）。hc blocked 且该终端无任何挂起 → `screenFallbackDelay`（2s）后读屏挂卡（认不出选项也挂，只给原文）；结束信号：设备作答（answered）、hc 离开 blocked（answeredElsewhere，沿用 1.5s 宽限）、同终端 hook 到达（cancelled，让位结构化卡，按键中的也撤）。作答：重读屏幕 → 选项一致才按键（光标以重读为准），不一致 → answeredElsewhere + ABORTED、不按键；按键失败 → UNAVAILABLE，卡保留可重试（期间已离开 blocked 则补判）。答完冷却 `screenAnswerCooldown`（8s）才再兜底（防按键/状态延迟重复弹卡，按键没生效则到点重新兜底）；读屏失败 `screenReadRetry`（10s）重试。hook 条目结束时终端仍 blocked（超时交回终端、11 票认不出的 AskUserQuestion 交回终端）→ 读屏接手。seam `TerminalScreen`（`HcClient` 实现）。
- **客户端**：kit `PromptContent.screen(text:options:)` + `answerScreen`；iOS `ScreenChoiceBody`、Android `ScreenChoices`（ConfirmPanel 内，`ConfirmShell` 外壳），屏幕原文等宽限高（新 token `screen-scroll-max` 160，`S.screenScrollMax` / `Theme.screenScrollMax`）、默认贴底，选项竖排全宽 `ConfirmChoice`；作答 requestId 取自卡片（对齐 11 票）。DESIGN `confirm-panel` 行补读屏兜底形态。Roborazzi 新增 `ConfirmPanelKt.DockedScreenConfirmPreview` 基线。
- **测试**：`ScreenFallbackTests` 10 条（seam：fake hc 新增 `FAKE_SCREEN_FILE` 现读屏幕、按键记账本）——blocked 无挂起 → 流上收到屏幕兜底卡、作答 → fake hc 收到 `down enter`、二次作答 ABORTED；认不出 → 只有原文、作答 INVALID_ARGUMENT；屏幕变了 → ABORTED 不按键；电脑上移过光标 → 按键以重读为准（`up enter`）；离开 blocked → answeredElsewhere；hook 到达 → 兜底卡 cancelled；hook 挂着不兜底；答完冷却期不重复弹卡；按键失败卡保留；ReadScreen 透传。变异检查：去掉重读核对、去掉 hook 让位各自变红；冷却测试先红后绿。门禁：swift test 214 + 58 全绿；Android `testDebugUnitTest` 176 全绿；iOS xcodebuild 通过；`/code-review` 两轴已过。
- **评审未采纳**：三端 `answerScreen` 与 `answerPermission` 形似（rebase 后已收进 11 票的共用 `answer(requestId, send:)`，剩 service 层各一个方法，按载荷类型分开可读性更好）；`ChatSource.readScreen` 与 `TerminalScreen` 签名相近（前者多一层 agent 校验与错误映射，两层职责）；hc 断线时屏幕兜底卡靠下一次 observe 收尾（与 hook 卡同语义）。ChatScreen.kt 836 行超 800 是存量（main 833），本票只加 3 行。
- **与 11 票并行**：后合并方 rebase，PendingApprovals 的作答分派并入 11 票的 `decision(for:answer:)`；客户端按 11 票真机验收定的「确认卡盖住 Composer」与卡片自带 requestId 重做。

## 真机验收（2026-11-24，部署 981ec16 + 装 debug APK）

临时 Claude 起在未信任的 scratch 目录（验后已删）：
- 弹出信任框 → bridge 2s 后「读屏兜底 t1cn，选项 2 个」；手机 Inbox「需要你 · 待确认」，会话页确认卡「终端在等你选择」+ 屏幕原文（贴底）+「No, exit」「Yes, I trust this folder」两键，卡盖住输入栏。
- **手机点「Yes, I trust this folder」** → 日志 `answered`，终端信任通过进入 Claude 输入框（idle），手机撤卡、输入栏恢复，无重复弹卡。
- **电脑终端作答**（`hc keys down enter`）→ `answeredElsewhere`，手机撤卡（前后截图对照）。
