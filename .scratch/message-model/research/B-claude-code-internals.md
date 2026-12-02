# B. Claude Code 自己怎么排一段对话（2.1.333 二进制逆向）

来源：`~/.bun/install/global/node_modules/@anthropic-ai/claude-code-darwin-arm64/claude`（bun 编译 Mach-O，`claude --version` = 2.1.333）。`strings -n 8` 抽出
`research/cc-strings.txt`（92 MB）。下文 `L数字` 都是这个文件里的行号；代码是压缩后的原样，变量名无意义。包里没有 CHANGELOG 文件，changelog 文本嵌在二进制里。

## 1. 结论先说

1. **对话顺序 = 从叶子沿 `parentUuid` 往回走，再反转**。不是文件顺序，也不是时间戳顺序。
2. **`queued_command` 附件就是一条普通的链上消息**（`type:"attachment"` 在加载器里算 `"message"`）。它挂在"tool_result → hook 附件"之后，下一条 assistant 的 `parentUuid` 指向它。所以它在链上的位置就是它被"吸收"进这一轮的位置。
3. **TUI 渲染 queued_command 用的是"用户输入"组件**（和普通用户消息同一个 `wTe`），按链上位置原地画出，不放到末尾。
4. **`queue-operation` 行不进对话**（加载器把它标成 `"ignored"`），只是排队状态的流水账：`enqueue` / `dequeue` / `remove` / `popAll`。
5. **附件的 `timestamp` 是"敲下回车"的时间（enqueue 时刻），比前后几条都早**。按时间戳排序会把它挪到 tool_use 之前，是错的。

## 2. 加载 / --resume：从叶子沿 parentUuid 回溯

**加载器先分类**（L439898）：
```js
Pvr={user:"message",assistant:"message",system:"message",attachment:"message",progress:"message",
     "queue-operation":"ignored","api-request":"ignored",...,"file-history-snapshot":"cleared",
     "attribution-snapshot":"last","custom-title":"repeat","ai-title":"repeat",...}
```
"message" 类按 `uuid` 存进一张 Map（`y`）。同一个 uuid 出现多次时后写入的覆盖前面的，这就是去重（这一条是推断）。

**选叶子**（L439961，`nbe`）：
```js
let eo=c6(y.values(),(Lr)=>Fo.has(Lr.uuid)&&(Lr.type==="user"||Lr.type==="assistant"));
...let qo=i8n(y,eo);
```
`Fo` 是 `leafUuids`，来源包括 `{"type":"last-prompt","leafUuid":...}` 行（L439950 附近有多处写/读 last-prompt）。`c6` 在候选里挑 **timestamp 最新** 的那条（L439950）。也就是说，叶子取最新的 user/assistant 叶子。

**回溯建链**（L439950，`i8n`，相当于 buildConversationChain）：
```js
function i8n(e,n,r){let g=[],h=new Set,...,k=n;
 while(k){ if(h.has(k.uuid)){i(Error(`Cycle detected in parentUuid chain ...`));l("tengu_chain_parent_cycle",{});break}
   h.add(k.uuid),g.push(k); let N=k.parentUuid; if(!N)break;
   let z=e.get(N); if(!z||h.has(z.uuid)){ if(z=DUl(y,e,k,h),z) l("tengu_chain_timestamp_fallback",{}) }
   k=z }
 if(g.reverse(), ...) ...; let R=tNr(e,g,h); return YDr(n,R,h,...),Xpn(e,R,h),R }
```
- 父节点缺失时，`DUl`（L436226）在**同一 `isSidechain` 侧**按时间戳找"之前最近的一条"顶上（timestamp fallback）。
- 之后还有补救步骤：把并行工具调用的 tool_result 捞回链上（`tengu_chain_parallel_tr_recovered`、`..._recovered_by_call_id`）。
- 没链好的记录会被丢掉，同一行（L439950）有一条明文警告：*"Conversation reconstruction walks parentUuid from the last record, so unlinked records are dropped — the file's producer must chain records (parentUuid null on the first, the previous record's uuid on each subsequent one)."*

