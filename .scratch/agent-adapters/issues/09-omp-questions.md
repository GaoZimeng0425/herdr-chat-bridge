# 09: omp 提问

**What to build:** omp 向你提单选、多选或填空时，手机上出提问卡，你能答；bridge 按实测过的按键序列替你操作 omp 的原生框。手机看不懂的
表单（一次多题、特殊控件）显示原文并提示去 Mac 回答。你在 Mac 上答了，手机上的卡撤掉。

来源：`.scratch/agent-adapters/spec.md`（omp 适配器的提问；Further Notes 里 2026-12-04 的实测）。

**Blocked by:** 08（omp 审批）——同一套按键作答与结束信号。

**Touches:** omp 探头的提问信号转发（ask 的执行前调用）；表单解析；omp 适配器的提问作答（单选、多选、填空三种按键序列）；
提问卡的原文兜底展示。

**Status:** done（2026-12-07 合并部署：ff 到 `af7c240`（代码 `e51ac65` + `2c378b7` + `e955954` + `2a25446` + 文档 `b90c674` + 评审返修
`af7c240`），探头 0.4.0；bridge 19:05 从 main 部署，APK 19:03 从 main 出（当时手机被别的会话占着、没装）；部署租约归 main。
真手机上的点按留用户；实施、评审、真机核验与收尾验证的记录见 Comments）

- [x] 表单解析：旧的提问列表，或 HTML 表单里的单选、多选、单行文本 → 提问卡；解析不了或多道题 → 卡上显示原文并提示去 Mac，
      不提供作答控件
- [x] 单选 = 移到那一项按回车（回车即选中并提交）；多选 = 空格勾选、移到「提交」按回车（选项上按回车只提交这一项）；
      填空 = 停在「Other」上打字、再移到「提交」按回车
- [x] 原生框自动多出的「Other: type your own」算进位次
- [x] 填空只接受英文、数字、常用符号；其他字符在手机上被拦下并说明原因
- [x] 结束信号（这次工具调用的结果，或 hc 离开「需要你」）→ 撤卡；Mac 上先答 →「在别处答了」；没生效 → 与 08 同样的反馈
- [x] 回环用例：三种形态的按键序列、Other 的位次、解析失败、撞车
- [ ] 真机：对着真实 omp 会话从手机上答单选、多选、填空各一次，模型收到的答案与所选一致（对着真 omp 验过六个场景，「手机」是临时的 gRPC 探针；真手机上的点按留用户，见 Comments「真机核验」）

## Out of scope

一张表单里问多道题时的手机作答；中文和非常用符号的按键输入。

## Comments

### 实验结论（先做的，2026-12-07；omp 19.4.7，交互模式的真 omp，假模型；读源码 + 在 Herdr 里不抢画面的临时空间上逐个实测）

**提问没有「扩展代答」口子，票面的按键路线成立。** omp 给扩展的口子只有两种：审批（`ctx.resolveToolApproval`，票 08 用的）与计划评审
（`ctx.resolvePlanReview`）。`ask` 工具在交互模式里走 `ui.formDialog(html)`，扩展事件里没有提问的请求 / 结束事件（19.4.7 扩展能订的
事件全表里没有 `ask_*`、`dialog_*`），也没有挂着等答的提问清单。所以手机作答 = bridge 经 `hc keys` 往 omp 的原生框里发键。

**探头怎么知道 omp 在提问（与票面不同）**：票面写「转发 `ask` 的执行前调用」，那是 `tool_call` 事件——订了它 omp 就不再提前启动子代理
（与票 08 同一个坑，`speculation/host.ts` 里写死的四个事件）。改用探头本来就订着的两个：`tool_execution_start`（`toolName == "ask"`，
带 `args`，在原生框弹出之前一刻发出）与 `tool_execution_end`（带这次调用的结果，原生框一关就发）。

**omp 19.4.7 原生框的按键模型**（源码 `ui/forms/html-form/model.ts`，下面每一条都在真 omp 上按过、模型收到的答案核对过）：

