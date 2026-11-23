# 10: 权限审批端到端（tracer bullet）

**What to build:** Claude 要执行工具需要批准时，所有开着这个会话的设备弹出确认卡片，显示它要做什么；电脑终端里同时弹框；手机、平板、电脑任一端作答，Claude 照此继续，其他设备的卡片随即撤掉（spec「确认流程」）。

**Blocked by:** 01, 03, 09

**Status:** ready-for-agent

- [ ] proto：ChatPrompt 扩展为带 requestId 和三类内容（工具权限 / 选择题 / 屏幕兜底）的结构，本票只实现工具权限；新增 prompt.resolved（answered、answeredElsewhere、timedOut、cancelled）；PromptOption 的 keys 不再下发
- [ ] AnswerPrompt 改为按 requestId 作答，载荷为批准或拒绝；服务端翻译成 hook decision（阻塞式）或按键（通知式，按 01 结论）
- [ ] 服务端挂起审批表只在 actor 内写，作答时原子取出并删除；对已处理的 requestId 再次作答返回"已被处理"错误码，无副作用
- [ ] 结束信号任一出现即 resolved 并广播：设备作答、hook 连接关闭、jsonl 出现该工具调用的 tool_result、hc 状态离开 blocked、超时
- [ ] 新打开的 Open 流在首个快照之后补推仍挂起的 prompt.shown
- [ ] 06 里 blocked 的计时改为挂起审批的产生时刻
- [ ] 测试走 seam：POST 权限负载 → 两条流都收到 shown → 一条流作答 → hook 响应体为对应 decision、两条流都收到 resolved → 第二次作答返回已处理；hook 连接断开触发 resolved；tool_result 触发 resolved；新流补推
- [ ] Android、iOS：卡片按新结构渲染（工具名加入参摘要），作答按 requestId，收到 resolved 撤卡，作答失败给出提示；两端 blocked 判定都以挂起的 prompt 为准
- [ ] proto、生成码、Android、iOS 同一个 commit
- [ ] 真机验收：手机和电脑同时可见确认；手机批准后 Claude 继续、终端里的框消失；电脑上作答后手机撤卡
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。