**写入端的链**（L439929）：
```js
let un={parentUuid:ln?null:Ct,logicalParentUuid:ln?Ye:void 0,isSidechain:n,...}
```
`Ct` 一般是上一条的 uuid。user 行带 `sourceToolAssistantUUID` 时，父节点改指那个 assistant（tool_result 挂回发起 tool_use 的那一条）。

**compact**：`compact_boundary` 系统行的 `parentUuid:null`，用 `logicalParentUuid` 记逻辑前驱（L442813 `zbn`）。`isCompactSummary:true` 的 user 行是摘要。回溯走到 boundary 就停（`parentUuid` 为 null），所以 resume 只看到压缩后的那一段。

## 3. queued_command 是怎么产生的（"steer"）

1. **敲回车**：消息进 messageQueue，同时写一行 `queue-operation`（L439982）：
   ```js
   zi={type:"queue-operation",operation:as,timestamp:...,sessionId:B(),...content,...reason,...commandUuid,...deliveryId}
   ```
   代码里出现的 operation 有：`enqueue`、`dequeue`、`remove`（带 reason，例如 `dropped_by_hook` / `cleared_on_canc…`）、`popAll`。
2. **回合内吸收**：query 循环每跑完一步工具，都会算一遍附件。附件生产者列表里有 `lm("queued_commands",()=>Vwe(...))`（L442312）。`Vwe` 就是日志里写的 `getQueuedCommandAttachments`，只收 `mode` 为 `prompt` / `task-notification` 的命令（`sta=new Set(["prompt","task-notification"])`），构造出（L442315）：
   ```js
   return{type:"queued_command",prompt:we,source_uuid:z,delivery_id:N.deliveryId,...,commandMode:N.mode,
          origin:XQ(...N.origin),timestamp:N.timestamp,isMeta:N.isMeta,...,
          ...N.mode==="prompt"&&!N.isMeta&&Na(N.origin)&&...&&{humanTurn:!0}, ...}
   ```
   吸收之后执行 `consume(...,{reason:"absorbed_mid_turn"})`（L448799）。另外几种 consume 理由：`delivered_as_tool_result`、`stored_at_idle`、`written_at_exit`、`carried_to_background`、`delivered_to_agent`。
3. **发给模型时的文本**：human 来源的消息包成 system-reminder（L433972 / L442817，`rse` 里 `case"human": return Qdr(e)`）：
   > The user sent a new message while you were working: … This is how Claude Code surfaces messages the user sends mid-turn — within the running turn, often alongside the next tool result, rather than as a separate conversation turn. Address the message above as you continue this turn.

   包好的文本以 `rendered` + `renderedRole:"system"` 的形式存在同一条附件行里。
4. **没被吸收的情况**：回合在吸收前就结束了，消息就留在队列里，下一轮作为普通 user prompt 发出去。这条 user 行带 `promptSource`，取值有 `typed` / `queued` / `suggestion_accepted` / `sdk` / `system`（L439901 `tHr`）。对应的 `queue-operation` 是 `dequeue`（从代码推断：出队时调用 `g("dequeue")`；本仓 jsonl 抽样里没撞到实例）。

## 4. 实测样本（本仓 session `1f02750a…`，正文已替换）

文件顺序（只保留关键字段；uuid 取前 8 位；时间是 UTC 时:分:秒）：
```
assistant  uuid=dc420e9b parent=19608192 ts=08:38:17.745  [tool_use]
queue-op   enqueue                        ts=08:38:20.165  content=<文本>
attachment uuid=fb5d574a parent=dc420e9b ts=08:38:17.857  hook_success
user       uuid=ff867dfb parent=dc420e9b ts=08:38:28.448  [tool_result]
attachment uuid=60cb2106 parent=ff867dfb ts=08:38:28.439  hook_success
queue-op   remove                         ts=08:38:28.587  content=<文本>
attachment uuid=7be491c9 parent=60cb2106 ts=08:38:28.558  hook_success
attachment uuid=dece6f0f parent=7be491c9 ts=08:38:19.969  queued_command prompt/human   ← 时间戳更早
assistant  uuid=9156597e parent=dece6f0f ts=08:38:31.402  [thinking]                     ← 父 = queued_command
```
附件行全貌：
```json
{"parentUuid":"dfbd1177-…","isSidechain":false,"type":"attachment","uuid":"605b5986-…",
 "timestamp":"2026-11-23T08:37:04.682Z",
 "attachment":{"type":"queued_command","prompt":"<文本>","source_uuid":"216e5435-…","delivery_id":"e6cb1259-…",
   "commandMode":"prompt","origin":{"kind":"human"},"timestamp":"2026-11-23T08:37:04.682Z","humanTurn":true},
 "rendered":[{"content":"<system-reminder>\nThe user sent a new message while you were working:\n<文本>\n\nThis is how Claude Code surfaces …\n</system-reminder>"}],
 "renderedRole":"system","sessionId":"…","version":"2.1.330"}
```
要点：
- `enqueue`（敲回车）→ `remove`（被本轮吸收）这一对，正好夹住吸收这条消息的那一步。
- 附件的 `timestamp` = 入队时间，不是写盘时间。
- 链：tool_result → hook… → **queued_command** → 下一条 assistant。