| 形态 | 高亮起点 | 按键 | 模型收到 |
|---|---|---|---|
| 单选（没有预选） | 第一项 | `down enter` | `green` |
| 单选、预选第二项（`checked` / 旧格式的 `recommended`） | **预选的那一项**（不是第一项） | `down enter` → 第三项；`up up enter` → 第一项 | `blue` / `red` |
| 25 行上下文 + 8 个选项、第 6 个预选（卡片滚动） | 预选的那一项 | `down enter` → 第 7 项；`up×5 enter` → 第 1 项 | `o7` / `o1`（滚动不改变上下键的计数） |
| 多选 | 第一项（有预选 = 第一个预选项） | `space down down space tab enter` | `["apple","cherry"]` |
| 多选、预选 Apple，改成 Banana + Cherry | Apple | `space down space down space tab enter`（先取消预选） | `["banana","cherry"]` |
| `<select multiple>`、单个复选框 | 第一项 / 那一项 | 同多选：`space … tab enter` | `["B"]` / `yes` |
| `<select>` 下拉 | 预选项，没有预选 = 第一项 | `right right enter` → 第三项；`left enter`（到头停住） | `Large` / `Small` |
| 单行文本框 | 光标在开头 | 逐字 `enter` | `oslo`（大写要 `shift+字母`） |
| 预填 `value="30"` 的文本框 | 光标在**预填文字的开头** | 直接打字 = 插在最前面（`4530`）；`delete` 逐个往后删 | — |
| `<textarea>` | 同文本框 | 逐字 `enter`（回车是提交，不是换行） | `helloworld` |
| 单选的 Other 行 | 最后一行 | `down×3` 到 Other、逐字、`enter` | `a b` |
| 多选的 Other 行 | 同上 | `down×3`、逐字、`tab enter` | `["mango"]` |
| 多选的 Other 行、有预选（读源码核实的，实现时补；真机核验里按） | 第一个预选的 | **先把预选的从上到下逐个按 `space` 取消**，再移到 Other 逐字、`tab enter`——omp 在多选的 Other 行打字不取消预选（`model.ts` 的 `#editOther`），不取消的话它把预选的也一起收下 | — |
| 选项后面还有一大段文字 | 第一项 | `space tab enter` | `["apple"]` |

- 「Other: type your own」是 omp 自动加在单选 / 复选组（两个及以上选项、且没有以 other 开头的选项）**最后一行**的，下拉没有。
- **到「提交」用 Tab 不用 ↓**：Tab 一步跳到提交行；↓ 在选项下面还有没显示出来的文字时会先滚动卡片，按几次才到提交说不准。
- **回车要单独发、发之前再核一遍**（撞车实测）：Mac 上先答了之后，手机晚到的 `down down enter` 会落进 omp 的输入框——`down` 在空输入框
  里没事，但 `up` 会翻出一条历史、`enter` 把它当新消息发出去（真起了一轮）；打字的键会留成草稿、`enter` 再把草稿发出去。
  空输入框里单独一个 `enter` 什么都不做。所以每一步是「一批移动 / 勾选 / 打字 → 核对提问还开着 → 下一批」，回车永远是最后一批。
- **`hc keys` 能打进去的字**（逐个试过）：小写字母、大写（`shift+字母`）、数字、`space`、`` ` `` `-` `=` `[` `]` `;` `'` `,` `.` `/` 与
  `backslash`。**打不进去**：`_ : @ # ! ? ( ) * + ~ |` 等带 shift 的符号（hc 没有键名，`shift+1` 打出来还是 `1`）和所有非 ASCII。
  一次 `hc keys` 调用 40–300 毫秒；hc 没有撤回已排队的键的办法。
