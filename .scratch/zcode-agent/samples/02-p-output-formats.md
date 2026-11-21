# 样例 02：`-p` headless 输出格式（Q2b）

> `--output-format text|json|stream-json`（0.18.0 帮助未列出但有效，优先于 `--json`）。
> 注意参数序：`-p` 会吞后面的旗标，要写 `--resume <sid> -p "<text>"` 而不是 `-p … --resume`。
> 会话 id 形如 `sess_<uuid>`；回合 id `turn_<uuid>`；消息 id `msg_<运行id>_<uuid>`；输入 id `query_<uuid>`。

## json（一次性结果）

```
$ zcode --resume sess_xxx -p "Reply with exactly the word OK and nothing else" --output-format json
```

```json
{
  "sessionId": "sess_<uuid>",
  "traceId": "<uuid>",
  "turnId": "turn_<uuid>",
  "response": "<assistant 全文>",
  "usage": {
    "source": "provider",
    "modelRequestCount": 1,
    "inputTokens": 26994, "outputTokens": 44, "totalTokens": 27038,
    "cacheReadTokens": 2432, "cacheWriteTokens": 0, "reasoningTokens": 0,
    "webFetchRequests": 0, "webSearchRequests": 0
  },
  "eventCount": 55,
  "projection": {
    "status": "idle", "turnCount": 1,
    "totalTokenCount": 27038, "contextUsed": 27038, "contextWindow": 200000
  }
}
```

## stream-json（NDJSON，一行一事件）

事件帧统一信封：`{eventId, payload, seq, sessionId, timestamp, traceId, type}`（turn 期帧另带 `turnId`）。
一次续推实测 86 行，类型分布与形状：

| type | 个数 | payload 关键字段 |
|---|---|---|
| `session.resumed` | 1 | `{directory, messageCount, partCount, interruptedToolCount, recoveredCompactTimelineCount, recoveredSteerInputCount, resumedTodoCount}` |
| `session.titleUpdated` | 1 | `{previousTitle, source, title}` |
| `turn.started` | 1 | `{turnNumber, input, messageId, inputId, queryId, foregroundExecutionId, intent:{sourceCommandId, queueItemId, …}, executionStartedAt}` |
| `model.streaming` | 69 | `{assistantMessageId, delta, done, kind}`；kind=`start` → 中间 `delta:"…"` → `finish`（`done:true`）。**块级流式（整事件一个 delta 串），非字符级** |
| `session.updated` | 12 | 杂项投影：hooks 执行（`{descriptor:{executionMode, executionType, sourceKind, sourcePath, timeoutMs}, hookEventName, hookIndex, hookCount, hookInvocationId}`）、状态推进等 |
| `turn.completed` | 1 | `{response, tokenCount, usage{…}, toolCallCount?, …}` |
| `result` | 1 | 终帧（无 eventId/seq，扁平）：`{type:"result", sessionId, traceId, turnId, response, usage, projection?}` |

样例（内容打码）：

```json
{"eventId":"<uuid>","payload":{"directory":"/private/tmp/zcode-spike/proj","messageCount":8,"partCount":11,…},"seq":2,"sessionId":"sess_<uuid>","timestamp":1795195043670,"traceId":"<uuid>","type":"session.resumed"}
{"eventId":"<uuid>","payload":{"assistantMessageId":"msg_<id>","delta":"","done":false,"kind":"start"},"seq":12,"sessionId":"sess_<uuid>","timestamp":…,"type":"model.streaming"}
{"eventId":"<uuid>","payload":{"assistantMessageId":"msg_<id>","delta":"<增量文本>","done":false,"kind":"…"},"seq":13,…,"type":"model.streaming"}
{"type":"result","sessionId":"sess_<uuid>","traceId":"<uuid>","turnId":"turn_<uuid>","response":"<全文>","usage":{…}}
```

## 派生要点（bridge 消费视角）

- 流式渲染吃 `model.streaming`（按 `assistantMessageId` 聚合、`delta` 追加、`finish` 收尾）。
- 状态派生吃 `turn.started`/`turn.completed`/`result.projection.status`（idle/working 语义齐）。
- `session.resumed` 给全量基线（messageCount/partCount），配合读路径快照。
- 退出码：成功 0；参数错 1。文档警告：权限拒绝可能以工具错误继续、退出码不反映工具失败。