## 5. TUI 怎么渲染

附件渲染 switch 里（L458676）：
```js
case"queued_command":{ Go=G7(a.prompt).trim(); ... F={text:Go,type:"text"} ...
  Ae=e(wTe,{addMargin:m,param:F,verbose:c,isTranscriptMode:p,messageId:C,origin:V,isOwnWords:q,
            taskDelivery:a.taskDelivery,followsSpeakerLabel:N,...}); ... return r(ee,{compact:!0,children:[Ae,Ke]}) }
```
`wTe` 就是普通用户消息的组件（同一行 `function wTe(d){... if(w?.kind==="plugin"&&!P) ...}`）。只有 plugin 来源会换成带插件标签的变体；human 来源**按普通用户气泡画，不带额外的"排队"标签**，位置在链上原地（tool 结果之后、下一段 thinking 之前）。粘贴的图片紧跟在后面画（`Xr`）。还没吸收时，消息显示在输入框下方，提示 "Press up to edit queued message"。

**远程客户端（bridge / claude.ai 镜像）的可见性过滤**（L437320，`OFe`）：
```js
if(e.type==="attachment"){ ...; return e.attachment.type==="queued_command"&&e.attachment.commandMode==="prompt"
   &&!e.attachment.isMeta&&gnn(e.attachment.origin) }
return e.type==="user"||e.type==="assistant"&&!jH(e)||e.type==="system"&&(...)
```
Anthropic 自己给手机端 / 网页镜像的规则是：**`queued_command` + `commandMode:"prompt"` + 非 `isMeta` + origin 为人（或 plugin）就展示**，其余附件一律不展示。判断"这一轮是谁发起的"时，也把 `queued_command && origin.kind==="human"` 和普通 user 行同等对待（L435029 `ehd`）。SDK 的 schema 也把它当成 user 的同类（L437528：`commandMode: ["prompt","bash"]`）。

## 6. changelog 佐证（嵌在二进制里）

- "[VSCode] Fixed queued messages and attached files showing in reverse order after a conversation was reopened"：说明 reopen 后的顺序以链为准，按别的方式排就会出错。
- "Changed SDK and `claude -p` mid-turn messages to count as the user's …"

## 7. 对 bridge 重设计的含义

1. 快照应该从叶子沿 `parentUuid` 回溯建链（叶子取 last-prompt 的 leafUuid，或最新的无子 user/assistant）。最低限度也要保持文件顺序，**绝不能按 timestamp 排**。
2. 把 `attachment.queued_command` 中 `commandMode=="prompt" && !isMeta && origin.kind=="human"` 的，当成用户消息放在它的链位置上。文本取 `attachment.prompt`（字符串或 content 数组），**不要**用 `rendered`。
3. `queue-operation` 不进消息列表。它可以做实时信号：`enqueue` 表示"排队中"（可显示为待发送），之后出现 `remove` 表示已被本轮吸收（等对应的 queued_command 行落盘），`dequeue` 表示成了下一轮的 prompt（等带 `promptSource` 的 user 行落盘）。
4. 继续跳过：`isCompactSummary` 行（或单独折叠显示）、`isMeta`、`isSidechain:true`、带 `sourceToolAssistantUUID` / `toolUseResult` 的 user 行（这些都是工具结果）。走到 compact_boundary 就停。
