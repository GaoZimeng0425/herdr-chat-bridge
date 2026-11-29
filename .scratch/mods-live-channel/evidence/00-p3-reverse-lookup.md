# 实验证据：herdr-mods-spike-p3d

时间线 775 条（Mods 上报 346、会话文件行 241）；会话号：['644c4e13-7778-4879-b27e-ee5207689637', '7509c3d1-685d-491b-9a34-2a9b5b78b0a4', 'e5584dbc-aa5b-4e67-b04b-0373064c85ce']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **85** 条（带 uuid 的 85 条）；会话文件里带 uuid 的行 **111** 行。

- **按 uuid 在文件里找到的：56/85**，没有一条 uuid 相同而内容对不上的。其中 45 条文字逐块相同；11 条 uuid 相同、只是文件换了种记法（见下）；真对不上的 0 条。
- uuid 相同、只是两边记法不同的：
  - 10 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）
  - 1 条 attachment:poll_events

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 20 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话
- 6 条 `message.type=user`、`door=command`：斜杠命令的回显（/exit），不进文件
- 1 条 `message.type=user`、`door=prompt`
- 1 条 `message.type=assistant`、`door=response`
- 1 条 `message.type=system`、`door=notice`

文件里带 uuid、却没有任何 `session.append` 的行：
- 6 行 `attachment` / `prompt_snapshot`
- 5 行 `attachment` / `mcp_instructions_delta`
- 4 行 `attachment` / `async_hook_response`
- 4 行 `attachment` / `repl_mcp_servers`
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

