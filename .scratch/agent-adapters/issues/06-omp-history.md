# 06: omp 历史

**What to build:** 点开 omp 会话能看到完整历史：bridge 打开会话时整读一次 omp 的会话文件，经 omp 词典翻成中立行，用户气泡、正文、思考、
工具卡（bash 执行、文件改动）、提示行照 Claude 的样子画；加载更早可用。

来源：`.scratch/agent-adapters/spec.md`（omp 适配器的历史、中立行与词典）。

**Blocked by:** 05（omp 探头：装与报到）。

**Touches:** omp 会话文件读取；omp 词典的历史侧（omp 的记录类型 → 中立行）；omp 适配器的历史；Fixtures 里 omp 的录制。

**Status:** done（2026-12-05：代码 `8093a9a` + `a6dcc00` + 文档 `8fd2e55` + 评审返修 `c0c7a04`，已快进合并 main 并于 18:04 部署；
对已部署 bridge 的核验见 Comments；真机眼验留用户）

- [x] Fixtures 里有至少 3 条真实 omp 会话的脱敏录制（含 bash 执行、文件改动、压缩、分支）；缺失时测试大声死
  （六份：四份真实会话——整份 ×2、连续的一段、两段拼成——加两份由真实记录行拼装的；文件改动那份是评审返修时补的）
- [x] 词典一致性测试加 omp 一份：与 Claude 那份是「同一段对话」，整串相同（只有工具名各用各家的）
- [x] omp 会话记录里认不出的类型跳过不报错（AGENTS.md 硬规则）
- [x] 整读一次、驻留内存；翻页与加载更早从内存投影里取，不读文件、没有定时器
- [x] 回环：打开 omp 会话，首条整串与加载更早正确；适配器状态 = 正常
- [x] 性能：打开大一点的 omp 会话首屏与 Claude 同量级
- [ ] 真机：点开一条真实 omp 会话，历史与 omp 终端里看到的一致（用户气泡、工具卡、结果）

## Out of scope

工具卡点开详情（omp 会话现在点开是「拿不到这次调用的详情」，见 Comments「留给后面的话」）；图片；子代理会话自己的内容；实时内容（07）。

## Comments

### 实施记录（2026-12-05）

- **先核实的 omp 事实**（19.4.1–19.4.4 的源码 + 本机 7 份真实会话，逐条对了出处）：
  - 会话文件在 `~/.omp/agent/sessions/<cwd 编码>/<时间>_<会话号>.jsonl`，每行一条记录，带 `id` / `parentId` / `timestamp` /
    `runtime`。首行是定长的标题槽（`type: title`，没有编号），第二行是会话头（`type: session`）。子代理会话各是一份文件
    （同目录下 `<名字>.jsonl`，带 `session_init` 与 `parentSession`），主会话文件里只有它的 `task` 调用与结果。
  - 一段对话 = 你的一份记录（`type: message`、`message.role` 是 user）、AI 的一份记录（`role` 是 assistant：思考 / 正文 /
    工具调用是同一份的 `content` 块，按先后；`stopReason` 是 stop / toolUse / error / aborted）、每个工具调用的结果各一份
    记录（`role` 是 toolResult：`toolCallId`、`isError`、`content` 文字块）。调用块带 `intent`——模型每次调用都写的一句意图
    （本机 550 次调用全有），相当于 Claude 工具调用的 description。
  - 你调用的技能（omp 里斜杠命令就是技能）是一条 `custom_message`（`customType: skill-prompt`、`attribution: user`），
    `details.prompt` 是你交上去的草稿 `/skill:名字 参数`。子代理会话的任务书是 `role: user` 但 `attribution: agent`。
  - 记录按 `parentId` 连成一棵树。叶子 = 文件里最后一条记录：带 `activeLeafId`（写在旁支上的记录，如标题模型的用量记录，
    记下的「当时的叶子」）就用那个，没有就取它自己；`resolveSessionLeafId`、`buildSessionContext`（`src/session/session-entries.ts`、
    `src/session/session-context.ts`）。`/clear` 不换会话，写一条 `reset_boundary`，omp 只显示它之后的对话。
  - 结束原因：API 出错 = `stopReason: error` + `errorMessage`（真实样本：两次 401，内容为空）；你打断 = `aborted` +
    `errorMessage: "Interrupted by user"`，`errorId` 带 UserInterrupt 标志（pi-ai `src/error/flags.ts`：0x0400_0000；
    SilentAbort 0x0200_0000 是 omp 内部过渡，终端里不出行）。`agent-session.ts` 的 `abort`、`transcript/messages.ts`。
  - 系统注入：`role: developer` 的提醒、`role: custom`（`display: false`）、后台任务的结果与通知（`async-result` /
    `async-notify`）、LSP 诊断——终端里要么不画，要么是另一种样式的系统行。
  - 压缩是一条 `type: compaction` 的记录（摘要 171KB）；同目录的 `changes.jsonl` 是给撤销用的改动账，不是对话内容。
