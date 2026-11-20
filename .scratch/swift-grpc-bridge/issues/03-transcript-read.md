# 03: 聊天读路径——resolver/reader/normalize 移植，Open/History 出真数据

**What to build:** 移植会话解析与 jsonl 增量读取链路：resolveSession（pid → sessionId → projects glob，不拼目录名）、TranscriptReader（字节偏移增量 + 半行缓存 + 截断视为重写）、normalize（assistant 按 message.id 合并多行 block、thinking 跳过、user 只认字符串 content、tool_result 按 tool_use_id 回挂、isSidechain 与未知类型静默跳过、坏行跳过）。ChatHub（per-terminal reader + 会话切换监听 + fs.watch/轮询兜底，最后订阅者离开即拆）接进 ChatService.Open 流：首条快照 + 增量 append/update/reset。History 分页可用。

**Blocked by:** 02

**Status:** ready-for-agent

- [ ] jsonl fixtures 驱动的移植测试全绿（fixtures 文件从现有 bridge 测试复用；半行/截断重写/多块合并/tool_result 回挂/未知类型跳过逐条对齐 bun 测试清单）
- [ ] 对真终端 Open：首条快照与现有 bridge `--chat` 输出逐条一致（人工对拍一次并记录）
- [ ] 会话切换（/clear、/resume）→ Open 流上推 reset 事件
- [ ] jsonl 增量落盘 → Open 流实时收到 update/append（块级粒度，对齐 Android 现有 UI 手感）
- [ ] History：before 游标分页 + hasMore 语义测试