文件里的 user / assistant 行共 24 行，其中没被报上来的 **0** 行（全部都报了）。

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `d556be72-ed08-42f0-92c4-8a7f733cf174` | `d556be72-ed08-42f0-92c4-8a7f733cf174` | `user` [{"type": "text", "text": "只回复大写字母 A"}] | `user` [["text", "只回复大写字母 A"]] |
| 助手·思考 | `77b8f0df-8945-4efa-9b66-f7de6200de42` | `77b8f0df-8945-4efa-9b66-f7de6200de42` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQSiQYKEAgUGAI4AUIIdGhpbmtpbmcSDL0qqF… | `assistant` [["thinking", ""]] |
| 助手·正文 | `b2a58af0-1997-425b-b4b2-441f85ec516a` | `b2a58af0-1997-425b-b4b2-441f85ec516a` | `assistant` [{"type": "text", "text": "A"}] | `assistant` [["text", "A"]] |
| 助手·工具调用 | `b30021e2-4d48-4fe5-ad6b-4eae04bfa7b6` | `b30021e2-4d48-4fe5-ad6b-4eae04bfa7b6` | `assistant` [{"type": "tool_use", "id": "toolu_018zZnCAzjZ44Mo8hxqCqB39", "name": "REPL", "input": {"c… | `assistant` [["tool_use", "toolu_018zZnCAzjZ44Mo8hxqCqB39", "REPL", "{\"code\": \"const r = await tool… |
| 工具结果 | `e32d8626-be69-479a-872c-cd1ae865073a` | `e32d8626-be69-479a-872c-cd1ae865073a` | `user` [{"tool_use_id": "toolu_018zZnCAzjZ44Mo8hxqCqB39", "type": "tool_result", "content": "(dis… | `user` [["tool_result", "toolu_018zZnCAzjZ44Mo8hxqCqB39", "(dispatched #1)", false]] |
| 系统提示 | `f50b39f1-fa08-4836-96db-69ae76106121` | `f50b39f1-fa08-4836-96db-69ae76106121` | `system` [{"type": "text", "text": "claude-mem: its classic.SessionStart hook was skipped. \"cc-plu… | `system` [["text", "claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\… |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXBTh9JgxRZByariMu1j` → `77b8f0df`(thinking)、`b2a58af0`(text)
- `msg_011ChXBTkh7zUKHysUsgL24U` → `f7cb4b32`(thinking)、`cc1bcb84`(text)
- `msg_011ChXBUEe8bJnCPXbvWFSLU` → `4629e170`(thinking)、`a192de7c`(text)

所以「消息编号 = 这条消息第一行记录的 uuid」在事件流里同样成立：第一行那条 `session.append` 的 uuid 就是它。

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -10 | 0 | +2 | +42 | +171（按接收时刻）| +164 | -4 |
| text | -4 | 0 | +2 | +15 | +148（按接收时刻）| +137 | -2 |
| thinking | -11 | 0 | +3 | +58 | +187（按接收时刻）| +200 | -5 |
| text | -5 | 0 | +12 | +31 | +160（按接收时刻）| +173 | -3 |
| thinking | -7 | 0 | +4 | +47 | +167（按接收时刻）| +154 | -3 |
| text | -5 | 0 | +2 | +21 | +147（按接收时刻）| +128 | -3 |
| text | -3 | 0 | +3 | +26 | +248（按接收时刻）| +153 | -2 |
| tool_use | -4 | 0 | +2 | +37 | +234（按接收时刻）| +4367 | -33 |
| tool_use | — | 0 | +2 | +682 | +99（按接收时刻）| +3884 | -3 |
| tool_use | -6 | 0 | +1 | +13 | +214（按接收时刻）| +2295 | -7 |
| text | -5 | 0 | +3 | +29 | +262（按接收时刻）| +147 | -3 |

- 最后一个片段到 `session.append`：最小 3 / 中位 5 / p90 10 / 最大 11 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 98 / 中位 171 / p90 247 / 最大 261 毫秒
- `session.append` 到整轮 `turn.complete`：最小 128 / 中位 164 / p90 3884 / 最大 4367 毫秒——**每个块一写完就报，不是等一轮结束**
- `next(e)` 落定的那一刻直接去读会话文件：53 次里只有 3 次文件里已经有了这一行——文件是真晚写，不是监视慢

（这次运行里没有被打断的回合。）

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| A2-清空后的新会话 | 0 | 12（其中 engine 9、stop 1）| 1 / 1 | 1 / 0 | 0 / 0 | 2667 | — | 0 |
| A3-resume 后的旧会话 | 0 | 7（其中 engine 5、stop 1）| 1 / 1 | 0 / 0 | 0 / 0 | 1810 | — | 0 |
| B-子代理 | 0 | 36（其中 engine 4、stop 1）| 0 / 0 | 0 / 0 | 30 / 201 | 2584 | — | 0 |
| B-子代理 | 0 | 7（其中 engine 5、stop 1）| 1 / 3 | 0 / 0 | 0 / 0 | 662 | — | 0 |
| B-子代理 | 1 | 15（其中 engine 9、stop 2）| 1 / 3 | 0 / 0 | 2 / 0 | 1582 | — | 0 |
| B-子代理 | 2 | 7（其中 engine 5、stop 1）| 1 / 3 | 0 / 0 | 0 / 0 | 1861 | — | 0 |

- 思考片段 3 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「B-子代理」用时 7.3 秒，期间共上报 122 条

## 前提 3：会话号 → 进程 → 终端的反查

**同一目录两个会话启动后**
- `7509c3d1` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，idle）；Mods 自己报的终端：['t1km']
- `644c4e13` → 进程 [7114]（产品函数 `pids(forSession:)`：[7114]，一致）→ 终端 t1kn（前台进程 7114，idle）；Mods 自己报的终端：['t1kn']

**两边各跑完一轮后**
- `7509c3d1` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，done）；Mods 自己报的终端：['t1km']
- `644c4e13` → 进程 [7114]（产品函数 `pids(forSession:)`：[7114]，一致）→ 终端 t1kn（前台进程 7114，done）；Mods 自己报的终端：['t1kn']

**/clear 之后**
- `7509c3d1` → 反查为空（没有进程文件）
- `e5584dbc` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，idle）；Mods 自己报的终端：['t1km']

**新会话跑过一轮后**
- `7509c3d1` → 反查为空（没有进程文件）
- `e5584dbc` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，done）；Mods 自己报的终端：['t1km']

**/resume 回到旧会话之后**
- `7509c3d1` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，idle）；Mods 自己报的终端：['t1km']
- `e5584dbc` → 反查为空（没有进程文件）

**子代理跑完之后**
- `7509c3d1` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，done）；Mods 自己报的终端：['t1km']
- `e5584dbc` → 反查为空（没有进程文件）
- `644c4e13` → 进程 [7114]（产品函数 `pids(forSession:)`：[7114]，一致）→ 终端 t1kn（前台进程 7114，done）；Mods 自己报的终端：['t1kn']

**C 用 --resume 打开 B 的会话之后**
- `7509c3d1` → 进程 [7018]（产品函数 `pids(forSession:)`：[7018]，一致）→ 终端 t1km（前台进程 7018，done）；Mods 自己报的终端：['t1km']
- `e5584dbc` → 反查为空（没有进程文件）
- `644c4e13` → 进程 [7114, 8148]（产品函数 `pids(forSession:)`：[7114, 8148]，一致）→ 终端 t1kn（前台进程 7114，done）、t1kp（前台进程 8148，idle）；Mods 自己报的终端：['t1kn', 't1kp']

**全部退出之后**
- `644c4e13` → 反查为空（没有进程文件）
- `7509c3d1` → 反查为空（没有进程文件）
- `e5584dbc` → 反查为空（没有进程文件）

会话切换（`/clear`、`/resume`）那一刻，三件事各隔多久：
- `/clear`（终端 t1km）：`session.end` reason=`clear`、sessionId=`7509c3d1`、resume.id=`7509c3d1`；进程文件 +38 毫秒改成 `e5584dbc`；Mods 下一次心跳 +2223 毫秒，报的会话号 `e5584dbc`；没有新的 `session.start`
- `/resume`（终端 t1km）：`session.end` reason=`resume`、sessionId=`e5584dbc`、resume.id=`e5584dbc`；进程文件 +163 毫秒改成 `7509c3d1`；Mods 下一次心跳 +2349 毫秒，报的会话号 `7509c3d1`；没有新的 `session.start`

进程文件（`~/.claude/sessions/<pid>.json`）出现 / 会话号变了 / 消失，共 9 次：
- 出现 pid=7018 会话号 `7509c3d1`
- 出现 pid=7114 会话号 `644c4e13`
- 改写 pid=7018 会话号 `7509c3d1` → `e5584dbc`（文件 0 字节，上次 571 字节）
- 改写 pid=7018 会话号 `e5584dbc` → `7509c3d1`（文件 0 字节，上次 571 字节）
- 出现 pid=8148 会话号 `644c4e13`
- 改写 pid=8148 会话号 `644c4e13` → `None`（文件 0 字节，上次 571 字节）
- 消失 pid=8148（会话号 `None`）
- 消失 pid=7018（会话号 `None`）
- 消失 pid=7114（会话号 `None`）

带 `agentId` 的上报（子代理）：
- `a089af6b4bd403a8a`：6 条（`$.session.id()` = ['644c4e13']，终端 = ['t1kn']）——1 条 session.append/pre·user、1 条 turn.start/pre、1 条 turn.step/begin、1 条 session.append/pre·assistant、1 条 session.append/pre·system、1 条 turn.complete/pre
- `agent.spawn`：subagentType=`general-purpose` model=`haiku` parentModel=`claude-opus-5-5` description=`Compute 17*23`
- 主会话号：['644c4e13', '7509c3d1', 'e5584dbc']——子代理的上报用的就是它，不是另一个会话号
- 会话文件里标了 `isSidechain` / `agentId` 的行：0 行 
- 子代理的 user/assistant 行经 `session.append` 报上来的：2 条（uuid ['08e34fe4', '43ba0385']）

会话 `644c4e13` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/644c4e13-7778-4879-b27e-ee5207689637', '-private-tmp-slash-spike-proj/644c4e13-7778-4879-b27e-ee5207689637.jsonl']
会话 `7509c3d1` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/7509c3d1-685d-491b-9a34-2a9b5b78b0a4.jsonl']
会话 `e5584dbc` 在会话目录下留下的东西：['-private-tmp-slash-spike-proj/e5584dbc-aa5b-4e67-b04b-0373064c85ce.jsonl']

## 前提 4：接收端重启后 Mods 多久重新报到


报到（hello）共 23 次：{'start': 3, 'timer': 20}

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

（这次运行里没有相关记录。）
