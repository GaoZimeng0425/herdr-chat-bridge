# 实验证据：herdr-mods-spike-p12b

时间线 699 条（Mods 上报 513、会话文件行 109）；会话号：['455817e3-6236-4b2b-8782-24032d36415b']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **42** 条（带 uuid 的 42 条）；会话文件里带 uuid 的行 **51** 行。

- **按 uuid 在文件里找到的：32/42**，没有一条 uuid 相同而内容对不上。其中 28 条文字逐块相同；4 条 uuid 相同、只是文件换了种记法（见下）。
- uuid 相同、只是两边记法不同的：
  - 3 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）
  - 1 条 attachment:poll_events

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 7 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话
- 3 条 `message.type=user`、`door=command`：斜杠命令的回显（/exit），不进文件

文件里带 uuid、却没有任何 `session.append` 的行：
- 2 行 `attachment` / `mcp_instructions_delta`
- 2 行 `attachment` / `repl_mcp_servers`
- 2 行 `attachment` / `prompt_snapshot`
- 1 行 `attachment` / `hook_success`
- 1 行 `attachment` / `hook_additional_context`
- 1 行 `attachment` / `environment`
- 1 行 `attachment` / `model`
- 1 行 `attachment` / `language`
- 1 行 `attachment` / `repl_mcp_needs_auth`
- 1 行 `attachment` / `agent_listing_delta`
- 1 行 `attachment` / `skill_listing`
- 1 行 `attachment` / `async_hook_response`
- 1 行 `attachment` / `instructions`
- 1 行 `attachment` / `session_context`
- 1 行 `attachment` / `date`
- 1 行 `attachment` / `credential_org`

