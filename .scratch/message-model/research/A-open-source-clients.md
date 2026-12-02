# A. 开源 Claude-Code-over-Herdr 客户端如何建/排消息列表

调研日期 2026-12-02。克隆位置：`scratchpad/research/clones/<name>`（只读，未运行）。
"官方 herdr-bridge / Herdr: Agents on the Go"：GitHub 上 herdrdev 组织只有 herdr / herdr-app / herdr-core / layout-examples / nix，**官方手机 App（herdr.dev/mobile）不开源**，没找到名为 herdr-bridge 的官方仓库。awesome-herdr 收录的社区客户端里，选了解析 transcript 最认真的几家来读。

## 1. 一览

| 项目 | 消息来源 | 排序依据 | queued_command(steer) |
|---|---|---|---|
| **ZingerLittleBee/Heeler**（iOS，958★） | SSH 读 jsonl | **parentUuid 树选当前分支 → 按字节偏移排序** | 显示为 user 气泡，标 `.steered`；未投递的 enqueue 显示为 `.queued` 占位 |
| **kosumic/whip**（Rust 核心 + RN） | `tail -c +OFFSET -F` 读 jsonl | parentUuid 祖先链（最新叶子往上走），断链时退回文件顺序 | 显示为 user 消息，id 用 attachment uuid |
| **cobanov/herdrchat**（Apache-2.0，Expo） | SSH `tail -c +N -f` 读 jsonl + 屏幕抓取当 live 预览 | 文件顺序 | 显示为 user 消息 |
| **devswha/ovis**（web/手机） | 读 jsonl | 文件顺序（加一条 parentUuid 规则：撤回的 prompt 被重发的兄弟替换） | `origin.kind==human` 时显示为 user 回合 |
| eliasstravik/shepherdr | 读 jsonl | 文件顺序 | user；同一句话出现两次时去重 |
| KasparChen/herdr-cc-tg-bridge | 从文件尾部 tail jsonl | 文件顺序 | 产出 `queued` 事件，和 user 一样处理 |
| d-kimuson/claude-code-viewer | SDK 驱动 + 读 jsonl | 文件顺序 | **不处理**（落到 schema 兜底，不渲染） |
| delexw/claude-code-trace | 读 jsonl | parentUuid 走链 + logicalParentUuid | **当噪声丢弃**（和我们是同一个 bug） |

**结论：所有认真的 Herdr 手机客户端都把 `queued_command(commandMode=prompt)` 当用户消息，放在它在 transcript 里的位置。** 没人把它挪到回合末尾，也没人丢掉。

## 2. Heeler：最完整的参照（有一份逆向 CLI/SDK 的格式文档）

`Heeler/docs/research/claude-code-transcript-format.md`（754 行）是目前最好的二手资料。它对照了 CLI bundle 和 SDK 的 session reader（文中写作 `Eu` / `cCe` / `fCe`），关键点如下：

- **`timestamp` 只用于显示，不能当排序键**（format.md 的 envelope 表）。
- **transcript 是一棵树**：rewind、并行工具结果、compaction 都会在文件里留下不属于当前对话的记录。读取方法照 SDK：
  1. 建 uuid→record 索引，同一 uuid 以最后出现的为准；
  2. 按 `compactMetadata.preservedMessages / preservedSegment` 重接 compaction；
  3. 选叶子：非 sidechain、无 teamName、非 progress，取最新的无子节点记录；
  4. 从叶子往上走 parentUuid（带环检测）；
  5. 碰到 `compact_boundary` 就从 `logicalParentUuid` 接着走（Heeler 自己的扩展，SDK 在这里会截断）；
  6. 补回兄弟记录：同 `message.id` 但不在链上的 assistant 块，以及回答链上 tool_use 的 tool_result；
  7. **最后按字节偏移排序**：线性链下就等于链序，被保留的记录留在写入位置。
  （format.md「Current branch」节，约 159–205 行）