- **结束信号**：`tool_execution_end` 带 `details.answers`（`[{name, question, answer}]`，`answer` 是选项的文字、`Other: <文字>` 或填的文字）
  与给模型的正文（`User answers:\n{…}`）。在 Mac 上按 Esc：第一下只是把按键交还输入框（原生框还开着、hc 仍报需要你），第二下才取消
  ——结果 `isError: true`、正文 `Ask input was cancelled`。hc 状态在原生框开着时是 `blocked` + `kind: "question"`，`msg` 是这道题的问题（= 第一个有名字的控件的问题，`#showLocalFormDialog`）。
- **提问的开始事件比原生框早**（两处实测，决定了卡片什么时候挂）：① 同一批里「先一个要审批的 bash、再一个 ask」——两个 `tool_execution_start`
  几乎同时发出，这时开着的是**审批框**（`kind: "permission"`）；此刻答提问，`down enter` 落在审批框上 = 「本次会话都批准」。
  ② 同一批里连着两个 ask——两个开始事件相差 1 毫秒，第二个的原生框要等第一个答完才弹（hc 直接从 `blocked/question` 的第一题
  变成第二题，中间不离开 blocked）。所以：**一个终端同时只挂一张提问卡，且等 hc 报「需要你 + kind 是 question」才挂**。
- hc 的 `terminal.keys` 说明里写着「等约 3 秒没人按键后才发」，没法在没有人敲键盘的情况下实测它等不等；按它可能等来设计（发完一步
  再核对一次）。
- omp 给模型的 `ask` 说明里写着：几个选项共用一个 `name`、用 `checked` 预选推荐项、决策依据写进表单（`<p>` / `<ul>` / `<table>` / `<pre>`）、
  「几个问题、每个 2–5 个选项」——所以**预选是常态、多道题也是常态**；`<booldeck>` 卡片、`<textarea>`、`type="number"` 的预填都有。
- 扩展在事件回调里拿不到 omp 的键位表（`ctx.keybindings` 不在；只有命令处理器里有）——探头核对不了「用户有没有改键位」。

### 设计（据上面的结论定；实现细节见技术方案 §7.12）

- 探头 0.3.1 → 0.4.0：`ask` 开始 / 结束各报一条实时条目（`question` / `question_end`，走现成的 `live` 通道：按序、没送到重发、bridge 按
  序号只认第一次）；提问还开着时每次心跳把 `question` 再报一遍（bridge 重启后卡自己回来）；表单（整个 `args`）超过 6.4 万字符不带、标 `big`。
- bridge 读表单（`OmpQuestion`：`HtmlLite` 解析 + `FormBuilder` 照 omp 的规矩归组 + `OmpQuestionForm` 取舍）：只收保守的一小部分——
  恰好一道题的单选 / 多选 / 下拉 / 文本框；其余一律「原文 + 去 Mac」。卡片沿用现成的选择题卡（选项 + 「直接输入」= omp 的 Other 行），
  协议加 `QuestionPrompt.mac_only`（原文）与 `Question.context`（说明）两个只增不改的字段。
- **什么时候挂卡（实现时定下来的，比原先「等 hc 报需要你 + kind 是 question」更严）**：omp 开着原生框时报给 hc 的 `msg` 就是
  「第一个有名字的控件的问题」（源码 `#showLocalFormDialog` → OSC 7501，`encodeMsg` 收空白、截 2048 字节），bridge 用同一个算法算出
  这句话，**一字不差才挂**——连着两个提问、或者前面排着 hook 的输入框时，对着别的框发键就是替人答别的题。对不上时等 hc 的状态与
  开着的提问都稳了 500 毫秒再说（连着两个提问时 hc 的 `msg` 与探头的结束信号谁先谁后不保证；从两次变化里晚的那次起算）；稳了还是
  对不上，不猜：最老的那个先按「去 Mac」挂，hc 后来报上了它的问题，同一张卡换回能答的。`HcStatus` 为此多了 `kind`。
