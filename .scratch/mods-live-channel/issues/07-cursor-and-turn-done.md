# 07: 光标与「说完了」

**What to build:** 回复进行中，列表末尾有打字光标；Claude 说完就停。被打断时已经出来的内容留在屏幕上，直到下一轮开始。打开空闲会话时不出现光标。

**Blocked by:** 06

**Touches:** Android 会话页（光标、完成边沿、被打断时的保留）；状态归约。

**Status:** done（2026-12-02；真机眼验留用户）

- [x] 归约测试：首个进行中块开始 → 光标亮；`turn_done` → 灭；重放后状态正确（说到一半打开时光标是亮的）；下一轮开始时，上一轮没落盘的半截被撤掉。
- [x] 被打断：已显示的文字保留；「Claude 会不会把被打断的半截写进文件」的实测结论回填到规格。
- [x] 界面：光标样式遵循 `DESIGN.md`（新增 token 与组件条目入表，与主题 token 同一个 commit）；截图基线亮、灭两态。
- [x] 新测试做过变异验证；真机眼验（留用户）：光标出现与消失的时机。

## Comments

**2026-12-02 实施记录**

```
Mods turn_done ─► 实时会话台（半截留到下一轮开始；重放末尾补 turn_done）─► Open 流 ─► ChatStore.replying ─► cursorPlacement ─► 会话页光标
```

**动手前实测**（真 Claude Code + 产品 Mods 0.4.0，`LiveModsEndToEndTests.exerciseInterrupt` 新加的两景，跑了三次；结论已回填规格「合并规则」）

1. **说到一半打断**：正文块（191 / 254 / 270 字）都在 `turn_done` 之前被落盘取代，会话文件里有这一行——确认票 00 的结论，文字不会变。
2. **工具跑到一半打断**（`sleep 30`）：`turn_done` 在打断后约 70 毫秒就到，引擎约 **1.1 秒后**才补写合成行（真正的 Bash 调用）与它的结果（`Still running when the code stopped…`，`is_error`）；在它们前面还先到一行 `prompts` 为空的用户行（结果行）。改之前 bridge 在 `turn_done` 时把卡撤掉，1.1 秒后再以正式卡冒出来（闪一下）。
3. 本机思考正文为空：被打断时空的思考块没有可留的。

**用户拍板（2026-12-02，本 tab）**：光标形态 =「贴正文末尾」——回复进行中末项是 AI 正文时贴在最后一个字后面（落盘前后都跟着）；末项是工具卡 / 思考块时不画；Claude 还没出字（末项是你的话）时在 AI 位置单独一个。

**做了什么**

- **bridge**（`LiveSessions`）：一轮结束时已显示、没落盘的半截（有字的正文 / 思考、工具卡）标成「上一轮留下的」不撤（`finishTurn` / `lingers`），空的思考、没被等着的用户输入照旧当场撤；下一轮开始（你的一句、新片段、工具开始、排队那句落盘）先 `drop` 半截（`beginTurn`）；迟到的助手行、`prompts` 为空的用户行不算下一轮，合成行照常原位取代工具卡；心跳对齐不碰半截。Open 流重放：一轮已结束（`turnActive` 为假）且有块时末尾补一条 `turn_done`；bridge 中途重启时 hello 带着回复的块就算这一轮还在说。**proto 没改**，iOS 不受影响。Mods 没改。
- **Android**：`ChatStore.replying`（`started` 亮、`turn_done` 灭，落盘不灭；快照 / reset / 换会话 / Mods 掉线清，靠重放恢复）；`cursorPlacement`（`chat/CursorAt.kt`，纯函数）；`ui/chat/StreamingCursor.kt`（tint 竖条 2dp × 1em、1 秒一闪、透明度只在绘制阶段读；行内占位 / 单独一行）；留下的思考显示「已思考」、留下的工具卡不带微光。
- **截图基线**：`ChatLiveTextPreview`（亮）、新 `ChatLiveInterruptedPreview`（灭：半截在、无光标）、`ChatLiveThinkingAndInputPreview`（光标贴在正文后）；其余基线零变化。
- 文档：`DESIGN.md`（`components.streaming-cursor`、`spacing.streaming-cursor-width` 与 `Theme.kt` 的 `S.cursorWidth` 同 commit；会话页「无流式光标」改写、加「说完了与被打断」）；`GLOSSARY.md`「进行中的块」；`docs/技术方案.md` 实时内容段；规格「合并规则」「从上报到事件的翻译」「实时会话台」。

**与票面不同、或有意的决定**

