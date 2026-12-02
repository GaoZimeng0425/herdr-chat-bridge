# 03: 实时：Mods 送来的行接在后面

**What to build:** 新路下不用重开：Claude 写进会话文件的每一行，经 Mods 原样转发后实时出现在手机上；回复中途说的话在 Claude 插入它的位置出现；工具结果填回对应的工具卡。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 02

**Touches:** Mods（扩订门、去掉语义过滤、原样转发行与机械截断）；bridge 的 Mods 接收；投影层（追加与按编号修改）；协议（历史追加、历史改一条）；手机执行这两种操作

**Status:** ready-for-agent

- [ ] Mods 用一个 `session.append` 钩子的数组门订 prompt / response / tool-result / delivery / queue / command / notice（01 实测不出「hook 被跳过」），原样转发行（`door`、`origin`、`uuid` 一起带上）；不订 `session.compact`（被越过，订了会在会话里留提示行）；语义过滤（子代理请求不报、只报配得上的用户行等）移到投影层；机械处理：图片块的 `data` 一律省略并标明（留 `media_type` 与原长度），文字超长截断并标明
- [ ] 投影层按到达顺序把行接上，同一 `uuid` 去重（打开时正在写的交界处）；子代理的行不进主列表
- [ ] 协议新增「历史追加一条」「历史按编号改一条」；手机只照着改
- [ ] 插入的排队附件实时出现在原位（工具结果之后、Claude 接下来的回应之前）。delivery 事件只有渲染文本（`<system-reminder>The user sent a new message while you were working:\n<原文>…`），不带 `attachment.prompt`：人说的话按 `origin.kind == "composer"` 认，正文取与之配对的入队原文（queue 门 / `prompt.submit` 的文本，与文件 `attachment.prompt` 逐字相同），保证实时与重开一致；任务通知（`origin.kind == "unclassified"`）不显示
- [ ] 工具结果（01 实测）：Code Mode 下 REPL 合成行的 tool_result 成功时 `content` 为空串（文件里也是），真结果只在文件的 `toolUseResult` 与 `tool.call` 的返回值里。两条路的结果预览必须取自同一来源、同一截断规则：实时由 Mods 转发 `tool.call` 的返回值（按调用号、机械截断），重开从 `toolUseResult` 按同一规则截；做不到一致就两边都只显示空结果
- [ ] 一致性性质测试转绿：同一段会话「一次性读文件」与「从空开始逐条喂 Mods 事件」得到的整串完全相同（喂的事件只含 Mods 看得到的行——夹具按 01 的「门与文件行的对应」表生成；自动压缩的提示行是已知例外）
- [ ] 旧路不受影响；全量测试全绿
