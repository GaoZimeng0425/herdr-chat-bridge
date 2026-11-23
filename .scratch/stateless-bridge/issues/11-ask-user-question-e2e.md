# 11: 选择题端到端

**What to build:** Claude 问"选哪个方案"时，设备上看到全部问题和选项（含说明），能单选、多选或直接输入文字作答；任一端作答后其他设备撤卡，行为与权限审批一致（spec「确认流程」）。

**Blocked by:** 10

**Status:** ready-for-agent

- [ ] PermissionRequest 中 tool_name 为 AskUserQuestion 时，prompt.shown 携带结构化的问题列表（问题、header、选项 label 与说明、是否多选）
- [ ] AnswerPrompt 支持选择题载荷：问题下标到所选 label 列表，或自由文本；服务端按 01 实测的格式翻译（阻塞式为 updatedInput 带原入参加 answers；通知式为按键序列）
- [ ] 测试走 seam：POST AskUserQuestion 负载 → shown 带问题结构 → 作答 → hook 响应体里 answers 映射正确（多选用 ", " 连接）；自由文本作答
- [ ] Android、iOS：选择题卡片（多问题、多选、自由文本输入），按 DESIGN.md 用标准件，缺的先补表
- [ ] proto（如需扩展）、Android、iOS 同一个 commit
- [ ] 真机验收：手机上回答一个多选问题，Claude 收到的答案正确，终端里的提问框消失
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。