- **queued_command**（format.md 约 120–127 行）：`commandMode:"prompt"` 表示回合中途投递的 prompt。SDK 的规则是：**如果存在 `uuid == source_uuid` 的 user 记录，就用那条 user 记录，不用这个 attachment**（`fCe`）；并且只有在它已被投递、或后面已有回复时才转换（`uCe`/`pCe`）。`commandMode:"task-notification"` 是后台任务完成通知，不是人说的话。
- **排队全过程**（format.md「Prompt recording」第 4 条）：忙时输入，立即写一条 `queue-operation enqueue{content}`。等回合能接收时（可能几分钟后）写 `remove`，再写 `queued_command` attachment（带 `source_uuid`、`delivery_id`、enqueue 时的 timestamp）。按 ↑ 取回则写 `popAll{content}`。
- 其他记录：中断标记是 user 文本 `[Request interrupted by user(...for tool use)]`；被撤回的 prompt（首 token 前按 Esc）没有 assistant 回复，下一条 prompt 的 parentUuid 会跳过它；compaction 依次写 `compact_boundary` → attachments → `isCompactSummary` user 记录；`isSidechain` 记录永不进主链。

代码与文档一致：

```swift
// ClaudeChainResolver.swift:19-31（注释）
/// Picks the current branch out of the `parentUuid` tree ... ports the SDK reader (`Eu` and `cCe`)
/// ... The result is ordered by byte offset, which equals chain order for a linear chain
// ClaudeTranscriptProjection.swift:959-970  build(): 遍历 chain.records，
//   case .attachment("queued_command"): addQueuedCommand(record)
// ClaudeTranscriptProjection.swift:1578-1600
private mutating func addQueuedCommand(_ record: ClaudeRecord) {
    guard let queued = record.attachment?.queuedCommand, !queued.isMeta else { return }
    // A user record written for the same prompt shows it instead (SDK `fCe`).
    if let source = queued.sourceUUID, indexed[source] != nil { return }
    let entryID = "user:\(queued.sourceUUID ?? record.uuid)"
    ...  .user(ChatUserMessage(text: prompt, ..., delivery: .steered))
    // 非 human origin → 系统 notice；task-notification → 结束对应工具卡片的 notice
```

还没投递的排队消息：`waitingEnqueues`（ClaudeTranscriptProjection.swift:258-284）找出满足条件的 `enqueue`：之后既没有同文本的 typed/queued 记录，也没有被 pop/remove 取走。`addWaitingPrompts`（:1555-1576）把它们作为 `delivery: .queued` 气泡**追加到列表末尾**（只在回合开着时）。真正投递后，在 attachment 的位置出现 `.steered` 气泡，替换掉占位。

## 3. whip：同样走祖先链，规则写成文档

`whip/docs/claude-chat-view.md:42-58`：

> Delivered `queued_command` attachments become user messages using their prompt and attachment UUID. This includes steer messages sent mid-turn. Queue operations remain internal so enqueue/removal events do not duplicate the delivered message. … Projection selects the latest main leaf and follows its ancestors … A known `last-prompt.leafUuid` can select a branch … Broken links/cycles fall back to chronological main records … Sidechain bodies never enter the main transcript. Compaction boundaries retain the previous selected history through a known `logicalParentUuid` … A boundary shows one "Context compacted" notice. When Claude writes the summary, the same notice expands to show it.

实现在 `agent_transcript/claude.rs`：
- :74-77 `queued_command_prompt`；:343-344 把 queued prompt 当成 `chat` 记录，内容取 `attachment.prompt`；
- :350 `parent = history_parent.or_else(parentUuid)`；
- :603-613 compaction 的父节点优先取 `logicalParentUuid`，取不到就接到当前主链末尾；
- :667-755 `main_chain`：最新叶子往上走；断链时按 `order`（文件顺序）补齐，并剪掉已知的兄弟分支。
- 中断标记（:533-583）变成当前回合里的 warning notice，回合结果记为 Interrupted。
- 增量规则：普通追加发 delta；**分支变化时截掉受影响的后缀，再插入新 id**（文档「Projection」最后一条）。

## 4. 只按文件顺序的几家

