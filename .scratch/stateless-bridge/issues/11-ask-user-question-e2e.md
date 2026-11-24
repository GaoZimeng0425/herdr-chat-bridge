# 11: 选择题端到端

**What to build:** Claude 问"选哪个方案"时，设备上看到全部问题和选项（含说明），能单选、多选或直接输入文字作答；任一端作答后其他设备撤卡，行为与权限审批一致（spec「确认流程」）。

**Blocked by:** 10

**Status:** done（2026-11-24，真机验收通过）

- [x] PermissionRequest 中 tool_name 为 AskUserQuestion 时，prompt.shown 携带结构化的问题列表（问题、header、选项 label 与说明、是否多选）
- [x] AnswerPrompt 支持选择题载荷：问题下标到所选 label 列表，或自由文本；服务端按 01 实测的格式翻译（阻塞式为 updatedInput 带原入参加 answers；通知式为按键序列）
- [x] 测试走 seam：POST AskUserQuestion 负载 → shown 带问题结构 → 作答 → hook 响应体里 answers 映射正确（多选用 ", " 连接）；自由文本作答
- [x] Android、iOS：选择题卡片（多问题、多选、自由文本输入），按 DESIGN.md 用标准件，缺的先补表
- [x] proto（如需扩展）、Android、iOS 同一个 commit
- [x] 真机验收：手机上回答一个多选问题，Claude 收到的答案正确，终端里的提问框消失
- [x] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## 实施记录（2026-11-24）

- **proto**：`AnswerPromptRequest.answer` 加 `QuestionAnswer question = 5`（`repeated QuestionResponse{index, labels, text}`，每题恰一条、labels 与 text 二选一）；`QuestionPrompt/Question/QuestionOption` 沿用 10 票预留。字段号 6 留给 12 票 ScreenAnswer。
- **服务端**（`AskUserQuestion.swift`，易碎逻辑独立模块）：hook 负载 tool_name 为 AskUserQuestion → 挂成选择题卡（问题、header、选项 label+说明、multiSelect）；**形状认不出（问题原文缺失/重复——answers 以它为键；选项缺 label/重复；questions 空）→ 不挂卡、hook 立即空响应交回终端**（挂成权限卡会让手机「批准」出一个没有 answers 的 allow，Claude 拿不到答案）。作答校验（漏答、重复/越界下标、单选多给、label 不在选项、选项与文字同给或都空、载荷类型对不上卡）→ INVALID_ARGUMENT 且确认仍挂着；合法 → `decision: allow + updatedInput = 原入参 + answers{问题原文: 答案}`，多选按**选项顺序** `", "` 连接（与点选顺序无关），自由文本原样。生命周期（answered / answeredElsewhere / cancelled / timedOut、新流补推、blocked 计时）与 10 票共用 `PendingApprovals`，零新增。
- **客户端**：kit（iOS 共用）与 Android 各一份作答草稿 `QuestionDraft`（单选替换、多选切换、选项与文字互斥、答全才 `responses` 非空、分页 `page/previous/next`），两端同测。作答带**卡片自己的 requestId**（点击与换卡之间不串到下一条确认；工具权限卡同修）。
- **UI（两处真机验收时用户拍板）**：① 选择题**分页一次一题**，标题行右上角「‹ 1/2 ›」翻页，底部键非末题「下一题」（本题答了才可点）、末题「提交」（全答才可点）；② **确认卡（选择题与工具权限）盖住 Composer**，推翻 chatv2 04 票「停靠 Composer 上方、输入栏常驻」——挂起期间无输入栏与停止键，草稿 per-terminal 持久化卡撤后原样回来；Composer 的 blocked 分支（禁发/等待确认中…占位）随之删除。DESIGN.md：新增 `question-panel` 行、`confirm-choice 14dp` / `tag 7dp` / `question-scroll-max 380dp` token（Theme.kt / Theme.swift 同 commit），确认段与 `confirm-panel` 行改写。Android 抽 `ConfirmShell`（标题行带 trailing 槽）+ 复用 `ConfirmChoice`。
- **测试**：`QuestionAnswerTests`（seam：fake hc + 临时 claude 目录 + loopback gRPC + hook 端点 + 真 curl）——shown 带问题结构；选项作答 → updatedInput（多选按选项序）；自由文本原样；7 类非法作答 INVALID_ARGUMENT 后合法作答仍生效；权限卡拒收选择题载荷；jsonl 写 AskUserQuestion 的 tool_result → answeredElsewhere + hook 空响应；4 种认不出形状 → 不挂卡、hook 空响应。变异检查：去掉选择题分支 → seam 测试红。kit `QuestionDraftTests` 11 条、`ProtoMappingTests` 选择题映射；Android `QuestionDraftTest` 11 条、ProtoMapping；Roborazzi 新基线 `QuestionPanelKt.DockedQuestionPreview`，`DockedConfirmPreview` 重录（去掉输入栏）。门禁：swift test 198 + 57 全绿；Android `testDebugUnitTest` 175 全绿（含截图 verify）；iOS xcodebuild 通过。`/code-review` 两轴已过（修复见 c507a11）。
- **评审未采纳**：客户端 `QuestionResponse` 改 sealed（Choices/Text）——形状照搬 proto、服务端已校验；Swift `QuestionDraft` 用 `mutating`——值类型惯用写法。
- **全量 swift test 偶发**：并行 tab 编译高负载下 HcAgentSourceTests / RecoveryDisciplineTests 计时类用例偶红（本票未碰这些文件），重跑全绿。

## 真机验收（2026-11-24，部署分支 c507a11 + 装 debug APK）

临时 `--permission-mode default` Claude 开在 Herdr 终端（scratch 目录）：
- 两题选择题（颜色单选 / 水果多选）挂起时终端提问框与手机卡**同时**显示；手机选「绿」+「橙子、苹果」（倒序点）提交 → 日志 `answered`，终端 `Allowed by PermissionRequest hook`、提问框消失，Claude 复述 `"选哪种颜色？"="绿"`、`"要哪些水果？"="苹果, 橙子"`，手机撤卡、输入栏恢复。
- 用户拍板后（3b167a9 APK）：分页卡翻页/下一题/提交正常；单题选择题与随后的 Bash 权限卡都**盖住输入栏**，手机提交/批准 → `answered`、`done.txt` 已建、撤卡后输入栏回来。
