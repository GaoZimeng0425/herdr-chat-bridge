# C. 本机 transcript jsonl 实测（parentUuid 链 / queued_command / 排序）

样本：`~/.claude/projects/*/*.jsonl` 按 mtime 最新的 15 个非 sdk 会话（跳过 `claude-mem-observer`、`entrypoint=sdk-cli`），共 73,659 行，其中带 uuid 的 38,706 行；CC 版本 2.1.333。脚本只读，放在 scratchpad/research/{analyze,an2,an3,an4,an5}.py，原始统计在 res.json / res2.json / res3.json。正文已脱敏：uuid 只留前 8 位，文本一律换成 <文本>。

## 1. 哪些行带 uuid / parentUuid

| type | 行数 | uuid | parentUuid=null | 备注 |
|---|---|---|---|---|
| user | 10,906 | 全有 | 0 | |
| assistant | 15,746 | 全有 | 0 | 其中 3,427 行是 `model:"<synthetic>"`、`isVirtual:true` 的 tool_use（REPL 内部调用） |
| attachment | 9,970 | 全有 | 14 | 14 个 null 都是会话开头的 `hook_success`，即链根 |
| system | 2,084 | 全有 | 9 | 9 个 null 都是 `compact_boundary`，另带 `logicalParentUuid` |
| queue-operation / mode / permission-mode / session-owner / last-prompt / ai-title / api-request* / file-history-* / atis-latch / agent-name 等 | 约 3.3 万 | **无** | — | 元数据行，不进链 |

主文件里 `isSidechain=true` 为 0：子 agent 的记录在单独文件里，不混进主文件。

## 2. 链的完整性，以及文件顺序和链顺序的关系

- 38,683 行的 parentUuid 都指向**文件里更早的行**。指向后面的行：0；指不到任何行：0；uuid 重复：0。剩下 23 行是根（14 个开头的 hook_success，9 个 compact_boundary）。
- 有 32,914 行（85%）的父就是"上一条带 uuid 的行"，另外 5,769 行不是。
- 从最后一行沿 parentUuid 回溯（碰到 compact_boundary 改走 `logicalParentUuid`，共跨过 9 次，目标全都存在），得到的链在文件中的位置**严格递增**，非单调步数为 0。也就是说，链序始终是文件序的一个子序列，两者从不倒序。
- 问题出在**链不覆盖全部行**：链长 31,280，uuid 行 38,706，有 7,426 行不在链上：

| 链外行 | 数量 | 原因 |
|---|---|---|
| att:hook_success | 5,412 | 父是 tool_use，和 tool_result 是兄弟。tool_result 的 parentUuid 直接指 tool_use，跳过了 hook 行 |
| user:tool_result | 1,020 | 并行或流式工具：同一 message.id 拆成多行 tool_use，每个 result 挂在自己那行 tool_use 下，只有最后一个在主干上 |
| att:poll_events | 901 | 同 hook_success，是 tool_use 的兄弟 |
| asst:tool_use | 41 | 并行 tool_use 的中间行 |
| user:str 6、user:text 1、asst:thinking 1 | 8 | **rewind/编辑造成的废弃分支** |
| 其它 hook_* / command_permissions / informational | 约 40 | 兄弟挂载 |

- 分叉点一共 4,809 个，形态如下：`tool_use → hook_success / tool_result` 3,761 个；`tool_use → tool_use / tool_result` 1,008 个（并行工具）；`tool_use → poll_events / tool_result` 32 个；`turn_duration|away_summary|user:text → user:str / user:str` 4 个（rewind）。

**结论**：只取"叶子回溯的单链"会丢掉兄弟挂载的 tool_result 和 hook 行，所以要么按文件序，要么按"链 + 兄弟回收"来取。另一方面，单纯按文件序会把 rewind 的废弃分支也显示出来。

### 例 A：并行或流式 tool_use 交错（bb1af4a5）

```
7118 asst:tool_use mid=…yV4  f705b9b2 ← dbd755e2
7119 asst:tool_use mid=…yV4  8335907f ← f705b9b2
7120 asst:tool_use mid=…yV4  d0ef096f ← 8335907f
7121 user:tool_result        7027d448 ← f705b9b2   (result 挂回第 1 个 tool_use)
7122 asst:tool_use mid=…yV4  d9b63738 ← 7027d448   (同一 message.id，父却是 tool_result)
7123 user:tool_result        67c47a74 ← 8335907f
```

### 例 B：rewind 分支（d90ce717）

```
29004 sys:turn_duration 195726cd
29005 user:str          639bbdd9 ← 195726cd   ┐ 废弃分支
29008-29011 asst/tool_result/user:text  ……     ┘ (4 分钟后被回退)
29012 user:str          5bd2a3f4 ← 195726cd   ← 新分支，主干从这里继续
```

一共找到 4 组这样的分支：父相同，两行 user:str 的 content 不同，promptId 也不同；其中 3 组里旧的那行没有子行（用户发出后马上回退或改写）。按文件序显示时，这些废弃提问会被错误地留在列表里。

### 例 C：压缩（bb1af4a5）

