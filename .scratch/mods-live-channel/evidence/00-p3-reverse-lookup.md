# 实验证据：herdr-mods-spike2-p3

时间线 777 条（Mods 上报 340、会话文件行 250）；会话号：['85b911ec-b2fb-44d5-975f-82d64d80b103', 'e15b82d2-0109-47fd-890c-c3b4b85c73c8', 'f822bc5c-e0af-44bc-aafb-ae35feedba32']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **85** 条（带 uuid 的 85 条）；会话文件里带 uuid 的行 **115** 行。

- **按 uuid 在文件里找到的：59/85**，没有一条 uuid 相同而内容对不上。其中 48 条文字逐块相同；11 条 uuid 相同、只是文件换了种记法（见下）。
- uuid 相同、只是两边记法不同的：
  - 10 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）
  - 1 条 attachment:poll_events

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 20 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话
- 3 条 `message.type=user`、`door=command`：斜杠命令的回显（/exit），不进文件
- 1 条 `message.type=user`、`door=prompt`
- 1 条 `message.type=assistant`、`door=response`
- 1 条 `message.type=system`、`door=notice`

文件里带 uuid、却没有任何 `session.append` 的行：
- 6 行 `attachment` / `prompt_snapshot`
- 5 行 `attachment` / `mcp_instructions_delta`
- 5 行 `attachment` / `repl_mcp_servers`
- 4 行 `attachment` / `async_hook_response`
- 3 行 `attachment` / `hook_success`
- 3 行 `attachment` / `hook_additional_context`
- 3 行 `attachment` / `environment`
- 3 行 `attachment` / `model`
- 3 行 `attachment` / `language`
- 3 行 `attachment` / `repl_mcp_needs_auth`
- 3 行 `attachment` / `agent_listing_delta`
- 3 行 `attachment` / `skill_listing`
- 3 行 `attachment` / `instructions`
- 3 行 `attachment` / `session_context`
- 3 行 `attachment` / `date`
- 3 行 `attachment` / `credential_org`

