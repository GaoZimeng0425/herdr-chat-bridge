# 实验证据：herdr-mods-spike-p4e

时间线 738 条（Mods 上报 424、会话文件行 170）；会话号：['53d0db97-42f6-41a3-a585-190fc345e079', 'cb51c8fd-fc11-4034-8ee2-125bcb2d4a36']

## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个

这一轮实验里 `session.append` 共报来 **63** 条（带 uuid 的 63 条）；会话文件里带 uuid 的行 **84** 行。

- **按 uuid 在文件里找到的：50/63**，没有一条 uuid 相同而内容对不上。其中 43 条文字逐块相同；7 条 uuid 相同、只是文件换了种记法（见下）。
- uuid 相同、只是两边记法不同的：
  - 6 条 attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）
  - 1 条 attachment:poll_events

报了、但文件里没有这个 uuid 的（不是聊天内容）：
- 13 条 `message.type=user`、`door=queue`：引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话

文件里带 uuid、却没有任何 `session.append` 的行：
- 4 行 `attachment` / `prompt_snapshot`
- 2 行 `attachment` / `hook_success`
- 2 行 `attachment` / `hook_additional_context`
- 2 行 `attachment` / `environment`
- 2 行 `attachment` / `model`
- 2 行 `attachment` / `language`
- 2 行 `attachment` / `repl_mcp_needs_auth`
- 2 行 `attachment` / `agent_listing_delta`
- 2 行 `attachment` / `mcp_instructions_delta`
- 2 行 `attachment` / `skill_listing`
- 2 行 `attachment` / `async_hook_response`
- 2 行 `attachment` / `instructions`
- 2 行 `attachment` / `session_context`
- 2 行 `attachment` / `date`
- 2 行 `attachment` / `credential_org`
- 2 行 `attachment` / `repl_mcp_servers`

文件里的 user / assistant 行共 24 行，其中没被报上来的 **0** 行（全部都报了）。

并排样本（同一个 uuid 两边的样子，各取第一条）：

| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |
|---|---|---|---|---|
| 用户输入 | `201454a7-2736-4d88-88d6-38d13a8b2b2e` | `201454a7-2736-4d88-88d6-38d13a8b2b2e` | `user` [{"type": "text", "text": "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每个数字单独一行，后面跟一句 15 字的… | `user` [["text", "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每个数字单独一行，后面跟一句 15 字的中文短语。"]] |
| 助手·思考 | `ecc90548-4a05-42f2-a441-bd39add46e3f` | `ecc90548-4a05-42f2-a441-bd39add46e3f` | `assistant` [{"type": "thinking", "thinking": "", "signature": "CAQSqmEKEAgUGAI4AUIIdGhpbmtpbmcSDFs5Pi… | `assistant` [["thinking", ""]] |
| 助手·正文 | `a86025e0-af2a-412c-9b27-fd39956dd5f3` | `a86025e0-af2a-412c-9b27-fd39956dd5f3` | `assistant` [{"type": "text", "text": "1 春风吹过山岗带来花开的清香气息\n2 夏日午后蝉鸣声声回荡在树林之间\n3 秋天的落叶铺满了小路一片金黄色\n4 冬夜炉火… | `assistant` [["text", "1 春风吹过山岗带来花开的清香气息\n2 夏日午后蝉鸣声声回荡在树林之间\n3 秋天的落叶铺满了小路一片金黄色\n4 冬夜炉火温暖着归家人冰冷的双手\n5 清… |
| 助手·工具调用 | `36ce622f-dd47-472c-a124-62698397c0ab` | `36ce622f-dd47-472c-a124-62698397c0ab` | `assistant` [{"type": "tool_use", "id": "toolu_0178LZunMdKoYirLxsFpnXxt", "name": "REPL", "input": {"c… | `assistant` [["tool_use", "toolu_0178LZunMdKoYirLxsFpnXxt", "REPL", "{\"code\": \"(await $`sleep 9; ec… |
| 工具结果 | `6f60f98b-864e-4cee-8b4d-21088368bc58` | `6f60f98b-864e-4cee-8b4d-21088368bc58` | `user` [{"tool_use_id": "toolu_0178LZunMdKoYirLxsFpnXxt", "type": "tool_result", "content": "(dis… | `user` [["tool_result", "toolu_0178LZunMdKoYirLxsFpnXxt", "(dispatched #1)", false]] |
| 系统提示 | `ce2d592e-55e9-4a8a-aeee-d43313f5ef5e` | `ce2d592e-55e9-4a8a-aeee-d43313f5ef5e` | `system` [{"type": "text", "text": "claude-mem: its classic.SessionStart hook was skipped. \"cc-plu… | `system` [["text", "claude-mem: its classic.SessionStart hook was skipped. \"cc-plugin-sec-default\… |

同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：
- `msg_011ChXCWRiKAqoTZfjeS3MQk` → `ecc90548`(thinking)、`a86025e0`(text)

「消息编号 = 这条消息第一行记录的 uuid」在事件流里，报上来的行里**成立**（1 组跨多行的消息：0 组有行没报上来，0 组到达顺序和文件行序不一致；成立的意思是第一行那条 `session.append` 先到，它的 uuid 就是它）

## 前提 2：`session.append` 相对 `turn.step` 的触发时机

每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。

| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |
|---|---|---|---|---|---|---|---|
| thinking | -12 | 0 | +4 | +8560 | +8694（按接收时刻）| +8679 | -5 |
| text | -8 | 0 | +3 | +33 | +168（按接收时刻）| +152 | -2 |
| tool_use | -3 | 0 | +2 | +34 | +264（按接收时刻）| +11366 | -15 |
| tool_use | — | 0 | +1 | +1196 | +103（按接收时刻）| +1312 | -2 |
| text | -6 | 0 | +2 | +28 | +258（按接收时刻）| +144 | -2 |
| tool_use | -7 | 0 | +3 | +35 | +247（按接收时刻）| +1172 | -8 |
| text | -2 | 0 | +1 | +11 | +238（按接收时刻）| +121 | -1 |
| text | -1512 | 0 | +3 | +27 | +266（按接收时刻）| +161 | -2 |
| text | -89 | 0 | +4 | +22 | +244（按接收时刻）| +143 | -1 |
| text | -8 | 0 | +3 | +27 | +256（按接收时刻）| +149 | -4 |

- 最后一个片段到 `session.append`：最小 2 / 中位 8 / p90 89 / 最大 1512 毫秒
- `session.append` 到文件里出现这一行（接收端 20ms 一看）：最小 102 / 中位 251 / p90 265 / 最大 8693 毫秒
- `session.append` 到整轮 `turn.complete`：最小 121 / 中位 156 / p90 8679 / 最大 11366 毫秒
- 「写完一块就报」的判据：一块报上来之后它所属的模型请求还接着跑了 200 毫秒以上的，**有 2 块——每个块一写完就报，不是等请求结束、也不是等一轮结束**
- `next(e)` 落定的那一刻直接去读会话文件：38 次里只有 1 次文件里已经有了这一行——文件是真晚写，不是监视慢

（这次运行里没有被打断的回合。）

## `turn.step` 片段的频率与数量级

| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |
|---|---|---|---|---|---|---|---|---|
| T-进行中重启 | 0 | 152（其中 engine 9、stop 1）| 91 / 590 | 51 / 0 | 0 / 0 | 68126 | 最小 1 / 中位 50 / p90 53 / 最大 4103 | 0 |
| T-长工具 | 0 | 22（其中 engine 4、stop 1）| 0 / 0 | 0 / 0 | 16 / 88 | 2171 | — | 0 |
| T-长工具 | 1 | 7（其中 engine 5、stop 1）| 1 / 6 | 0 / 0 | 0 / 0 | 1181 | — | 0 |
| S0-正常 | 0 | 8（其中 engine 4、stop 1）| 0 / 0 | 0 / 0 | 2 / 0 | 1600 | — | 0 |
| S0-正常 | 1 | 8（其中 engine 5、stop 1）| 2 / 15 | 0 / 0 | 0 / 0 | 829 | 最小 1 / 中位 1 / p90 1 / 最大 1 | 1 |
| S1-慢接收端-await | 0 | 8（其中 engine 5、stop 1）| 2 / 15 | 0 / 0 | 0 / 0 | 4036 | 最小 1506 / 中位 1506 / p90 1506 / 最大 1506 | 0 |
| S2-慢接收端-fire | 0 | 3（其中 engine 2、stop 0）| 1 / 7 | 0 / 0 | 0 / 0 | 874 | — | 0 |
| S3-恢复后 | 0 | 8（其中 engine 5、stop 1）| 2 / 15 | 0 / 0 | 0 / 0 | 998 | 最小 88 / 中位 88 / p90 88 / 最大 88 | 0 |

- 正文片段间隔（全部轮次合并）：最小 1 / 中位 50 / p90 53 / 最大 4103 毫秒
- 正文片段大小：最小 3 / 中位 7 / p90 8 / 最大 9 字符
- 正文合计 96 段，流式用时合计 71.1 秒 → 平均每秒 1 段；各轮：T-进行中重启 1 段/秒、S0-正常 2 段/秒、S3-恢复后 2 段/秒
- 思考片段 51 段，字符数：最小 0 / 中位 0 / p90 0 / 最大 0（这个模型/设置下思考正文是空的，只有签名）
- 最长的一轮「T-进行中重启」用时 69.3 秒，期间共上报 194 条

## 前提 3：会话号 → 进程 → 终端的反查

（这次运行里没有反查记录。）

## 前提 4：接收端重启后 Mods 多久重新报到

- `idle-ticks`：{"rx_gaps_ms": [5001, 5001, 5001], "mod_gaps_ms": [5003, 5001, 5001]}
- `restart-idle`：{"down_s": 8, "recovered_after_ms": 1956, "first": "hello", "reason": "timer"}
- `restart-midturn`：{"down_s": 4, "recovered_after_ms": 46, "first": "turn.step", "reason": null}
- `ticks-during-tool-turn`：{"count": 2, "at_ms": [4737, 9739]}
- `clear-then-tick`：{"old_sid": "53d0db97-42f6-41a3-a585-190fc345e079", "new_sid": "cb51c8fd-fc11-4034-8ee2-125bcb2d4a36"}
- `restart-newport`：{"recovered_after_ms": 3959, "port": 51531}

接收端不在时，上报失败的样子（下一次成功时整批补报）：
- 81 次 `turn.step`：`herdr-spike-probe: $.http.fetch(http://127.0.0.1:51142/spike-report) failed: ECONNREFUSED: ECONNREFUSED: Unable to connect. Is the computer able to access the url?`，失败用时 最小 0 / 中位 1 / p90 2 / 最大 4
- 2 次 `hello`：`herdr-spike-probe: $.http.fetch(http://127.0.0.1:51142/spike-report) failed: ECONNREFUSED: ECONNREFUSED: Unable to connect. Is the computer able to access the url?`，失败用时 最小 0 / 中位 1 / p90 2 / 最大 2

报到（hello）共 27 次：{'start': 1, 'timer': 25, 'resync': 1}

接收端慢的时候（正文片段的上报每条要等 1.5 秒才回）：

| 轮 | 上报方式 | 整轮用时（秒） | 正文段数 | 片段到达 Mods 的间隔（毫秒） | 最后一条上报到达 |
|---|---|---|---|---|---|
| S0-正常 | 正常 | 3.2 | 2 | 最小 1 / 中位 1 / p90 1 / 最大 1 | 整轮结束前 0.12 秒 |
| S1-慢接收端-await | await：上报完才放下一段 | 4.5 | 2 | 最小 1506 / 中位 1506 / p90 1506 / 最大 1506 | 整轮结束前 1.67 秒 |
| S2-慢接收端-fire | fire：不等上报 | 1.4 | 2 | 最小 89 / 中位 89 / p90 89 / 最大 89 | 整轮结束后 1.3 秒 |
| S3-恢复后 | 正常 | 1.6 | 2 | 最小 88 / 中位 88 / p90 88 / 最大 88 | 整轮结束前 0.15 秒 |

- fire 模式下这一请求排进后台队列 8 条、丢 0 条；钩子返回后队列发完了：收到「队列发完」是在整轮结束后 2.8 秒（排队 8 条、丢 0 条）

## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`

（这次运行里没有相关记录。）