1. **留的不只是文字**：票面写「已显示的文字保留」；实测里真正会被撤掉的是工具卡（文字本来就落盘），所以有字的思考与工具卡一起留，规则一条。
2. **「下一轮开始」的判定**按事件种类：你的一句 / 片段 / 工具开始 / 落了你的话的用户行。迟到落盘的行属于上一轮——这一条是端到端第一次跑红后补的（`prompts` 为空的结果行先到，把卡撤了）。
3. **已知缺口**（都不影响内容，只影响光标 / 微光的时机）：① 一轮里两块之间（上一块已落盘、下一块没开始）打开会话，重放没有块，光标要等下一块开始才亮；② bridge 中途重启时 Mods 手上只有排队的话，重放补 `turn_done`，光标灭到下一块开始；③ 打断后约 1 秒内就发下一句，工具卡会先被撤、合成行到了再以正式卡出现；④ 后台 REPL 在一轮结束之后才来 `tool.call` 会让 bridge 认为这一轮在进行（只影响下次重放补不补 `turn_done`；末项是工具卡时本就不画光标）。
4. 进行中的工具卡「在跑」改成看 `replying`（06 是「卡在就在跑」）：06 那条「会话状态没跟上」的测试前提补成 Mods 说还在回复。

**测试**（Swift 全量 380 + 71、Android 全量 379 条全绿，spotless 与截图 verify 过；`MODS_LIVE=1 LiveModsEndToEndTests/realModsStreamThroughTheBridge` 用真 Claude Code 跑通，实验会话已 cleanup）

| 测试 | 守什么 |
|---|---|
| `ModsTurnDoneTests`（主缝 8 条） | 半截留到下一轮开始（你的一句 / 片段）；迟到的结果行不算下一轮、合成行原位取代工具卡并回填失败；空思考不留；心跳不撤半截；一轮结束后打开 = 重放半截 + turn_done；空闲只挂排队的话 = 重放 + turn_done；bridge 中途重启（hello 带正文）重放不补 turn_done |
| `ModsLiveChannelTests` / `ModsThinkingAndPromptTests` / `ModsToolCardsTests` 改 5 条 | 原「turn_done 撤半截」改成留到下一轮、下一轮后归零；排队那句落盘先撤半截；hello 只带排队输入时重放补 turn_done |
| `ChatStoreCursorTest`（6）、`CursorPlacementTest`（5） | 亮灭归约（started / 落盘 / turn_done / 快照 / reset / 换会话 / Mods 掉线 / 别的终端）；落点（正文贴尾、你的话单独一行、工具卡与思考不画、不在回复不画） |
| `ChatScreenCursorTest`（7）、`ChatScreenLiveTest` +1 | 光标节点个数：进行中正文 / 刚落盘正文 / 你的话 / 工具卡 / 未闭合代码块 / 一轮结束；留下的思考是「已思考」；留下的工具卡组头不是它 |
| `LiveModsEndToEndTests.exerciseInterrupt`（真机） | 说到一半打断：正文块全被落盘取代、已显示的是落盘正文的前缀、文件里有；工具跑到一半打断：卡被迟到的合成行取代（不被撤） |

**变异验证**：bridge 16 个、Android 18 个，全部被杀（含返修后补的两个：留下的工具卡仍闪、`finishTurn` 漏报要撤的块）。

**评审记录**（项目版 `/code-review` 两轴，各自全新上下文，一轮）

- Standards：无 P0/P1。P1 票面没记录 / P2 没有变异记录 → 本记录；P2 `turn_done` 与 `finishTurn` 两处各算一遍要撤的块 → 收成 `finishTurn` 返回；P3 行内占位写了 glyph → 去掉；P3 重复的归约测试 → 删；P3 文件末尾换行被编辑工具吃掉 → 补回、工具已改；判断题未改：`turnActive`（bridge）与 `replying`（手机）分属两层、三处按块种类分支各管一件事。P3 测试 e9ca5dd 晚于实现补上（流程瑕疵，记下）。
- Spec：无 P0/P1。**P2 留下的工具卡在空闲会话上一直带微光** → 改看 `replying`、补测试；P3 DESIGN「另起一行」条件比实现窄 → 写准；P2 票面记录 → 本记录；其余 P3（两块之间打开不亮、bridge 重启只挂排队话、打断后 1 秒内发下一句闪一下、后台 REPL 跨轮、留的范围比票面宽）记入上面「有意的决定」。

**真机眼验清单（留用户）**：前置——bridge 从 main 部署（Mods 不变，仍 0.4.0，已开的会话不用 `/reload-plugins`）；手机装从 main 出的 APK。

1. 发一句让它长答：回复一出字，末尾就有一根蓝色竖条贴着最后一个字闪；说完（终端里那一轮结束）就没了。
2. 回复刚发出、Claude 还没出字：你那句气泡下面单独一根光标；出字后它跑到字尾。
3. 让它跑工具（`sleep 5`）：工具卡在跑时带微光、没有光标；跑完接着说话，光标回到字尾。
4. 说到一半在 Mac 上按 Esc 打断：文字原样留着，光标停；工具跑到一半打断：卡还在（不闪），约 1 秒后变成失败的正式卡、不消失再出现。然后再发一句：它出来之前没有残留的半截。
5. 打开一条空闲会话：没有光标；说到一半切走再切回：光标还在闪。