文件里的 user / assistant 行共 17 行，其中没被报上来的 **0** 行（全部都报了）。

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `7e2cbaa0-4466-4eee-985d-34566461cf0d` | `7e2cbaa0-4466-4eee-985d-34566461cf0d` | `user` [{"type": "text", "text": "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。请用中文分 6 条要点介绍「终端复用器」是什么，每条 30 … | `user` [["text", "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。请用中文分 6 条要点介绍「终端复用器」是什么，每条 30 到 50 个字，直接输出要点。"… |
| 助手·思考 | `24fd8e1d-b56f-4a51-8abc-d23c404ae57d` | `24fd8e1d-b56f-4a51-8abc-d23c404ae57d` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQS7wUKEAgUGAI4AUIIdGhpbmtpbmcSDGXDj0… | `assistant` [["thinking", ""]] |
| 助手·正文 | `cf73356a-8ad6-440d-9190-03428c0d2d03` | `cf73356a-8ad6-440d-9190-03428c0d2d03` | `assistant` [{"type": "text", "text": "1. 终端复用器是一种命令行工具，能在一个终端窗口里同时创建和管理多个独立的 shell 会话。\n2. 它支持把窗口分割成多… | `assistant` [["text", "1. 终端复用器是一种命令行工具，能在一个终端窗口里同时创建和管理多个独立的 shell 会话。\n2. 它支持把窗口分割成多个窗格，左右或上下并排显示，方便… |
| 助手·工具调用 | `c8f69035-d8fa-4c2a-a953-825dc00fe1ed` | `c8f69035-d8fa-4c2a-a953-825dc00fe1ed` | `assistant` [{"type": "tool_use", "id": "toolu_01L7t5974x6ndwerpo29aQmz", "name": "REPL", "input": {"c… | `assistant` [["tool_use", "toolu_01L7t5974x6ndwerpo29aQmz", "REPL", "{\"code\": \"(await $`sleep 2; ec… |
| 工具结果 | `19a7a977-508f-42a2-8c2d-ca864f6d426c` | `19a7a977-508f-42a2-8c2d-ca864f6d426c` | `user` [{"tool_use_id": "toolu_01L7t5974x6ndwerpo29aQmz", "type": "tool_result", "content": "(dis… | `user` [["tool_result", "toolu_01L7t5974x6ndwerpo29aQmz", "(dispatched #1)", false]] |
| 系统提示 | `6e2beec7-944d-47fd-a2ff-94473b2d6c49` | `6e2beec7-944d-47fd-a2ff-94473b2d6c49` | `system` [{"type": "text", "text": "claude-mem: its classic.SessionStart hook was skipped. \"cc-plu… | `system` [["text", "claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\… |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXAQiRFN9q61DHPXgJdv` → `24fd8e1d`(thinking)、`cf73356a`(text)
- `msg_011ChXAT5TqhyKRau89T44ba` → `5aa9786f`(thinking)、`bd48cf48`(text)

「消息编号 = 这条消息第一行记录的 uuid」在事件流里，报上来的行里**成立**（2 组跨多行的消息：0 组有行没报上来，0 组到达顺序和文件行序不一致；成立的意思是第一行那条 `session.append` 先到，它的 uuid 就是它）

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -6 | 0 | +2 | +3757 | +3879（按接收时刻）| +3914 | -2 |
| text | -3 | 0 | +1 | +21 | +143（按接收时刻）| +178 | -1 |
| tool_use | -9 | 0 | +5 | +51 | +430（按接收时刻）| +5784 | -43 |
| tool_use | — | 0 | +7 | +1369 | +103（按接收时刻）| +1590 | -13 |
| text | -5 | 0 | +2 | +26 | +347（按接收时刻）| +247 | -3 |
| text | -11 | 0 | +13 | +41 | +473（按接收时刻）| +377 | -3 |
| thinking | -7 | 0 | +3 | +6215 | +2718（按接收时刻）| +2636 | -4 |
| text | -23 | 0 | +10 | +3607 | +110（按接收时刻）| +28 | -12 |
| text | -5 | 0 | +3 | +25 | +245（按接收时刻）| +145 | -3 |

- 最后一个片段到 `session.append`：最小 3 / 中位 6 / p90 11 / 最大 23 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 101 / 中位 347 / p90 2717 / 最大 3879 毫秒
- `session.append` 到整轮 `turn.complete`：最小 28 / 中位 377 / p90 3914 / 最大 5784 毫秒
- 「写完一块就报」的判据：一块报上来之后它所属的模型请求还接着跑了 200 毫秒以上的，**有 4 块——每个块一写完就报，不是等请求结束、也不是等一轮结束**

被打断的回合：
- `session.stop` 到 `turn.complete`：40 毫秒；`turn.complete`：isAborted=True、reason=`aborted`、answer 长 196 字
- 打断前流出来的正文片段共 52 段、196 字
- 打断之后到这一轮结束之间还有的事件：{('session.append', 'text'): 2}
- 这段时间里文件里新增的 user/assistant/system 行：[('assistant', 'text', None, 230), ('user', 'text', None, 59)]
- 打断后仍落盘的助手正文 196 字，等于打断前流出来的 196 字

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| T1-正文 | 0 | 87（其中 engine 9、stop 1）| 76 / 289 | 1 / 0 | 0 / 0 | 5727 | 最小 1 / 中位 50 / p90 54 / 最大 295 | 0 |
| T2-工具 | 0 | 20（其中 engine 4、stop 1）| 0 / 0 | 0 / 0 | 14 / 60 | 2150 | — | 0 |
| T2-工具 | 1 | 7（其中 engine 5、stop 1）| 1 / 9 | 0 / 0 | 0 / 0 | 1329 | — | 0 |
| T3-长回复 | 0 | 204（其中 engine 5、stop 1）| 198 / 607 | 0 / 0 | 0 / 0 | 12056 | 最小 1 / 中位 50 / p90 62 / 最大 481 | 0 |
| T4-被打断（被打断，没有请求结束事件） | 0 | 60（其中 engine 6、stop 0）| 52 / 196 | 2 / 0 | 0 / 0 | 5191 | 最小 25 / 中位 50 / p90 52 / 最大 97 | 0 |
| T5-打断后一轮 | 0 | 7（其中 engine 5、stop 1）| 1 / 1 | 0 / 0 | 0 / 0 | 1699 | — | 0 |

- 正文片段间隔（全部轮次合并）：最小 1 / 中位 50 / p90 59 / 最大 481 毫秒
- 正文片段大小：最小 1 / 中位 3 / p90 7 / 最大 12 字符
- 正文合计 328 段，流式用时合计 26.0 秒 → 平均每秒 13 段；各轮：T1-正文 13 段/秒、T3-长回复 16 段/秒、T4-被打断 10 段/秒
- 思考片段 3 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「T3-长回复」用时 13.0 秒，期间共上报 215 条

## 前提 3：会话号 → 进程 → 终端的反查

（这次运行里没有反查记录。）

## 前提 4：接收端重启后 Mods 多久重新报到


接收端不在时，上报失败的样子（下一次成功时整批补报）：
- 2 次 `turn.step`：`herdr-spike-probe: $.http.fetch(http://127.0.0.1:61423/spike-report) failed: user-cancel`，失败用时 最小 0 / 中位 1 / p90 2 / 最大 2

报到（hello）共 3 次：{'start': 1, 'resync': 2}

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

（这次运行里没有相关记录。）

