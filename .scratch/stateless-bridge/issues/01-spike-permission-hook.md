# 01: spike：PermissionRequest hook 实测

**What to build:** 在本机真实的 Claude Code 上回答确认流程设计依赖的几个事实，结论写回本工单，选定"阻塞式"或"通知式"实现（spec「确认流程」一节）。这是 throwaway spike，不进主线代码。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] 记录本机 Claude Code 版本
- [ ] 在一个**非 bypass 权限模式**的临时 Claude 会话里（建议开在 Herdr 终端，用 `hc read` 看屏幕）装一个只写日志的阻塞 PermissionRequest hook，触发一次工具权限请求，回答：hook 挂起期间终端里的权限框是否**同时**显示
- [ ] 在电脑上直接作答时，挂着的 hook 进程和它的连接发生了什么（被杀 / 收到信号 / 继续挂着）；jsonl 里 tool_result 何时出现
- [ ] hook 返回 allow / deny 的 decision 实际格式（对照 botbus-io/botbus-protocol 的 ClaudeHooks 中 2.1.273 的格式）
- [ ] 触发一次 AskUserQuestion：用 `updatedInput` 带原入参加 `answers` 回答是否生效；多选与自由文本的格式
- [ ] 装上 hook 之后，**已经在运行**的 Claude 会话是否立即生效
- [ ] hook 脚本连不上端点时（端口关闭），Claude 是否立即回落到终端弹框
- [ ] 从 jsonl 末尾按块往前读，遇到超大单行（base64 图片 / 长工具结果）时能否稳定切到消息边界（拿本机真实大会话文件试）
- [ ] 结论：阻塞式 or 通知式，写在本文件 `## Answer` 下；如果硬约束"终端提问框同时显示"两种方式都满足不了，停下来找用户
- [ ] 实验完把 settings.json 恢复原样（先备份）