- **herdrchat** `src/lib/transcript/parser.ts:22-24` 逐行解析；:170 依次尝试 `queuedHandback ?? queuedPrompt ?? queuedNotice`；:274-298 `queuedPrompt` 的注释写着："Claude records it only as an attachment, never as a `user` line (60 of 60 in the sample had no user line), so without this a message sent from the phone mid-turn never showed up" ——**和我们的 bug 一模一样，它们当作 #77 修掉了**。进行中的回复是从 pane 屏幕抓出来的，用 `LivePreviewBubble.tsx`（故意显示得更暗）放在回复将要落下的位置，真实回合写进 transcript 后替换它。
- **ovis** `server/claude-transcript.ts`：:636-641 只认 `queued_command && commandMode==="prompt" && origin.kind==="human"`，push 一个 user 回合；:615 `isCompactSummary` 变成 `compact` 部件；:576-586 `pushPrompt`：新 prompt 的 parentUuid 等于上一个"未答 prompt"的 parent 时（即撤回后重发），删掉旧的那条。
- **shepherdr** `core/chat-log.js:1154-1161` 把 queued_command 当 user 处理，task-notification 另走一条路；:909-915 去重：中途已经吸收的这句话，回合被停时会被交还并再记一次，10 分钟内同文本、中间没有回复的只显示一次。
- **herdr-cc-tg-bridge** `src/transcript.ts:112-117`：先丢掉 `isSidechain`，再把 queued_command 变成 `{kind:"queued"}`，`session.ts:143` 和 user 同样处理。

## 5. 反例

- **claude-code-trace** `specs/01-parser-pipeline.md:259` 明确写着 queued_command attachment 落进 classify() 的通用 role-less 丢弃分支，被当成 noise。它只考虑了 task-notification 的情况，steer prompt 因此一起丢了。树的部分倒做得对：`parser/session.rs:150-235` 用 leafUuid 提示（只在它仍是叶子时才信）或"最后一个非 sidechain 叶子"作为起点往上走；遇到 `logicalParentUuid` 成环或 uuid 断档，就退到"文件中更早、未在链上的最近一条"。
- **claude-code-viewer**：不处理 queued_command。live 用的是 virtual message：本地先插一条假 user，`shouldRemoveVirtualMessage.ts:8-10` 看到有 `timestamp >= sentAt` 的真 user 就删掉。导出时（`ExportService.ts:430`）按 timestamp 排序。整体是文件顺序。

## 6. 记录样例（文本已替换）

```json
{"type":"queue-operation","operation":"enqueue","timestamp":"…","content":"<文本>"}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_X",…}]},"uuid":"U1","parentUuid":"A1"}
{"type":"queue-operation","operation":"remove","content":"<文本>"}
{"type":"attachment","uuid":"Q1","parentUuid":"U1","attachment":{"type":"queued_command","commandMode":"prompt",
  "origin":{"kind":"human"},"prompt":"<文本>","source_uuid":"…","delivery_id":"…"}}
{"type":"assistant","uuid":"A2","parentUuid":"Q1","message":{"id":"msg_Y","content":[{"type":"thinking",…}]}}
```
attachment 在链上（有 uuid/parentUuid），下一条 assistant 挂在它下面。所以按链序或按文件序，它都排在被 steer 的那段工具结果之后、新一轮思考之前。

## 7. 对重设计的启示

1. **排序键 = 当前分支（parentUuid 树）+ 字节偏移**，不用 timestamp。线性会话里它就等于文件顺序，所以"文件顺序"大体没错。真正要补的是：rewind/撤回分支的剔除、并行 tool_result 的兄弟补回、compaction 经 `logicalParentUuid` 续接。
2. **queued_command(prompt, human, !isMeta)** 是用户消息，留在原位，id 用 `source_uuid ?? uuid`；如果存在 uuid==source_uuid 的 user 记录，就以 user 记录为准（SDK 去重规则）。`task-notification` 和非 human origin 降级为 notice，或用来结束对应的工具卡片。
3. **排队态由 `queue-operation` 推导**：enqueue 之后没有投递、没有被 pop → 在末尾显示"排队中"占位；投递后在 attachment 位置显示正式气泡，替换占位（Heeler 的模型）。`queue-operation` 本身不出气泡，避免重复。
4. 中断标记、API 错误、compaction 要显示成 notice，不能静默跳过；`isSidechain` 一律不进主列表。
5. live：这些客户端都**没有 delta 流**，history 就是唯一真相。进行中的内容只是 transcript 尾部之后的一块临时预览，落盘后被替换。分支变化时按 whip 的做法截掉后缀重插，不要无条件追加。