- 作答 = 分步发键，每一步之前核对「这道题还开着、卡还挂着、hc 报的正是这道题」；提交的回车永远是最后一步、单独一步。
- **发完核对（回执等到 omp 收下才回）**：3 秒内等 `question_end`，拿 omp 收到的答案与手机上选的比。对上 = 已作答；对不上 = 按
  「在别处答了」撤卡、回 `FAILED_PRECONDITION`（`answer_mismatch`，带 omp 实际收到的答案）；没等到、或者发键发到一半出了岔子
  （hc 报错、认不准原生框还开不开——位次从此数不准）= **不撤卡**，但卡换成「去 Mac」的、这道题手机上不再答，回 `UNAVAILABLE`
  （`answer_unconfirmed`）；omp 那头后来报了、答案对得上，卡仍按已作答撤。同一条确认的作答在路上时再答回 `answer_in_progress`。
  （原先设计里写的是「对不上 → 报错并撤卡；没等到 → 报错、卡不撤」，实现时把「卡不撤」落实成了「换成去 Mac 的卡」：留着能答的
  样子却答不了，等于骗人。）
- 挂起审批表多接一种「按键作答」的来源（没有等回话的请求，作答交给一个闭包去发）；`end` / `endAll` 对「结束信号由 agent 那头报」
  的通用。
- Android：`mac_only` → 「去 Mac」的卡（只读的原文 + 去 Mac 回答）；题目下面显示说明；没有选项的题是填空；作答失败时服务端给了原因的照说
  （原先固定「作答没送达，请重试」）。

### 实施（2026-12-07）

- **bridge**：读表单三步——`HtmlLite`（HTML5 子集的解析与实体解码；`HtmlEntities` 由 `scripts/gen-html-entities.py` 生成）→
  `FormBuilder`（照 omp 的 `tools/html-form/parse.ts` 归组：哪几行、高亮在哪、问题是什么）→ `OmpQuestionForm.decide`（只收恰好
  一道题的单选 / 多选 / 下拉 / 文本框）；按键由 `OmpQuestionField.plan` 算。`OmpAdapter` 一个终端一份提问簿记（`Asking`）；手机上
  怎么答一道题是三态（`Answering`：发键 / 先按「去 Mac」挂着等 hc / 不再发键）。`PendingApprovals` 多接一种「按键作答」的来源；
  `HcStatus` 多了 `kind`；协议只增（`QuestionPrompt.mac_only`、`Question.context`、错误表三行）。
- **探头** 0.3.1 → 0.4.0：`ask` 开始 / 结束各报一条实时条目；心跳把开着的提问再报一遍；`args` 的 JSON 超过 65536 个字符不带、标 `big`。
- **Android**：`mac_only` → 「去 Mac」的卡；题目下面显示说明；没有选项的题是填空；作答失败照服务端给的原因说。
- 文档：技术方案 §7.12、§9 第 14 条、术语表（「原生框」「去 Mac」）、`DESIGN.md`。

### 两轴评审（合并前一次，Standards + Spec 并行）

两轴都没有 P0 / P1。

- **规范轴** P2：注释与技术方案说「适配器仅有的一次性延时」，实际有两处（等 hc 状态稳、等 omp 收下）。P3：结束信号的流在超时那条
  路上没人收尾；一个终端的提问状态散在 8 个平行的字典里；死代码（`HtmlLite.contains(anyOf:)` / `firstElement`，`FormBuilder` 的
  `heading` / `multiline` / `required`）；hc 状态的判断重复出现；「去 Mac」的原因写死；技术方案 §9 第 14 条排在第 13 条前面；
  票面用了「只读卡」；协议改动与安卓分在两个提交里（可接受：iOS 只要求能编译）。
- **规格轴** P2：`details.answers[].answer` 的写法要在真 omp 上核（当时只在录下的事件里见过单选的）。P3：`big` 的上限按字符数算、
  文档写成 KiB。

### 返修

