# 票 06 实测：工具调用的原始形状（2026-12-01）

实验台 `scripts/mods-spike/spike.py` 的新场景 `p06`（Claude Code 2.1.332，Opus 5.5，用户环境：REPL 模式 + bypassPermissions），
探测 Mods 订阅全部事件、原样上报。一轮三次 Bash（`sleep 2; echo hello` / `ls` 一个不存在的目录 / `seq 1 300000`），再一轮一次 Read。
接收端只绑回环、场景结束即关；实验会话已按会话号 `cleanup --yes` 清掉。时间是相对第一条上报的毫秒数。

## 结论

1. **模型调的是外壳**：`turn.step` 的工具片段（`{"kind":"tool","name":"REPL"|"Poll","id":"toolu_…"}` + 一串 `input` 片段）和
   `response` 门落盘的 `tool_use` 都是 `REPL`（入参是一段 JS）与 `Poll`（等脚本结果）。REPL 的结果是 `(dispatched #N)`，
   Poll 的结果是一大段事件 XML。
2. **真正的工具只在 `tool.call` 与「合成行」里**：脚本里每一次调用触发一次 `tool.call`（`tool` = 真正的工具名，
   `tool_use_id` = `repl_<uuid>`，**入参字段与 `tool` / `tool_use_id` 平铺在事件顶层**）；REPL / Poll 本身**不触发** `tool.call`。
   引擎随后在 `response` 门补写一行助手记录（`origin.model` = `<synthetic>`，事件里的 message 没有 `role`，文件里
   `message.id` 是一个 UUID、`model` 是 `<synthetic>`），再在 `tool-result` 门补写它的结果行——**在工具跑完之后**，
   而且排在 Poll 的结果之后。
3. **成功的结果在文件里是空串**：合成行的 `tool_result.content` 成功时是 `""`（`is_error: false`），失败时是错误文本
   （`"Exit code 1\nls: …: No such file or directory"`，`is_error: true`）。`tool.call` 的结束值里有真实输出（如
   `stdout: "hello"`），但文件里没有——用户定：卡片预览跟文件一致（2026-12-01）。
4. **一个调用号下会来好几次 `tool.call`**：`seq 1 300000`（约 2 MB）的输出被存进 `tool-results/<id>.txt`，REPL 随后在
   **同一个调用号**（`repl_62268f7f…`）下连着 18 次 `Read` 分段读它；文件里只落一条合成行（`Read`，结果 `""`）。
5. 还有一种挂不上的结果：REPL 脚本的汇总（`tool_use_id` = `script_<uuid>_0`，`tool-result` 门，内容是脚本的返回值，可能很大），
   文件里不是 user 记录，归一化挂不上任何卡。

## 时间线（T1 第一次 Bash）

```
  8612 session.append response  assistant [thinking]                      ← 思考行
  8626 turn.step chunk           {"kind":"tool","index":1,"name":"REPL","id":"toolu_01R3…"}
  8630…9372 turn.step chunk      {"kind":"input","json":"{\"code\": \"await tools.Bash(…"} ×22
  9389 session.append response  assistant [tool_use REPL toolu_01R3…]
  9811 tool.call before         {"command":"sleep 2; echo hello","description":"Sleep 2s then print hello","tool":"Bash","tool_use_id":"repl_6e27…"}
  9812 session.append tool-result user [tool_result toolu_01R3… "(dispatched #1)"]
 10555 tool.check / 10600 tool.run（ls 那次 tool.check 的命令被用户的 rtk 钩子改写成 `rtk ls …`，tool.call 与合成行里是改写前的）
 14151 tool.call after          {"result":{"stdout":"hello",…}}
 14436 session.append tool-result user [tool_result script_6697…_0 "\n<result>{ stdout: 'hello', …"]
 14509 session.append response  assistant(origin.model=<synthetic>) [tool_use Bash repl_6e27… {"command":…,"description":…}]
 14534 session.append tool-result user [tool_result repl_6e27… "" is_error=false]
 14584 turn.step begin index=1
```

失败的那次（`ls`）：`tool.call after` = `{"isError":true,"text":"<tool_use_error>Exit code 1…"}`；合成行之后的结果行
`[tool_result repl_05fe… "Exit code 1\nls: /definitely-not-here-06: No such file or directory" is_error=true]`。

## 文件里（同一段）

```
61 assistant msg_011Chb3N…  claude-opus-5-5  [thinking]
62 assistant msg_011Chb3N…  claude-opus-5-5  [tool_use toolu_01R3… REPL]
64 user                                      [tool_result toolu_01R3… "(dispatched #1)"]
76 assistant 6da0dcdf-3017-… <synthetic>     [tool_use repl_6e27… Bash]
77 user                                      [tool_result repl_6e27… ""]
```

## 给实现的输入（06 已按此实现）

- 卡片由 `tool.call` 开（真正的工具名），按调用号去重；调用那一行先落盘的（不经 REPL 的环境）不再开。
- 合成行在文件里自成一条消息：上报带 `synthetic`、不带 `step`，bridge 用行 uuid 当分组键。
- REPL / Poll 外壳在归一化里不出卡（历史与实时同一口径，用户 2026-12-01 定）。
- 体积：Mods 上报前截断——入参每个字符串至多 1000 字，结果至多 2000 字（预览 500 字）。真机端到端：这一轮上报 19 条、
  最大一条 673 字节、合计 3351 字节（`seq 1 300000` 的输出约 2 MB）。
