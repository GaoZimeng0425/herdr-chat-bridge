# 06: 计时从 jsonl 推导

**What to build:** 列表和会话里的"空闲了多久""已工作多久"可信，bridge 重启后不归零、不跳变；服务端不再存计时锚点（spec「列表与连接」，用户拍板）。

**Blocked by:** 02, 03

**Status:** ready-for-agent

- [ ] state_since 按状态从会话文件推导：working 取当前轮最后一条用户输入的时间戳；idle、done 取最后一条记录的时间戳；blocked 先取最后一条记录（10 落地后改为挂起审批的产生时刻，在 10 的验收里更新）
- [ ] 会话文件不存在时为 0，客户端不显示计时（确认两端已按 0 处理，否则补上）
- [ ] 删除服务端的锚点表及其测试；proto 里 state_since 的注释改为新语义
- [ ] 测试走 seam：写入带时间戳的 jsonl，Watch 快照里的 state_since 等于推导值；重建服务端后值不变
- [ ] swift test 全绿
