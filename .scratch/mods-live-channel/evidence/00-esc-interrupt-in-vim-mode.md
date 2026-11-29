# 实验证据：herdr-mods-spike3-esc

时间线 425 条（Mods 上报 272、会话文件行 78）；会话号：['d184db90-fe94-4593-9ae4-cf562cede8d4']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **26** 条（带 uuid 的 26 条）；会话文件里带 uuid 的行 **39** 行。

- **按 uuid 在文件里找到的：21/26**，没有一条 uuid 相同而内容对不上。其中 18 条文字逐块相同；3 条 uuid 相同、只是文件换了种记法（见下）。
- uuid 相同、只是两边记法不同的：
  - 3 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 5 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话

文件里带 uuid、却没有任何 `session.append` 的行：
- 2 行 `attachment` / `mcp_instructions_delta`
- 2 行 `attachment` / `repl_mcp_servers`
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
- 1 行 `attachment` / `prompt_snapshot`

文件里的 user / assistant 行共 15 行，其中没被报上来的 **0** 行（全部都报了）。

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `77619374-ba7e-498b-9d86-156f0bb04609` | `77619374-ba7e-498b-9d86-156f0bb04609` | `user` [{"type": "text", "text": "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。写一篇 800 字的短文，介绍潮汐是怎么形成的。"}] | `user` [["text", "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。写一篇 800 字的短文，介绍潮汐是怎么形成的。"]] |
| 助手·思考 | `b281e05b-59f3-4de3-a947-b174ea3f49f1` | `b281e05b-59f3-4de3-a947-b174ea3f49f1` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQS+AUKEAgUGAI4AUIIdGhpbmtpbmcSDGpSZt… | `assistant` [["thinking", ""]] |
| 助手·正文 | `e329bcfe-67d3-4a12-9629-27b1c6550f8a` | `e329bcfe-67d3-4a12-9629-27b1c6550f8a` | `assistant` [{"type": "text", "text": "# 潮汐是怎么形成的\n\n站在海边待上半天，你会发现海水像在呼吸：涨上来，又退下去，周而复始。古人把白天的涨落叫\"潮\"，… | `assistant` [["text", "# 潮汐是怎么形成的\n\n站在海边待上半天，你会发现海水像在呼吸：涨上来，又退下去，周而复始。古人把白天的涨落叫\"潮\"，夜里的叫\"汐\"，合起来就是\… |
| 系统提示 | `632dcae8-e4cf-42c8-b48a-5d2c9a0df56e` | `632dcae8-e4cf-42c8-b48a-5d2c9a0df56e` | `system` [{"type": "text", "text": "claude-mem: its classic.SessionStart hook was skipped. \"cc-plu… | `system` [["text", "claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\… |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXEevrxrcVzZCyK6G4ns` → `b281e05b`(thinking)、`e329bcfe`(text)
- `msg_011ChXEfUC8BzH8hfRyYqTzn` → `1024ab2d`(thinking)、`179e4ffd`(text)
- `msg_011ChXEfno4kXbFBq1hCKYbx` → `ca542198`(thinking)、`a0920c3d`(text)

「消息编号 = 这条消息第一行记录的 uuid」在事件流里同样成立：第一行那条 `session.append` 先到，它的 uuid 就是它。

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -8 | 0 | +4 | — | +5254（按接收时刻）| +5146 | -2 |
| text | -38 | 0 | +4 | — | +129（按接收时刻）| +21 | -20 |
| thinking | -7 | 0 | +4 | — | +2243（按接收时刻）| +2158 | -2 |
| text | -31 | 0 | +18 | — | +117（按接收时刻）| +31 | -6 |
| thinking | -9 | 0 | +2 | — | +1226（按接收时刻）| +1125 | -4 |
| text | -51 | 0 | +18 | — | +133（按接收时刻）| +32 | -9 |

- 最后一个片段到 `session.append`：最小 7 / 中位 20 / p90 38 / 最大 51 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 104 / 中位 678 / p90 2242 / 最大 5253 毫秒
- `session.append` 到整轮 `turn.complete`：最小 21 / 中位 578 / p90 2158 / 最大 5146 毫秒——**每个块一写完就报，不是等一轮结束**
- `next(e)` 落定的那一刻直接去读会话文件：20 次里只有 1 次文件里已经有了这一行——文件是真晚写，不是监视慢

被打断的回合：
- `session.stop` 到 `turn.complete`：37 毫秒；`turn.complete`：isAborted=True、reason=`aborted`、answer 长 429 字
- 打断前流出来的正文片段共 101 段、429 字
- 打断之后到这一轮结束之间还有的事件：{('session.append', 'text'): 2}
- 这段时间里文件里新增的 user/assistant/system 行：[('assistant', 'text', None, 485), ('user', 'text', None, 59)]
- 打断后仍落盘的助手正文 429 字，等于打断前流出来的 429 字
- `session.stop` 到 `turn.complete`：4150 毫秒；`turn.complete`：isAborted=True、reason=`aborted`、answer 长 264 字
- 打断前流出来的正文片段共 0 段、0 字
- 打断之后到这一轮结束之间还有的事件：{('session.append', 'text'): 5, ('turn.step', 'begin'): 1, ('turn.step', 'engine'): 6, ('turn.step', 'thinking'): 1, ('session.append', 'thinking'): 1, ('turn.step', 'text'): 42}
- 这段时间里文件里新增的 user/assistant/system 行：[('assistant', 'text', None, 485), ('user', 'text', None, 59), ('user', 'text', None, 59), ('assistant', 'thinking', None, 1159), ('assistant', 'text', None, 310), ('user', 'text', None, 59)]
- 打断后仍落盘的助手正文 429 字，不等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 0 字，等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 264 字，不等于打断前流出来的 0 字
- `session.stop` 到 `turn.complete`：7997 毫秒；`turn.complete`：isAborted=True、reason=`aborted`、answer 长 130 字
- 打断前流出来的正文片段共 0 段、0 字
- 打断之后到这一轮结束之间还有的事件：{('session.append', 'text'): 8, ('turn.step', 'begin'): 2, ('turn.step', 'engine'): 12, ('turn.step', 'thinking'): 3, ('session.append', 'thinking'): 2, ('turn.step', 'text'): 64}
- 这段时间里文件里新增的 user/assistant/system 行：[('assistant', 'text', None, 485), ('user', 'text', None, 59), ('user', 'text', None, 59), ('assistant', 'thinking', None, 1159), ('assistant', 'text', None, 310), ('user', 'text', None, 59), ('user', 'text', None, 59), ('assistant', 'thinking', None, 1375), ('assistant', 'text', None, 170), ('user', 'text', None, 59)]
- 打断后仍落盘的助手正文 429 字，不等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 0 字，等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 264 字，不等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 0 字，等于打断前流出来的 0 字
- 打断后仍落盘的助手正文 130 字，不等于打断前流出来的 0 字

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| E1-单次-hc-interrupt（被打断，没有请求结束事件） | 0 | 108（其中 engine 6、stop 0）| 101 / 429 | 1 / 0 | 0 / 0 | 6501 | 最小 4 / 中位 50 / p90 54 / 最大 113 | 0 |
| E2-单次-keys-esc（被打断，没有请求结束事件） | 0 | 49（其中 engine 6、stop 0）| 42 / 264 | 1 / 0 | 0 / 0 | 3047 | 最小 0 / 中位 50 / p90 54 / 最大 295 | 1 |
| E3-连按两次（被打断，没有请求结束事件） | 0 | 30（其中 engine 6、stop 0）| 22 / 130 | 2 / 0 | 0 / 0 | 2784 | 最小 25 / 中位 50 / p90 52 / 最大 53 | 0 |

- 正文片段间隔（全部轮次合并）：最小 0 / 中位 50 / p90 54 / 最大 295 毫秒
- 正文片段大小：最小 1 / 中位 5 / p90 8 / 最大 10 字符
- 正文合计 165 段，流式用时合计 12.3 秒 → 平均每秒 13 段；各轮：E1-单次-hc-interrupt 16 段/秒、E2-单次-keys-esc 14 段/秒、E3-连按两次 8 段/秒
- 思考片段 4 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「E1-单次-hc-interrupt」用时 8.1 秒，期间共上报 147 条

## 前提 3：会话号 → 进程 → 终端的反查

（这次运行里没有反查记录。）

## 前提 4：接收端重启后 Mods 多久重新报到


接收端不在时，上报失败的样子（下一次成功时整批补报）：
- 6 次 `turn.step`：`herdr-spike-probe: $.http.fetch(http://127.0.0.1:54779/spike-report) failed: user-cancel`，失败用时 最小 0 / 中位 1 / p90 3 / 最大 3

报到（hello）共 7 次：{'start': 1, 'resync': 6}

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

（这次运行里没有相关记录。）

## 附带发现：vim 编辑模式下的打断

- 从 `INSERT` 里开始的一轮，hc interrupt：`session.stop` **没收到**；hc 的回答 `{"key": "esc", "outcome": "still_working"}`；按完输入框是 `没有指示（NORMAL）`
- 从 `INSERT` 里开始的一轮，hc keys esc：`session.stop` **没收到**；按完输入框是 `没有指示（NORMAL）`
- 从 `INSERT` 里开始的一轮，连按两次 esc：`session.stop` 收到了，turn.complete 的 isAborted=True