`3207 sys:compact_boundary e312b646 ← null`（logicalParentUuid 指向压缩前的最后一行），后面跟着 `isCompactSummary` 的 user:str。9 个压缩全是这个形态。压缩之后链被物理切断，要靠 logicalParentUuid 才能接回旧历史。

## 3. queued_command（steer 插话）

一共 173 条，全部是 `type:"attachment"`，有 uuid 和 parentUuid，**全部在主干链上**（链外行里没有一条是它）。

| commandMode | origin.kind | 其它字段 | 数量 |
|---|---|---|---|
| prompt | human | `humanTurn:true`、`source_uuid`、`delivery_id`；行上有 `renderedRole:"system"` | 107 |
| task-notification | task-notification / 缺省 | `rowSource:"hook"|"recorded"`、`isMeta:true`、`renderedInHumanTurn` | 66 |

- **父行**：user:tool_result 121、queued_command 22（连发多条时串成一串）、poll_events 13、async_hook_response 11、其它 6。插话落在 tool_result 之后、下一轮 assistant 之前。
- **子行**：assistant(thinking/tool_use/text) 87、environment 28、queued_command 22、instructions/deferred_tools_record 等 36。
- **下一条 assistant 的 parentUuid**：87 条直接指向这条 queued_command，其余经由它的 attachment 子行（environment、prompt_snapshot、deferred_tools_record 等）间接连上。也就是说，后续回复在链上都是这条插话的后代。
- **时间戳**：attachment 的 `timestamp` 是**入队时刻**（用户敲回车的时间），不是吸收进对话的时间，因此比前面的 tool_result 早，最多早约 24 秒。在 uuid 行的时间倒退里，queued_command 一共占 173 次。
- **和 queue-operation 的对应关系**：155 条 queued_command 前面都有 `enqueue`（content 相同）和 `remove{reason:"absorbed_mid_turn", commandUuid}`，其中 157 条 remove 的 commandUuid 能对上 queued_command 的 `source_uuid` 或 `uuid`。另有 80 次 enqueue 之后出现的是普通 user:str 行，也就是 idle 时出队，成了一个正常回合。只有 3 条 queued_command 的文本另外以 user 行出现过，所以基本可以认为**插话只有 attachment 这一种形态**。

### 例 D：回复进行中插话（d90ce717，脱敏）

```
2325 asst:tool_use mid=…WAG     0fc94e69 ← a9a5b313   05:11:34.538
2327 att:hook_success           ee39b06d ← 0fc94e69
2329 user:tool_result           cc8fb1bf ← 0fc94e69   05:11:38.807
2330 att:queued_command(prompt,human) 64f81cf4 ← cc8fb1bf  05:11:34.973 (入队时刻，倒退)
2334 asst:thinking mid=…D1h     1612dd7b ← 64f81cf4   05:11:45.683
```

`attachment.prompt` 字段里存的是 <文本>。

## 4. 多行 assistant 共用 message.id

一共 9,338 个 message.id，其中 4,140 个拆成了多行（2 行 2,332 个、3 行 1,402 个、4 行 386 个、5 行及以上 20 个）。相邻的同 id 行对一共 6,408 对：
- 6,188 对在文件里紧挨着，后一行的 parentUuid 就是前一行；
- 220 对之间**插着 tool_result**，有时还夹着 hook 行，这时后一行的 parentUuid 是那条 tool_result 或 hook 行（见例 A）。这是流式工具执行：前一个 tool_use 的结果已经写入，后面的 content block 才到。

因此，"按 message.id 合并到首次出现的位置"会把后面的 tool_use 提到别的 tool_result 前面。对卡片布局影响不大，但顺序已经和 CC 落盘的顺序不同了。

## 5. 时间戳是否随文件序单调

- 只看 uuid 行：36,345 行单调，2,492 行比前一行早。倒退幅度 p50 是 0.13s，p90 是 1.16s，最大约 4,588s（只有个别）。
- 倒退的主要来源有：synthetic(isVirtual) tool_use 跟在 tool_result 后面（896 次）；deferred_tools_record 后面的 assistant（936 次，attachment 的时间戳偏晚）；user:str:meta 229 次；**queued_command 173 次（记的是入队时间）**；compact 后的 summary 9 次。
- 元数据行（mode、last-prompt、ai-title、file-history-snapshot 等）大多没有 timestamp。
- **结论**：时间戳不能拿来排序。CC 自己的顺序就是文件序，也就是 append 的顺序；链用来确定主干和剔除废弃分支。

## 6. 对 bridge 消息模型的启示

1. 渲染顺序 = 文件 append 序，这已经被证实和链序一致；不要按 timestamp 重排。
2. `attachment.queued_command` 里 `commandMode=prompt` 且 `origin.kind=human` 的，应当作为**用户消息**落在它在文件里的位置，也就是 tool_result 之后。task-notification 那类（isMeta）不展示。
3. 要正确处理 rewind，需要用 parentUuid 求出主干：从叶子回溯，再把挂在主干节点上的 tool_result/hook 兄弟行收回来，把不在主干上的 user:str 分支剔除。压缩处改走 logicalParentUuid。
4. 合并 assistant 时要允许同一个 message.id 中间插着 tool_result。
5. 带 isVirtual 的 synthetic tool_use（REPL 内部调用）有 3,427 行，需要单独决定显示还是隐藏。
