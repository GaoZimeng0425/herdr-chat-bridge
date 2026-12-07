# 09: omp 提问

**What to build:** omp 向你提单选、多选或填空时，手机上出提问卡，你能答；bridge 按实测过的按键序列替你操作 omp 的原生框。手机看不懂的
表单（一次多题、特殊控件）显示原文并提示去 Mac 回答。你在 Mac 上答了，手机上的卡撤掉。

来源：`.scratch/agent-adapters/spec.md`（omp 适配器的提问；Further Notes 里 2026-12-04 的实测）。

**Blocked by:** 08（omp 审批）——同一套按键作答与结束信号。

**Touches:** omp 探头的提问信号转发（ask 的执行前调用）；表单解析；omp 适配器的提问作答（单选、多选、填空三种按键序列）；
提问卡的原文兜底展示。

**Status:** ready-for-agent

- [ ] 表单解析：旧的提问列表，或 HTML 表单里的单选、多选、单行文本 → 提问卡；解析不了或多道题 → 卡上显示原文并提示去 Mac，
      不提供作答控件
- [ ] 单选 = 移到那一项按回车（回车即选中并提交）；多选 = 空格勾选、移到「提交」按回车（选项上按回车只提交这一项）；
      填空 = 停在「Other」上打字、再移到「提交」按回车
- [ ] 原生框自动多出的「Other: type your own」算进位次
- [ ] 填空只接受英文、数字、常用符号；其他字符在手机上被拦下并说明原因
- [ ] 结束信号（这次工具调用的结果，或 hc 离开「需要你」）→ 撤卡；Mac 上先答 →「在别处答了」；没生效 → 与 08 同样的反馈
- [ ] 回环用例：三种形态的按键序列、Other 的位次、解析失败、撞车
- [ ] 真机：对着真实 omp 会话从手机上答单选、多选、填空各一次，模型收到的答案与所选一致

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
  序号只认第一次）；提问还开着时每次心跳把 `question` 再报一遍（bridge 重启后卡自己回来）；表单超过 64 KiB 不带、标 `big`。
- bridge 读表单（`OmpQuestion`：`HtmlLite` 解析 + `FormBuilder` 照 omp 的规矩归组 + `OmpQuestionForm` 取舍）：只收保守的一小部分——
  恰好一道题的单选 / 多选 / 下拉 / 文本框；其余一律「原文 + 去 Mac」。卡片沿用现成的选择题卡（选项 + 「直接输入」= omp 的 Other 行），
  协议加 `QuestionPrompt.mac_only`（原文）与 `Question.context`（说明）两个只增不改的字段。
- **什么时候挂卡（实现时定下来的，比原先「等 hc 报需要你 + kind 是 question」更严）**：omp 开着原生框时报给 hc 的 `msg` 就是
  「第一个有名字的控件的问题」（源码 `#showLocalFormDialog` → OSC 7501，`encodeMsg` 收空白、截 2048 字节），bridge 用同一个算法算出
  这句话，**一字不差才挂**——连着两个提问、或者前面排着 hook 的输入框时，对着别的框发键就是替人答别的题。对不上时等 hc 的状态与
  开着的提问都稳了 500 毫秒再说（连着两个提问时 hc 的 `msg` 与探头的结束信号谁先谁后不保证）；稳了还是对不上，不猜：最老的那个
  按「去 Mac」挂。`HcStatus` 为此多了 `kind`。
- 作答 = 分步发键，每一步之前核对「这道题还开着、卡还挂着、hc 报的正是这道题」；提交的回车永远是最后一步、单独一步。
- **发完核对（回执等到 omp 收下才回）**：3 秒内等 `question_end`，拿 omp 收到的答案与手机上选的比。对上 = 已作答；对不上 = 按
  「在别处答了」撤卡、回 `FAILED_PRECONDITION`（`answer_mismatch`，带 omp 实际收到的答案）；没等到、或者发键发到一半出了岔子
  （hc 报错、认不准原生框还开不开——位次从此数不准）= **不撤卡**，但卡换成「去 Mac」的、这道题手机上不再答，回 `UNAVAILABLE`
  （`answer_unconfirmed`）；omp 那头后来报了、答案对得上，卡仍按已作答撤。同一条确认的作答在路上时再答回 `answer_in_progress`。
  （原先设计里写的是「对不上 → 报错并撤卡；没等到 → 报错、卡不撤」，实现时把「卡不撤」落实成了「换成去 Mac 的卡」：留着能答的
  样子却答不了，等于骗人。）
- 挂起审批表多接一种「按键作答」的来源（没有等回话的请求，作答交给一个闭包去发）；`end` / `endAll` 对「结束信号由 agent 那头报」
  的通用。
- Android：`mac_only` → 只读卡（原文 + 去 Mac 回答）；题目下面显示说明；没有选项的题是填空；作答失败时服务端给了原因的照说
  （原先固定「作答没送达，请重试」）。
