# 12: 读屏兜底，改写技术方案 §6

**What to build:** hook 覆盖不到的终端弹框（例如信任文件夹）出现时，手机上仍能看到屏幕原文，能解析出选项时可以直接按键作答，不会被卡住；技术方案文档与新架构一致（spec「确认流程」兜底一条）。

**Blocked by:** 10

**Status:** ready-for-agent

- [ ] hc 状态为 blocked 且没有对应的挂起审批时，推 prompt.shown（屏幕兜底类）：屏幕原文，能解析出选项时附带选项；作答时服务端翻译成 hc keys
- [ ] 读屏解析作为独立模块加测试，未知格式退回到只显示屏幕原文，不报错（AGENTS.md 易碎逻辑规则）
- [ ] ReadScreen 不再返回 UNIMPLEMENTED
- [ ] 测试走 seam：fake hc 报 blocked 且无挂起审批 → 流上收到屏幕兜底类 prompt；作答 → fake hc 收到对应按键
- [ ] docs/技术方案.md：第 4 节补"服务端无共享游标、翻页游标在客户端"；第 6 节改为"PermissionRequest hook 为主、读屏兜底"，写明禁止 claude -p 续推；HANDOFF 现状表同步
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。