- **词典** `OmpRowDictionary`（历史侧）：一条记录 → 中立行（至多两条：AI 的一轮连它的结束提示）。口径见技术方案 §7.9。
  提示行的编号：只有提示时用这条记录自己的编号，连着内容时是 `编号#end`。
- **树与读取**：`OmpSessionTree`（当前分支）+ `readOmpProjectionRead`（与 Claude 的 `readProjectionRead` 同一个两遍套路）。
  文件还不存在 = 空会话。
- **适配器**：`OmpAdapter.open` 对上号后整读一次、`ProjectedFeed.start` 出首条整串（复用 Claude 那个每流一份的整投影，
  翻页、以后的实时事件都从它走）；**先登记、后读**（读的期间换会话照样结束这条流）；`page` 问开着的历史流；
  `cardFacts` 对上号后报「有可打开的会话记录」。读法可注入（`init(hc:log:read:)`，内部可见）——给「读到一半换会话」的
  用例卡住读。
- **夹具** `Tests/Fixtures/omp/`（`scripts/record-omp-fixtures.py` 录，脱敏：用户名 / 家目录 / 邮箱 / 姓名 / Tailscale 地址 /
  设备序列号 / 凭据指纹；裁剪：去掉词典不读的重字段、每个字符串截到 300 字）：
  `first-steps`（真实会话整份）、`review`（真实的子代理评审会话整份）、`compacted`（真实会话两段拼成：开头 60 条 + 压缩
  记录及其后 33 条）、`file-changes`（真实会话里连续的一段：六个 edit（一个失败）与结果，接着三个 edit、一个 write、一个
  bash）、`branched` 与 `cleared`（由真实记录行拼装：回退 / 打断、`/clear`）。

### 与原先设想不同的地方（有意的）

- **压缩前的历史照出**（终端里折叠成一行分隔）：手机能往上翻，与 Claude 会话在手机上的做法一致；压缩处一行「已压缩上下文」。
- **你打断的一轮出「已打断」**：omp 终端里不出这一行，手机上照 Claude 的样子出（不然正文停在一半看不出为什么）。
- **带了别的原因的中止当出错行**（原文照给），没带原因的当打断——这两种都是照 omp 源码推的，本机真实会话里没有样本
  （真实会话里 `aborted` 只出现在标题模型的用量记录上）。
- **工具名照 omp 的原样**（小写 `bash` / `read`…）：手机认图标时不分大小写（`toolKind`），不改成 Claude 的写法。
  所以词典一致性测试里工具名是唯一各家用各的字段。
- **`!` 跑的命令行算你说的一句话**（`role: bashExecution`，显示 `! 命令`）：本机没有样本，按 omp 源码的类型定义写的。
  `$` 跑的 Python 行没做（同样没有样本）。
