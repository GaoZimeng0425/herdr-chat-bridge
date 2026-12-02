# 消息模型调研结论（2026-12-02）

> 起因：steer 模式下回复中途说的话在手机上排在最底下、挂「排队中」，重开会话后消失（`queued_command` 被整类跳过）。
> 用户定：不再打补丁，消息逻辑整体重构；先查清「什么样的排序是对的」。三份原始报告在 `research/`：
> A = 开源同类客户端（Heeler / whip / herdrchat 等 8 个），B = Claude Code 2.1.333 二进制内嵌 JS，C = 本机 15 个会话、73,659 行实测。

## 一、Claude Code 自己怎么排（B，权威）

1. **顺着 `parentUuid` 从叶子往上走再反转**，不按文件顺序、不按时间戳。叶子 = `last-prompt` 行记的 `leafUuids` 里最新的 user/assistant。
2. 记录按 uuid 存 Map，重复 uuid 后者覆盖。`compact_boundary` 的 `parentUuid` 为 null，逻辑前驱在 `logicalParentUuid`。
3. **`attachment` 行和 user/assistant/system 一样是消息**；`queue-operation` 行被忽略（不进对话）。
4. 回复中途回车 → 写 `queue-operation enqueue`；下一个工具步骤结束后被吸收成 `queued_command` 附件（`humanTurn:true`，`remove` 原因 `absorbed_mid_turn`）。这一轮在吸收前结束 → 变成下一轮的普通用户 prompt（`dequeue`）。
5. 终端里 `queued_command` 用**和普通用户消息同一个组件**画，在链上的位置，**不带「排队」标**；没被吸收前显示在输入框下方（"Press up to edit queued message"）。
6. Claude Code 给远程客户端的过滤：只显示 `commandMode=="prompt"`、非 `isMeta`、origin 是人（或插件）的 `queued_command`，其余附件一律不显示。正文取 `attachment.prompt`，不取 `rendered`（那是包给模型的 system-reminder）。
7. 内置更新日志里有一条修过「重开会话后排队消息顺序颠倒」。

## 二、实测（C）

- 只有 user / assistant / attachment / system 四类行带 uuid；`queue-operation`、`mode`、`last-prompt`、`api-request*` 等元数据行不在链上。
- 链完整：每个 `parentUuid` 都指向更早的行；**从末行往上的链永远是文件顺序的子序列**。
- 但**单链会漏行**：7,426 行不在叶子链上，主要是挂在 tool_use 下的兄弟（并行 / 流式工具的 tool_result 1,020 行、hook 行等）——只走单链会丢工具结果。
- **改写 / 回退**：4 处两条用户消息同父不同内容，旧的多半没有后续——纯文件顺序会把被放弃的 prompt 留在屏幕上。
- `queued_command` 173 条全在主链上；107 条是人说的（`prompt` + `human`），66 条是任务通知（`task-notification` + `isMeta`）。后面那条 assistant 的 parent 直接指向它（或经它的附件子行）。几乎从不另有一条用户行（仅 3 次，按 `source_uuid` 去重）。
- **同一个 message.id 的多行之间可能夹着 tool_result**（220 对）——按首次出现合并会打乱块的先后。
- **时间戳不能用来排序**：2,492 行比前一行早（`queued_command` 记的是入队时刻、REPL 的 `isVirtual` 合成行等）。

## 三、同类客户端（A）

- 8 个开源客户端全部以 jsonl 重建消息列表，没有一个吃流式增量（herdrchat 读屏显示进行中的预览，落盘后替换）。
- 认真的几个都把 `queued_command`（prompt）当原位用户消息；herdrchat 修过和我们一模一样的 bug（#77）。
- 最好的参考 **Heeler**：照 Claude Code 的读法——按 `parentUuid` 树选当前分支、经 `logicalParentUuid` 接上压缩、从最新叶子往上走、把挂在链上的并行工具结果补回来，最后按字节偏移排序。时间戳只用于显示。格式文档：`research/` 里 A 报告引用的 `claude-code-transcript-format.md`。
- 「排队中」状态来自 `queue-operation`：enqueue 时在列表末尾挂占位，被吸收（remove）或转成下一轮（dequeue）后由原位的正式气泡取代；enqueue / remove 行本身不成气泡。
- 打断标记、API 错误渲染成提示行；`isCompactSummary` 渲染成「已压缩」提示；`isSidechain` 不进主列表；撤回重发（同父新 prompt）删掉旧的。

## 四、对我们现状的结论

| 现状 | 问题 |
|---|---|
| 快照按文件顺序 + 整类跳过 `attachment` | steer 的话（`queued_command`）重开会话就消失 |
| 实时：Mods 只认普通用户行落盘 | steer 的话的临时块永远换不掉，挂在最底下 |
| assistant 行按 message.id 首次出现处合并 | 中间夹 tool_result 时块序会乱 |
| 不看 `parentUuid` | 改写 / 回退后被放弃的分支照样显示 |
| 今天加的「排队」标记建立在「要等这一轮结束才落盘」的旧前提上 | steer 模式下是错的，应撤掉，改由 `queue-operation` 驱动 |
| GLOSSARY「排队」条目 | 过时（steer 模式下回复中途就被吸收） |

## 六、grill 定稿（2026-12-02，/grill-with-docs）

