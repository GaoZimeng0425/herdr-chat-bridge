# 03: 聊天读路径——resolver/reader/normalize 移植，Open/History 出真数据

**What to build:** 移植会话解析与 jsonl 增量读取链路：resolveSession（pid → sessionId → projects glob，不拼目录名）、TranscriptReader（字节偏移增量 + 半行缓存 + 截断视为重写）、normalize（assistant 按 message.id 合并多行 block、thinking 跳过、user 只认字符串 content、tool_result 按 tool_use_id 回挂、isSidechain 与未知类型静默跳过、坏行跳过）。ChatHub（per-terminal reader + 会话切换监听 + fs.watch/轮询兜底，最后订阅者离开即拆）接进 ChatService.Open 流：首条快照 + 增量 append/update/reset。History 分页可用。

**Blocked by:** 02

**Status:** done

- [x] jsonl fixtures 驱动的移植测试全绿（fixtures 文件从现有 bridge 测试复用；半行/截断重写/多块合并/tool_result 回挂/未知类型跳过逐条对齐 bun 测试清单）
- [x] 对真终端 Open：首条快照与现有 bridge `--chat` 输出逐条一致（人工对拍一次并记录）
- [x] 会话切换（/clear、/resume）→ Open 流上推 reset 事件
- [x] jsonl 增量落盘 → Open 流实时收到 update/append（块级粒度，对齐 Android 现有 UI 手感）
- [x] History：before 游标分页 + hasMore 语义测试

## Comments

- 2026-11-21 完成。交付物（`HerdrBridgeKit/`，`swift test` 96/96）：
  - `TranscriptModels.swift`（内部 ChatMsg + toProto 映射单点）、`Normalize.swift`（normalizeRecords/stripSystemTags/toolSummary/resultPreview）、`TranscriptReader.swift`（字节偏移/半行/截断重写/diff）、`SessionResolver.swift`（resolveSession + watchSession 轮询版）、`ChatHub.swift`（per-terminal entry + 会话切换 + vnode watch/轮询兜底 + 最后订阅者拆）、`HcChatSource.swift`（ChatSource 真实现）、`Sources/herdr-chat-dump/`（对拍/排障小工具，`swift run herdr-chat-dump <t>`）。
  - 测试：Normalize 9 + TranscriptReader 6 + SessionResolver 5 + ChatHub 7 + HcChatSource loopback 4 + LiveChat 1（env 门控）+ 02 票 64。fixtures 复用 `bridge/test/transcript/fixtures/session-sample.jsonl`（路径引用，cutover 时随 08 票搬家）。
- **live 验证记录（2026-11-21，真 hc + 真 ~/.claude + 真 claude 探针）**：`HC_LIVE=1 swift test --filter LiveChatTests` 绿（11.4s）——空会话快照 → 发消息 → **重开流** → 快照 + append(assistant) 实时到达 → `/clear` → 同流 reset + 新快照（按订阅 limit 同参截断）。
- **人工对拍记录（2026-11-21，探针 t18r 两轮对话）**：`bun run src/main.ts --chat t18r` 与 `swift run herdr-chat-dump t18r` 输出逐条一致——4 条消息（user「请回复：第一句收到」/assistant 两行文本「收到。\n\n有什么需要我做的？」/user 第二句/assistant「第二句也收到。」），proto 快照同 4 条 more=false。
- **语义拍板（live 排障得出，03+ 票要知道）**：**claude 的 jsonl 在首条消息后才落盘**。agent 终端但 jsonl 未落盘时，Open 对齐 bun 的「空会话页」语义（空快照 + 不建订阅）而非 NOT_FOUND；客户端发完第一条消息需重开 Open 才有历史（bun 手机端同缺口，05/06 票可做自动重开增强）。NOT_FOUND 只保留给「终端不存在 / 无 status」。
- 有意偏差 bun 的三处：①watchSession 用轮询（bun watchFile 本就是 stat 轮询，interval 即防抖；**附带修掉 bun 的卡死缺陷**：bun 在 /clear 后新会话 jsonl 未落盘时先更新 sessionId，落盘后因 sessionId 相同被跳过、卡死在旧 reader 永不 reset；轮询版 key 含 transcriptPath，落盘后能换 reader 推 reset——08 票 cutover 对拍时勿把 bun 卡死行为当基准）；②TranscriptReader 的 diff 用结构相等（ChatMsg Equatable）替代 JSON.stringify（值语义等价）；③半行缓存按字节（Data）而非字符串——跨 chunk 多字节 UTF-8 更正确。其余逐条对齐：limit/more、before 游标、hasMore、tool_result 迟到回挂、同 message.id 合并、reset 顺序。
- 04 票注意：`HcChatSource.send/interrupt/answerPrompt` 目前抛 UNIMPLEMENTED（占位），04 票接 `hc.request("terminal.send"/"terminal.interrupt"/"terminal.keys")` 并补 requireAgent 语义（get+status 校验，与 open 同款）。
- 踩坑（CLI 工具开发）：顶层 `Task {}` + `semaphore.wait()` 卡死（主线程等待堵死调度）——用 `dispatchMain()` + 显式 `exit(0)`；stdout 重定向全缓冲，print 后要 fflush。
- **2026-11-21 两轴 code-review（并行 sub-agent，均亲跑 swift test）**：Standards 轴初判 fail（P1 + 2×P2 + 3×P3）、Spec 轴 pass-with-findings（6×P3）——**已全部处置**（hermetic 97/97 五连绿 + live 复跑 4/4）：
  - **Standards P1（History 负 limit 裸 Range 崩进程，远程输入可触发）**：`ChatHub.history` 入口 clamp（bun slice 同输入给空页）。
  - **Standards P2×2 + Spec P3-4/5（poll/会话切换 spawn Task 推事件无跨 delta 顺序保证；open→subscribe 间隙丢增量）**：ChatHub 的 poll/handleSessionChange 改 async、emit 逐事件顺序 await（02 票纪律）；新增原子 `openAndSubscribe`（建 entry + 快照 + 注册 listener 单次 actor 调用完成，HcChatSource 改走它）；`HubEvent.reset` 携带新会话全量消息（广播 reset+新快照中间无挂起点，并发事件插不进来）。
  - **Spec P3-1（History「会话未打开」误报 no_such_terminal）**：终端不存在 → NOT_FOUND；存在但会话未打开/未落盘 → INVALID_ARGUMENT（对齐 bun bad_request）；`ChatSource.history` 协议加 throws。
  - **Spec P3-2（proto int32 表达不了「未传 limit」→ 全量首推风险）**：ChatService 层 Open/History limit≤0 取默认 50（对齐 bun historyLimit）。
  - Standards P3：dump 死 semaphore 删除；withServer catch 补 agents.stop()；reset 挂起点随 P2 一并消除。Spec P3-6：watchSession null 回调补钉住测试。Spec P3-3 即上文偏差①附带的 bun 缺陷记录（已补记）。