- 提问簿记收成一个终端一份的 `Asking`（开着的提问、挂着卡的那道、两次「上次变化」的时刻、挂卡的并发闸），结束信号的出口放进那道
  提问自己（`OpenQuestion.endSignal`），超时收尾时不会再漏；hc 状态的判断收成 `HcStatus.isAskingAQuestion` / `asks(_:)`；死代码
  删掉；两处文档说法、§9 的顺序、票面的用词、`big` 的说法都改了。
- 变异「发键前不核对 hc 报的种类」原先杀不掉 → 回环用例补一个变体（hc 报的是审批、提示文字碰巧一样）。

### 复盘抓到的功能缺陷（两轴评审都没抓到）

评审之后对着代码复盘「连着两个提问」这条路，发现**第二道题在手机上答不了**，两处原因叠在一起：

1. 「等 hc 的状态与开着的提问都稳了再判」从两次变化里**早的那次**起算。用例里 hc 的状态从订阅起就没变过（那个时刻是空的），所以
   一直是绿的；真机上第一道题开着时 hc 才报上它的提示文字，那个时刻有值——等人答完第二道题接上时早过了 500 毫秒，等于不等。
2. 等过了还是对不上 → 按「去 Mac」挂；hc 随后报对了，挂卡的那一趟见「卡还挂着」就直接返回，**再也不换回来**。

改法：从晚的那次起算；手机上怎么答一道题收成三态，「认不准」的那类在 hc 报上它的问题后换回发键（同一个编号，卡重发、不出结束
事件），发键出过岔子的怎么绕都不换回。先写会红的用例（红的样子与推断一致：第二道题的卡直接以「去 Mac」出现、hc 报对后还在），
改后转绿。

### 测试夹具：脚本缝在机器忙时的假红（2026-12-07，机器负载 40–80 时查清）

探头的实验台和探头挤在同一个 bun 进程里；探头每条上报自带 2 秒的「等回包等太久就当没送到」（`AbortSignal.timeout`）。机器忙的时候
这个进程被饿住，时限赶在「bridge 回话」之前到点：被攥着的请求自己作废，后面的凑批跟着乱。表现为脚本缝里每次红的是不同的旧用例
（`aLongOutage…`、`oversizedFields…`、08 的 `anEmptyReply…`），单独跑都绿。确定性实验：在放开之前人为等 3 秒——改前必红（被攥的
请求在 2000 毫秒整 `AbortError`），实验台里让这个时限不走真实时间之后必绿。机器负载再高时（80 上下）剩下的是 Swift 那头按真实时间
等的断言（5 秒）会漂，这一层没动。

### 真机核验（2026-12-07 19:18–19:27，合并部署之后；探针是临时的，用完已删）

- **做法**：照票 08 的那一套——Herdr 里不抢画面地开临时空间（`--focus false`，核完 `space.close`；`hc ls` 里已无临时终端），起交互模式的
  真 omp 19.4.7（`--model fake/bench`、`OMP_SKIP_SETUP=1`、临时配置目录里放 bridge 装好的 0.4.0 探头），模型是本地假模型（`#scn:<剧本>`
  让它按剧本调 `ask`）；临时 gRPC 探针对**已部署的** bridge 走手机的路子（`OpenProjected` 看提问卡、`AnswerPrompt` 作答），Mac 那一侧用
  `hc keys`。每个剧本一份日志（探针打印的事件流 + bridge 日志），模型收到的答案取自录下的 `tool_execution_end` 事件。