- **提示行编号**：一轮只有提示（出错时内容为空，真实样本都是这样）就用记录自己的编号，省得手机上常见的出错行都带后缀。
- **`with_transcript`**：对上号后为真（原先恒假）。手机侧现在不读这个字段。
- **本机 omp 在做这张票的过程中升到了 19.4.4**：对过 `session-entries.ts` / `session-context.ts`，读法没变。

### 验证

- Swift 全量 `swift test --no-parallel`：评审前 75 + 486 = 561 条绿（原 531 + main 上 mods-outdated 的 7 条 + 本票 23 条）；
  返修后 563 条绿（多两条回环用例）。Android 没改，没跑。
- 词典缝 `OmpRowDictionaryTests` 12 条 + 一致性测试加 omp 一份；主缝 `OmpHistoryLoopbackTests` 13 条（首条整串、坏行跳过、
  limit 与加载更早——读完把会话文件删了照样翻得到、没落盘、读不了、`/clear`、回退、真实压缩会话、文件改动的工具卡、
  读到一半换会话、旧游标失效、卡片 `with_transcript`、末尾旁支记录带的叶子找不到时回退 / 叶子被清空）。
- 变异 14 个全杀：叶子不认 `activeLeafId`、第二遍不按分支筛、不砍重置边界、读完才登记、翻页不认、没落盘不当空会话、
  agent 署名的算你说的话、`display` 为假的也出、摘要不认意图、预览不截、出错不出提示行、打断当静默、失败的结果不标出错、
  捕获的叶子找不到时不回退。其中「不砍重置边界」的第一次变异写法编译不过，换了写法重做；「不回退」是返修时补做的，
  第一次存活 → 补用例时又抓到一个真 bug（叶子被显式清空时原先当成「无可选」整份照收，omp 的读法是没有对话）。
- 对照：本机最大的真实 omp 会话（10.6MB、1,214 条记录、中途一次压缩）debug 整读 0.49 秒、出 216 条（6 句用户输入、
  1 行压缩提示），与一份独立写的 Python 对照逐项相同；五份夹具的整串条数也与它一致。release 更快，没单独量。
- 测试第一次跑就抓到当前分支代码的一个真 bug（`/clear` 边界砍反了方向：砍掉了边界之后的）；补变异存活的用例时抓到第二个
  （见上）。
- 没做 / 没验：**真机**（纯 bridge 改动，手机不用换 APK；点开一条 omp 会话眼验）；iOS 没碰。

### 两轴评审（2026-12-05，合并前一次；两个 `general-purpose` 评审员并行、互不见对方结论）

- **规范轴 APPROVE-WITH-NITS**，无硬违规，六条 P3：§9 第 4 条我改过的那句还留着「支持」（术语表「接入」的禁用词）；omp 词典
  头注释用了「统一形状」而不是术语「中立行」；`Normalize.swift` 头注释的共用方没补 omp 词典；`OmpSessionTree` 里「自己选中
  自己的记录」收了整个数组、实际只读最后一个；`spoken(...).map { [$0] } ?? []` 三处同形；两遍整读与 Claude 的读法同构
  （判为成文设计，不改）。→ 前五条已修。
- **规格轴 APPROVE-WITH-NITS**：「照 omp 自己的读法」被独立核实成立——评审员用 bun 直跑 omp 的 `resolveSessionLeafId` +
  `buildSessionContext` 对本机 6 份真实会话算当前分支，与 `OmpSessionTree` 逐条一致（含 1210 条、带 `activeLeafId` 旁支的大会话），
  显式 null 叶子 / 捕获的叶子不存在 / 环 / 最后一条边界都对上；errorId 标志位与 pi-ai 一致。发现：
  - **P2 夹具里没有文件改动**——票面验收写了「含 bash 执行、文件改动、压缩、分支」，五份夹具的工具名只有 read / bash /
    grep / eval / ask（录制时选的窗口没覆盖到 edit / write）。→ 补录 `file-changes`（真实会话连续的一段）与一条回环用例。
  - P3（判断题）：「没带原因的中止当打断」是按源码推的、本机无样本；`with_transcript` 是实现自行加的（票面已记为有意的决定）。
