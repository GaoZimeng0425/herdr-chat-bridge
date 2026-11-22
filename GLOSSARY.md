# GLOSSARY

> 领域术语表（single-context）。只收术语，不收实现细节。术语在拷问/设计中被真正落定时才进这里。

## 配对（Pairing）

手机端获得 bridge 连接凭证（地址 + token）的动作：Mac 菜单栏出配对二维码，手机扫码直连（R9）。**解除配对** = 手机端「断开连接」的真实语义——清配置回引导页，两端一致；重新配对即再扫一次。当前单设备（扫码=替换），多设备管理是候选 feature。

## 来源（Source）

一个会话所属的 agent 产品血统（`claude_code` / `zcode`）。会话列表同屏混排时的区分维度，以徽章呈现；协议层是 Agent 的枚举字段。

## 活会话（Live Session）

仍有一个执行宿主在场的会话；宿主退场后即为历史会话。Claude 侧宿主是 hc 终端，ZCode 侧宿主是会话进程本身。围观优先策略只作用于活会话。

## 续推（Resume）

向一个已有会话追加一轮用户输入、让该会话的 agent 继续工作的行为。区别于新建会话（首期产品范围只有续推）。

## 只通知（Notify-only）

权限确认的降级形态：手机仅展示「会话在等什么确认」，放行/拒绝动作必须在桌面端完成。与「完整远程确认」相对，触发条件是写路径技术验证失败。
**zcode 侧终审（2026-11-22，票 05）：降级开关落此档**——信号源 = `tool_usage` 观测镜像（`approval_status='requested'` 且 `status='running'`）+ 等待期 part 的 input，卡片 options 恒空（代答三路全死）；只覆盖 Desktop 驱动的会话，手机自驱回合（`-p` 缺省 yolo）永不等待。完整远程确认留待官方开放本地宿主应答面再评估。

## 排队（Queued Input）

turn 进行中收到的用户输入：harness 缓冲起来，本轮结束后才作为下一轮处理。两源同构——Claude Code 发出即写入 transcript（带 `promptSource:"queued"` 标记，消费时不重写），ZCode 经 `-p` 注入进 pendingInputId 队列（尾部有 ~10s 重叠窗口，非严格串行）。
