# 04: 聊天写路径与透传——Send/Interrupt/Label/AnswerPrompt

**What to build:** 四个 unary 透传到 hc（terminal.send / terminal.interrupt / terminal.label / terminal.keys），错误语义换成 gRPC 状态码（no_such_terminal、not_an_agent、hc 不可达等对齐现有 ack error code 清单）。发送后 Claude 的回复通过 03 的 Open 流长出来——写路径的验收依赖读路径可见。

**Blocked by:** 03

**Status:** ready-for-agent

- [ ] 测试客户端发消息 → claude 回复实时出现在同终端 Open 流（对真 hc 端到端一次）
- [ ] interrupt 对正在工作的会话生效（真 hc 验证一次）
- [ ] label 设置/删除（空=删）→ Mac 侧 hc 能读到同一份（v1.1 惯例复验）
- [ ] 错误 terminal、hc 不可达的拒绝语义各有测试，状态码清单对齐 spec