- **成立的六个场景**：

  | 场景 | 看到的 |
  |---|---|
  | 单选（`Which color?`，Red / Green / Blue） | 出卡（三个选项、非多选）→ 作答成功、卡撤 → omp 收到 `"color": "green"`；bridge 日志「手机的作答对上了」 |
  | 多选（`Which fruits?`，Apple / Banana / Cherry） | 出卡（`multi=true`）→ 作答成功、卡撤 → `"fruit": ["apple", "cherry"]` |
  | 填空（`City:`，没有选项） | 出卡（`options=[]`）→ 作答成功、卡撤 → `"city": "oslo 42"` |
  | 同一批里连着两个提问 | 两个 `ask` 同一秒开始；第一张卡出 → 答 → 撤，**第二张卡直接是能答的** → 答 → 撤；两条都是「手机的作答对上了」（复盘修掉的那条路在真 omp 上成立） |
  | 多选、预选 Banana、只在 Other 里填 mango | 出卡 → 作答成功、卡撤 → `"fruit": ["mango"]`（预选的被取消——复盘补的那一步在真 omp 上成立） |
  | Mac 上先答（`hc keys <终端> down enter`） | 探针不出手；卡出 → Mac 答完 → 卡撤，bridge 日志「没经手机就答了」→ omp 收到 `"color": "green"` |

- bridge 算出的提示文字与 hc 报的 `msg` 一致：整个核验里没有一条「对不上」。
- **omp 给模型的 `answers[].answer` 写法**（评审规格轴的 P2：要在真 omp 上核）：多选是选项文字用 `, ` 连起来、按选项顺序；Other 是
  `Other: <文字>`；填空是原文。
- **没验的**：真手机上点按（当时手机被别的会话的 `am instrument` 占着，APK 也没装上）；Esc 取消、发键出岔子这几条真机路径只有回环用例覆盖。
- 临时件在 `/tmp/omp-ask-exp/`（假模型 `fake_model_ask.py`、起停 `verify/setup.sh|teardown.sh`、探针 `OmpQuestionLiveVerifyTests.swift`；
  argv 的 PATH 要带 `~/.bun/bin`，否则 `env: omp: No such file`）——`/tmp` 重启就没。

### 收尾验证（2026-12-08 凌晨，定稿代码 `af7c240` 上）

12-07 晚合并部署之后收尾没做完（全量与变异跑了个头就停了），第二天凌晨在 worktree（与 main 同点）上补完；票面、HANDOFF、spec 的账
也是这时记的。跑完 worktree 干净（没有留下被改坏的源码）。

- **Swift 全量** `swift test --no-parallel`：75 + 626 = **701 条全绿**（`exit=0`）。12-07 13:59 那一次（返修前的代码、机器负载 40–80）
  红过一条与本票无关的旧用例 `ServerTransportTests.oversizedSnapshotAndSendPassWithRaisedLimits`（`deadlineExceeded`），这次没再红——
  忙出来的假红，不是回归。
- **Android 全量**：12-07 16:22 `BUILD SUCCESSFUL`（`exit=0`）；此后 Android 没再改过（`af7c240` 只动了 Swift、测试夹具与文档）。
- **变异 31 条全部被杀**：表单 6、适配器 17、挂起审批表 2、探头 3、Android 3。
  - 两条在返修之后编不过（变异文本是照返修前的代码形状写的），重写后才在定稿代码上被杀：「hc 没说是提问也挂卡」改成不看种类、
    hc 报需要你就挂卡（被 `noCardWhileAnApprovalIsUp` 杀）；「答不了的表单也当能在手机上发键」改成去掉 `held(hcReportsIt:)` 的
    第一个分支（被 `howAQuestionIsAnsweredOnlyLoosensOnceKeysHaveFailed` 杀）。
  - 「卡已经被别的信号撤了还重挂」在 12-07 18:04 那一轮（三态 `held(hcReportsIt:)` 之前）活过一次，按定稿代码重写后被
    `aCardTakenAwayByHcWhileWaitingForTheConfirmationIsNotHeldAgain` 杀。
  - Android 三条每条只用 2–3 秒，看着可疑，复核过：不带变异跑同一个过滤 3 秒通过（rc=0），带变异各红 1 条
    （17 / 10 / 17 条里失败 1 条），是真被测试抓住的。
- 日志在 `/tmp/omp-ask-exp/final/`（`swift-full.log`、`mut-a.log`–`mut-e.log`；`/tmp` 重启就没）。