| # | 决定 |
|---|---|
| Q1 | 只显示当前分支：从最新那条顺着 `parentUuid` 往上走、补回挂在链上的兄弟行（并行工具结果等）、按文件先后排；被放弃的分支不显示 |
| Q2 | 正文按「块」原位排：同一 `message.id` 的多行各在自己的位置，只在显示上把相邻的 AI 块成组 |
| Q3 | 交给手机：打开时发一次整串；之后只有四种操作——历史追加一条、历史按编号改一条（工具结果回填）、进行中接字、进行中整段重设。没有插到中间 / 删历史（分支切换只在重开时体现，重开 = 重发整串）。手机不判断语义，每条怎么画由投影层算好放在内容里 |
| Q4 | 「你说的话」统一叫用户消息（普通用户行 + 插入的排队附件，工具结果不算）。用户消息 → 用户气泡；AI 正文 / 思考 / 工具照现在；子代理只显示子任务卡及其报告；hook 注入、任务通知、环境信息等附件主列表不显示；压缩边界 → 一行「已压缩上下文」；打断 / API 出错 → 一行提示。看子代理内部步骤、hook 内容以后另做 |
| Q5 | 待插入的排队那句：列表末尾灰色「等待中」占位；插入（`delivery` 门的附件行到达）或转成下一轮（`prompt` 门的用户行到达）后由正式气泡取代；这一轮结束仍两者皆无 → 视为撤回去掉（撤回本身没有信号） |
| Q6 | 手机发送的占位由 bridge 记「待落盘的发送」、投影层统一出与替换（多设备一致）；手机只在发送请求返回前临时显示 |
| Q7 | 保留实时冒字：Mods 先送冒字的片段（草稿），这段写进文件时再送那一行（定稿）；定稿到达即换掉草稿（片段可能丢、没有编号与链位置，定稿保证实时与重开一致）。打开时 bridge 补发正在说的那段到目前为止的全文 |
| Q8 | 打开会话读一次整个文件、算出整份投影并留在内存直到会话关掉；「加载更早」= 纯函数「给定当前最上面那条的编号 → 取它之前 50 条」，不再倒着重读文件 |
| Q9 | 今天部署的排队补丁（排队标记 / 小标 / 光标跳过）现在就撤并重新部署；proto 字段保留标废弃 |
| Q10 | Mods 看不到的行（压缩边界等越过 Mods 的门）：压缩发生时由 bridge 去文件尾部补读；实时到达的行没有 `parentUuid`，按到达顺序（= 写盘顺序）接上；改写 / 回退造成的分支切换只在重开会话时体现 |

**Mods 门的事实**（子代理查 Claude Code 2.1.333，详见对话记录，规格里第一张票实测确认）：assistant 行走 `response`；插入的排队附件、`poll_events` 等走 `delivery`；hook 附件走 `hook-context`、其它附件走 `attachment`、压缩走 `compaction`——这三个门被内置安全插件越过，Mods 订了只会多一行「hook 被跳过」提示；`queue-operation` 只有入队那一刻可见（`queue` 门临时事件 + 带 turnId 的 `prompt.submit`），撤回 / 出队没有信号（**01 实测更正**：queue 门在 enqueue、吸收后的 remove、撤回的 popAll 都报一次同文，只有不带正文的 dequeue 不报，见规格「实施记录」）；Mods 事件里没有 `parentUuid`，内容是请求形态（块数组），`uuid` 与文件行相同。

## 五、重构方向（grill 前的草案，以第六节为准）

1. **jsonl 是唯一真相源**：消息列表 = 会话文件按 Claude Code 的读法投影出来的结果——选当前分支（`parentUuid` 树 + `logicalParentUuid`），补回挂在链上的兄弟行，按文件（字节）顺序排；时间戳只显示。
2. **一个纯函数投影**：「行序列 → 消息列表」，历史与实时共用；实时只是「文件又多了几行」，增量地重跑同一个投影（或局部重算尾部），不再有「commit 追加」这套独立的归并规则。
3. **人说的话有三种形态**：普通用户行、`queued_command`（prompt + human）、`queue-operation` 里还没被吸收的那句（只在末尾挂占位）。
4. **进行中的内容**（Mods 的流式正文 / 思考 / 工具卡）仍是文件末尾之后的临时块，落盘后由投影结果取代。
5. 显示规则单列：任务通知、hook 附件、`isVirtual` 合成行、压缩提示、打断提示各自怎么画（或不画）。
6. **分层（2026-12-02 用户定）**：Mods 不做判断、忠实转发；bridge 其余部分只搬运；所有判断与转换集中在 bridge 的投影层；手机只画结果 + 发送时的本地占位（现有的临时块去重、占位替换、光标判断收进投影层）。
   正常情况下会话文件只在打开（与翻页）时读一次，之后只靠 Mods 送来的行；文件与 Mods 的同一行只在交界处（打开时正在写、bridge 重启、重连）重叠，按 `uuid` 去重。
7. **大内容（2026-12-02 用户定：图片要看到）**：会话文件里上 MB 的主要是图片（base64；本会话一条工具结果 130 万字符 = 4 张截图），其次是给界面用的附带字段（Edit 的 `toolUseResult.originalFile` 整个原文件；`structuredPatch` 才是 diff）；文本类结果有上限（Bash 实测最大约 1 万字）。
   - 图片：手机上要能看到（Claude 看过的截图、你粘贴的图）。消息列表里只放引用（第几行第几张、大小、格式），手机滚到时按需向 bridge 取，bridge 从会话文件读出发送。
   - 整文件类附带字段：省略并标明；diff 卡将来用 `structuredPatch`。
   - Mods 侧只做运输层的机械处理（截断 / 省略并标明），不做选择。