文件里的 user / assistant 行共 27 行，其中没被报上来的 **0** 行（全部都报了）。

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `9ba2956f-42d6-4e2b-84f3-890e8731ac17` | `9ba2956f-42d6-4e2b-84f3-890e8731ac17` | `user` [{"type": "text", "text": "只回复大写字母 A"}] | `user` [["text", "只回复大写字母 A"]] |
| 助手·思考 | `b1932b8d-966a-47d9-8579-d00855fffdca` | `b1932b8d-966a-47d9-8579-d00855fffdca` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQSyQUKEAgUGAI4AUIIdGhpbmtpbmcSDJlVZM… | `assistant` [["thinking", ""]] |
| 助手·正文 | `ec4cdd26-c37a-439b-a929-1f7b93e4787d` | `ec4cdd26-c37a-439b-a929-1f7b93e4787d` | `assistant` [{"type": "text", "text": "A"}] | `assistant` [["text", "A"]] |
| 助手·工具调用 | `5182d62f-b56f-4323-9b54-72fe8a5ffd73` | `5182d62f-b56f-4323-9b54-72fe8a5ffd73` | `assistant` [{"type": "tool_use", "id": "toolu_018euHfQmKDhHw1bSmhJRMu5", "name": "REPL", "input": {"c… | `assistant` [["tool_use", "toolu_018euHfQmKDhHw1bSmhJRMu5", "REPL", "{\"code\": \"await tools.Agent({d… |
| 工具结果 | `052b609e-c8b1-4685-94df-bd7875a4ada9` | `052b609e-c8b1-4685-94df-bd7875a4ada9` | `user` [{"tool_use_id": "toolu_018euHfQmKDhHw1bSmhJRMu5", "type": "tool_result", "content": "(dis… | `user` [["tool_result", "toolu_018euHfQmKDhHw1bSmhJRMu5", "(dispatched #1)", false]] |
| 系统提示 | `e6456baf-94ac-4245-b665-3f4e12f7f89a` | `e6456baf-94ac-4245-b665-3f4e12f7f89a` | `system` [{"type": "text", "text": "claude-mem: its classic.SessionStart hook was skipped. \"cc-plu… | `system` [["text", "claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\… |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXEM26yTyC3onTXcABxv` → `b1932b8d`(thinking)、`ec4cdd26`(text)
- `msg_011ChXEM5tCA8PL4ayGBQuXD` → `8c71e317`(thinking)、`b18eb7d1`(text)
- `msg_011ChXEMv1dkdtmKue8WH5zY` → `40a0dfef`(thinking)、`34acd1b5`(tool_use)

「消息编号 = 这条消息第一行记录的 uuid」在事件流里，报上来的行里**成立**（3 组跨多行的消息：0 组有行没报上来，0 组到达顺序和文件行序不一致；成立的意思是第一行那条 `session.append` 先到，它的 uuid 就是它）

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -8 | 0 | +4 | +43 | +175（按接收时刻）| +146 | -2 |
| text | -4 | 0 | +2 | +20 | +152（按接收时刻）| +123 | -2 |
| thinking | -10 | 0 | +3 | +36 | +167（按接收时刻）| +210 | -3 |
| text | -3 | 0 | +2 | +19 | +150（按接收时刻）| +193 | -2 |
| text | -7 | 0 | +2 | +28 | +155（按接收时刻）| +167 | -4 |
| text | -4 | 0 | +3 | +22 | +265（按接收时刻）| +159 | -2 |
| tool_use | -6 | 0 | +4 | +41 | +254（按接收时刻）| +3126 | -34 |
| tool_use | — | 0 | +1 | +1469 | +114（按接收时刻）| +2661 | -3 |
| thinking | -6 | 0 | +2 | +133 | +326（按接收时刻）| +1325 | -2 |
| tool_use | -6 | 0 | +2 | +32 | +225（按接收时刻）| +1224 | -6 |
| text | -7 | 0 | +3 | +23 | +278（按接收时刻）| +167 | -4 |

- 最后一个片段到 `session.append`：最小 3 / 中位 6 / p90 8 / 最大 10 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 114 / 中位 174 / p90 277 / 最大 325 毫秒
- `session.append` 到整轮 `turn.complete`：最小 123 / 中位 193 / p90 2661 / 最大 3126 毫秒
- 「写完一块就报」的判据：一块报上来之后它所属的模型请求还接着跑了 200 毫秒以上的，**有 1 块——每个块一写完就报，不是等请求结束、也不是等一轮结束**
- `next(e)` 落定的那一刻直接去读会话文件：53 次里只有 3 次文件里已经有了这一行——文件是真晚写，不是监视慢

（这次运行里没有被打断的回合。）

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| A2-清空后的新会话 | 0 | 7（其中 engine 5、stop 1）| 1 / 1 | 0 / 0 | 0 / 0 | 801 | — | 0 |
| A3-resume 后的旧会话 | 0 | 7（其中 engine 5、stop 1）| 1 / 1 | 0 / 0 | 0 / 0 | 1609 | — | 0 |
| B-子代理 | 0 | 36（其中 engine 4、stop 1）| 0 / 0 | 0 / 0 | 30 / 191 | 2225 | — | 0 |
| B-子代理 | 1 | 13（其中 engine 8、stop 1）| 0 / 0 | 1 / 0 | 2 / 0 | 1450 | — | 0 |
| B-子代理 | 2 | 7（其中 engine 5、stop 1）| 1 / 3 | 0 / 0 | 0 / 0 | 704 | — | 0 |

- 思考片段 3 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「B-子代理」用时 5.7 秒，期间共上报 128 条

## 前提 3：会话号 → 进程 → 终端的反查

**同一目录两个会话启动后**
- `e15b82d2` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，idle）；Mods 自己报的终端：['t1m5']
- `f822bc5c` → 进程 [30114]（产品函数 `pids(forSession:)`：[30114]，一致）→ 终端 t1m6（前台进程 30114，idle）；Mods 自己报的终端：['t1m6']

**两边各跑完一轮后**
- `e15b82d2` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，done）；Mods 自己报的终端：['t1m5']
- `f822bc5c` → 进程 [30114]（产品函数 `pids(forSession:)`：[30114]，一致）→ 终端 t1m6（前台进程 30114，done）；Mods 自己报的终端：['t1m6']

**/clear 之后**
- `e15b82d2` → 反查为空（没有进程文件）
- `85b911ec` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，idle）；Mods 自己报的终端：['t1m5']

**新会话跑过一轮后**
- `e15b82d2` → 反查为空（没有进程文件）
- `85b911ec` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，done）；Mods 自己报的终端：['t1m5']

**/resume 回到旧会话之后**
- `e15b82d2` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，idle）；Mods 自己报的终端：['t1m5']
- `85b911ec` → 反查为空（没有进程文件）

**子代理跑完之后**
- `e15b82d2` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，done）；Mods 自己报的终端：['t1m5']
- `85b911ec` → 反查为空（没有进程文件）
- `f822bc5c` → 进程 [30114]（产品函数 `pids(forSession:)`：[30114]，一致）→ 终端 t1m6（前台进程 30114，done）；Mods 自己报的终端：['t1m6']

**C 用 --resume 打开 B 的会话之后**
- `e15b82d2` → 进程 [29801]（产品函数 `pids(forSession:)`：[29801]，一致）→ 终端 t1m5（前台进程 29801，done）；Mods 自己报的终端：['t1m5']
- `85b911ec` → 反查为空（没有进程文件）
- `f822bc5c` → 进程 [30114, 31698]（产品函数 `pids(forSession:)`：[30114, 31698]，一致）→ 终端 t1m6（前台进程 30114，done）、t1m7（前台进程 31698，idle）；Mods 自己报的终端：['t1m6', 't1m7']

**全部退出之后**
- `85b911ec` → 反查为空（没有进程文件）
- `e15b82d2` → 反查为空（没有进程文件）
- `f822bc5c` → 反查为空（没有进程文件）

会话切换（`/clear`、`/resume`）那一刻，三件事各隔多久：
- `/clear`（终端 t1m5）：`session.end` reason=`clear`、sessionId=`e15b82d2`、resume.id=`e15b82d2`；进程文件 +139 毫秒改成 `85b911ec`；Mods 下一次心跳 +414 毫秒，报的会话号 `85b911ec`；之后 10 秒内新的 session.start（Mods 的 hello/start）0 次——`sessionId` 和 `resume.id` 是同一个号，都是**被离开**的那个会话（回来用的）；目标会话号不在事件里，要看下一条上报
- `/resume`（终端 t1m5）：`session.end` reason=`resume`、sessionId=`85b911ec`、resume.id=`85b911ec`；进程文件 +144 毫秒改成 `e15b82d2`；Mods 下一次心跳 +351 毫秒，报的会话号 `e15b82d2`；之后 10 秒内新的 session.start（Mods 的 hello/start）0 次——`sessionId` 和 `resume.id` 是同一个号，都是**被离开**的那个会话（回来用的）；目标会话号不在事件里，要看下一条上报

进程文件（`~/.claude/sessions/<pid>.json`）出现 / 会话号变了 / 消失，共 8 次：
- 出现 pid=29801 会话号 `e15b82d2`
- 出现 pid=30114 会话号 `f822bc5c`
- 改写 pid=29801 会话号 `e15b82d2` → `85b911ec`（文件 573 字节，上次 573 字节）
- 改写 pid=29801 会话号 `85b911ec` → `e15b82d2`（文件 573 字节，上次 573 字节）
- 出现 pid=31698 会话号 `f822bc5c`
- 消失 pid=31698（会话号 `f822bc5c`）
- 消失 pid=29801（会话号 `e15b82d2`）
- 消失 pid=30114（会话号 `f822bc5c`）

带 `agentId` 的上报（子代理）：
- `a576fdf51de75c331`：14 条（`$.session.id()` = ['f822bc5c']，终端 = ['t1m6']）——5 条 turn.step/chunk·engine、1 条 session.append/pre·user、1 条 turn.start/pre、1 条 turn.step/begin、1 条 turn.step/chunk·text、1 条 session.append/pre·assistant、1 条 turn.step/chunk·stop、1 条 turn.step/done、1 条 session.append/pre·system、1 条 turn.complete/pre
- `agent.spawn`：subagentType=`general-purpose` model=`{'__undef': True}` parentModel=`claude-opus-5-5` description=`Compute 17*23`
- 主会话号：['85b911ec', 'e15b82d2', 'f822bc5c']；子代理上报里的会话号：['f822bc5c']——**用的就是主会话号，不是另一个会话号**
- 会话文件里标了 `isSidechain` / `agentId` 的行：0 行 
- 子代理的 user/assistant 行经 `session.append` 报上来的：2 条（uuid ['0386d700', '5095ffc7']）

会话 `85b911ec` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/85b911ec-b2fb-44d5-975f-82d64d80b103.jsonl（409237 字节）']
会话 `e15b82d2` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/e15b82d2-0109-47fd-890c-c3b4b85c73c8.jsonl（424038 字节）']
会话 `f822bc5c` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/f822bc5c-e0af-44bc-aafb-ae35feedba32/subagents/agent-a576fdf51de75c331.jsonl（253636 字节）', '-private-tmp-slash-spike-proj/f822bc5c-e0af-44bc-aafb-ae35feedba32/subagents/agent-a576fdf51de75c331.meta.json（389 字节）', '-private-tmp-slash-spike-proj/f822bc5c-e0af-44bc-aafb-ae35feedba32.jsonl（457835 字节）']

## 前提 4：接收端重启后 Mods 多久重新报到


报到（hello）共 17 次：{'start': 3, 'timer': 14}

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

（这次运行里没有相关记录。）