- `reviewer` 类型的子代理这次又没有工具（只剩 Skill），两轴都改派 `general-purpose`。

### 合并与部署（2026-12-05）

- 四个提交快进合并到 main（`c0c7a04`），18:04 从 main 部署（增量 release 59 秒，`exit=0`；进程与 7790 监听都在，二进制时间晚于合并提交）。
  纯 bridge 改动，手机不用换 APK。
- **对已部署 bridge 的核验**（临时探针，已删）：打开 omp 终端 `t1rk` → 适配器状态正常、首条 50 条 `more=true`、翻两页到头共 216 条
  （6 句用户输入、1 行压缩提示、编号不重复），与独立写的 Python 对照相同；第一句是 `/skill:implement` 的技能调用，按 omp 的写法显示。
- **核验时手工替 `t1rk` 报了一次到**：那条 omp 会话是 12-03 21:34 起的，早于探头安装（12-04 22:08），里面没加载探头、从未报到
  ——第一次探针拿到的是「没报到」（05 的已知行为，不是本票的回归）。没有重启用户那条跑了两天多的会话，改按探头的线上格式 POST 了一声
  hello（会话号 / 进程号 / 会话文件路径都是真的），bridge 只读这个文件。这次手工报到在 bridge 重启前一直有效；重启后 `t1rk` 回到
  「没报到」，直到那条 omp 会话重启才真正接入。
- 写临时 gRPC 探针踩到的（留给 07 的探针）：翻页取自开着的那条 OpenProjected 流——流要挂在后台 Task 里一直排空，流一关翻页就是
  `cursor_expired`；带口令的一元调用写 `chat.xxx(request: ClientRequest(message:metadata:), options:)`（不带标签的重载只收消息本体、
  没处放口令）；在 `withGRPCClient` 的闭包里直接起 `Task` 捕获 `chat` 会报 sending 冲突，把起 Task 的那段放进一个以 `chat` 为参数的方法里。

### 留给后面的话

- **07（omp 实时）**：`OmpAdapter` 里每条开着的历史流是一个 `OpenStream`（`switched` + `page`），它手上的 `ProjectedFeed`
  已经有 `receive` / `seed`——实时事件接上就是给它加一个 `receive`。注意一条 omp 记录至多出两条中立行
  （内容 + 结束提示）：落盘事件一份上报只能发一个事件（票 04 的教训），结束提示得另找事件带（如一轮结束带 `stopReason`）。
  「发送中」占位只有这一种（omp 没有排队事件），`noteSend` 现在是空实现。
- **工具调用详情**：omp 的工具卡点开是「拿不到这次调用的详情 · 点按重试」（走 `AgentAdapter` 的缺省实现）。要接的话：
  投影层已经记了每次调用的两行编号（`toolRows`，omp 这边是记录编号），缺的是 omp 的按引用取行（记偏移）与分段
  （入参逐字段 + 结果文字）。
- **omp 升级后先核这几样**（`src/session/{session-entries,session-context}.ts`、`src/session/transcript/messages.ts`、
  `src/session/agent-session.ts` 的 `abort`、pi-ai `src/error/flags.ts`）：记录类型与 `message.role`、`activeLeafId` /
  `reset_boundary` 的语义、`skill-prompt` 的 `details.prompt`、打断与静默中止的标志位。重录夹具：`python3 -I
  HerdrBridgeKit/scripts/record-omp-fixtures.py`。
- 写 Swift Testing 的坑：`#expect` 的参数里、字典值的位子上直接写 `String(repeating:)` 解析不了（`expected ',' separator`），
  先存局部变量。
