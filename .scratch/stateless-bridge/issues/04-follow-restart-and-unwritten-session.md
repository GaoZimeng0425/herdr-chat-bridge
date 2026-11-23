# 04: Claude 重启和会话文件未落盘的跟随

**What to build:** 在电脑上重启某个终端里的 Claude 之后，已经开着这个终端的设备自动清空并显示新会话；Claude 刚起、还没说过话时打开会话，它一开口消息就出现，不用退出重进（spec「状态模型」最后两条）。

**Blocked by:** 03

**Status:** ready-for-agent

- [ ] 终端的 foreground.pid 变化时，该终端每条开着的 Open 流推 reset 和新快照，推送游标指向新会话文件；与 sessionId 变化走同一条路
- [ ] 会话文件不存在时 Open 返回空快照，流保持打开；文件出现后开始推送 append
- [ ] 回归测试 2（先红后绿）：一条流开着 → 改终端 pid（新 pid 文件指向新会话）→ 另一台设备 Open → 第一条流收到 reset 加新快照
- [ ] 回归测试 4（先红后绿）：会话文件不存在时 Open → 创建文件并写一行 → 流上收到 append
- [ ] `swift test` 全绿
