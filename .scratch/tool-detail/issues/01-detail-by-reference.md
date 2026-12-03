# 01: 按引用取工具调用详情

**What to build:** 手机拿着整串里一张工具卡的调用号来找 bridge，就能拿到这次调用的完整详情——它干了什么（命令 / 文件 / 参数）与结果
（输出、错误输出、改动、文件内容、结果），已经按「怎么画」分段、超长的留头尾并说明省了多少。整串本身不变，打开会话不变慢；
实时刚发生的调用与重开会话后看到的一样；拿不到时有明确的失败码。

来源：`.scratch/tool-detail/spec.md`（数据事实、分段规则、失败码都在里面）。

**Blocked by:** None (can start immediately)。（立稿时与 message-model 09 有文本冲突；09 先合进了 main，实际没有冲突。）

**Touches:** 协议（新的一元请求与消息）；投影层（调用号 → 行编号的表、详情拼装）；按引用取行（message-model 08 的取图推广成通用，图片与工具详情共用）；
实时会话台（开着的流登记处的取行入口）；主缝测试与新夹具。

**Status:** done（2026-12-03 合并 main；提交 880ae9c + 评审返修 5ee6f65 + 复审小项 dc7c115，合并点 9d92a79）

- [x] 协议只加不改：新增「按引用取工具调用详情」的一元请求（入参 = 终端 + 调用号；出参 = 工具名、摘要、结果状态、分段列表）；
      分段 = 种类（正文 / 改动 / 失败 / 说明）+ 标题 + 正文 + 中间省略的字数。改 proto → 重新生成 → 三端同一个提交；iOS 编译通过
- [x] 投影层记下每个调用号所在的行（调用那一行、结果那一行的编号），读文件与 Mods 实时两条路都记；外壳工具不记
- [x] 按引用取行只有一份实现：打开会话那次整读时记下带图片的行与带工具调用 / 结果的行的字节位置；之后才写进文件的行从打开时读到的末尾往后找；
      读到的行核对编号，对不上不认。图片取行改走这同一份，08 的测试照旧全绿
- [x] 详情分段按规格：Bash → 命令 / 输出 / 错误输出（非空才出），另存了文件再加一段说明；Read → 文件 / 内容（图片只出一段说明，不出 base64）；
      Edit、Write 的 update → 文件 / 改动（带 `@@` 行头的统一差异）；Write 的 create → 文件 / 内容；其余 → 参数（逐字段排版）/ 结果
      （字符串照给、文字块数组拼文字、对象 / 数组逐字段排版）；失败 → 一段「失败」（tool_result 全文）；没有 `toolUseResult` 而 content 非空 → 「结果」= content 全文；
      结果还没到 → 不出结果段、状态为「还没有结果」
- [x] 每段上限 6 万字：超了留头 4.5 万 + 尾 1.5 万，中间一行「…（中间省略 N 字）…」，省略字数单独带出
- [x] 失败码：没有开着的新路流、调用号不在这条会话里、那两行还没写进会话文件 → FAILED_PRECONDITION（`tool_unavailable`）；
      会话文件读不了 → UNAVAILABLE（`read_transcript_failed`）；未知终端 NOT_FOUND；非 agent FAILED_PRECONDITION（`not_an_agent`）
- [x] 不加定时器；打开会话时不多做读盘；取详情时的读文件挪出 actor（同取图）
- [x] 主缝测试（会话文件夹具 + 假的 Mods 上报 + 进程内 bridge + 真实 gRPC 客户端）覆盖规格 Testing 1 / 2 的全部情形，每条做过变异验证；
      新夹具用真实行的形状、内容虚构，缺件大声死；Swift 全量全绿

## Out of scope

- 手机界面（02）；旧 Open 一路；进行中的工具卡；外壳工具与子代理内部的调用；`bashEditDiff`。

## Comments

### 实施记录（2026-12-03）

提交：`880ae9c`（功能）、`5ee6f65`（评审返修）、`dc7c115`（复审小项），分支 `feature/tool-detail`（已删），建在 message-model 09 合并之后的 main 上，合并点 `9d92a79`。

- **协议**：`ChatService.ToolDetailProjected`（一元）+ `ProjectedToolDetailRequest` / `ProjectedToolDetailReply` / `ProjectedToolSection` /
  `ProjectedToolSectionKind`（正文 / 改动 / 失败 / 说明）。只加不改，整串不变。
- **投影层**：`TranscriptProjection.toolRows`（出过卡的调用号 → 调用那一行、结果那一行的编号 `ToolRowRef`），读文件与 Mods 实时两条路在同一个 `apply` 里记。
- **按引用取行**：08 的 `ProjectedImageSource` 改名 `ProjectedFileSource`（单独一个文件）；打开会话整读时连带工具调用 / 结果的行一起记字节偏移
  （`ProjectionRead.rowOffsets`）；取行时先按记下的位置读、核对 uuid，没记过（打开后才写进文件的行）从打开时的末尾往后找。图片与详情共用。
- **拼装**：`ProjectedToolDetail.swift` 的 `makeToolDetail`（纯函数）。与票面的出入：
  - 通用结果不是「排好版的 JSON」而是逐字段排版（一行一个 `键: 值`，键名排序；字符串原样多行、嵌套对象缩进、对象数组 `- ` 起头）——
    WebFetch 这类结果里四万多字的正文塞进 JSON 字符串后换行全是 `\n`，手机上没法读；spec 已同步。
  - 文件类工具只认 Read / Edit / Write（规格口径）；NotebookEdit 等入参仍逐字段出。
  - 形状不全时安静降级、不拿占位符凑：改动块缺行号就不出 `@@` 行头；另存了文件但没给大小的说明不写字数；Read 的非文本只有图片写「图片在对话里」。
- **失败码**：三处 `tool_unavailable` 的文案分开——没有开着的流 / 调用号不在这条会话里 / 那两行还没写进会话文件；手机不分，统一显示「点按重试」。
- **有意的决定**：
  - 结果那一行投影里已有、文件里还没写进去时回 `tool_unavailable`，不拿「没有结果」糊弄（卡片上明明有结果）。
  - 带工具结果的行一律进索引（含外壳工具的结果行）：索引时还不知道调用号对不对得上，多记几行换实现简单。
  - `HcChatSource` 里三段 guard 与文案照 `imageProjected` 的样子各写一份，没有抽公共函数：每个请求的失败文案要能各自改。
- iOS：只吃 kit 生成码，`xcodebuild` BUILD SUCCEEDED，界面不跟。

### 验证

- 主缝 `ProjectedToolDetailTests` 14 条（会话文件夹具 `session-tools` + 假的 Mods 上报 + 进程内 bridge + 真实 gRPC 客户端）：Bash 的命令 / 输出 /
  错误输出 / 另存说明、失败全文、结果未到、Read 文本与图片（不出 base64）、Edit / Write 改动与内容、MCP 对象 / 字符串 / 文字块数组、非 Code Mode、
  超长留头尾（6 万 / 4.5 万 / 1.5 万）、实时到的行（文件没写 → `tool_unavailable`，写进去后取到且与重开相同）、结果行还没写进文件、
  形状不全的降级、陌生调用号 / 外壳工具 / 流已关 / 换会话、文件读不了、未知终端、非 agent。
- 变异：Swift 25 个全杀（首轮 21 个里 3 个漏网——结果行没写进文件的分支、字段排序、状态缺省——补了测试 / 夹具后杀掉；评审返修后新增 4 个）。
- 全量：Swift 75 + 388 全绿。
