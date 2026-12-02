# 04: 冒字：进行中的块与光标

**What to build:** 新路下 Claude 边说，字边出现；思考中、正在跑的工具卡照旧；一段说完，冒出来的内容被写进文件的定稿取代、不出两遍；说到一半时打开会话能看到这一段从头到现在的全文；打字光标由投影层定位，始终跟着 Claude 正在写的地方。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 03

**Touches:** 投影层（进行中区域、落盘行取代、打开时补发）；协议（进行中接字、进行中整段重设、光标锚定）；手机进行中区域与光标

**Status:** 实施完成、已合并部署，待真机验收（2026-12-03）

- [x] 进行中的块挂在列表末尾，落盘行取代的配对沿用现有规则（哪次请求的第几块、工具调用号）
- [x] 片段丢失时落盘行纠正内容（测试：漏喂几段片段，落盘行到达后内容完整）
- [x] 打开会话时补发正在说的那段到目前为止的全文
- [x] 协议新增「进行中接字」「进行中整段重设」与光标锚定（是否在回复 + 锚定的条目）；手机不再自行推断光标
- [x] 一轮结束（含被打断）时留下的半截的显示规则沿用现有约定（GLOSSARY「进行中的块」）
- [x] 主缝与手机操作测试覆盖以上各条；全量测试全绿
## Comments

### 实施记录（2026-12-03，feature/mm-04-in-progress，merge `7b560c0` ff）

**做了什么**

- 协议：`ProjectedEvent` 加 `live_delta = 6`（进行中接字：往指定块末尾追加文本）与 `live_reset = 7`（进行中整段重设）；
  新增 `ProjectedLiveState`（`blocks` + `cursor`）、`ProjectedLiveBlock`（正文 / 思考 / 工具卡）、`ProjectedCursor`
  （`replying` + 锚定 `entry_id` / `live_block_id` / `standalone`；不设锚定 = 不画）。`ProjectedList` 加 `live = 3`：
  首条整串原子带上打开这一刻的进行中全文与光标。四端同一个提交（proto、Swift 生成码、bridge、Mods、Android）。
- Mods 0.6.0：`forwardRow` 给主会话非合成的 response 门行带上 `step`（哪次模型请求），投影层按它撤掉被这一行取代的进行中的块。
  合成行、子代理行、其它门不带。旧路上报一行未改。
- bridge：进行中区域收进投影层的值类型 `ProjectedLiveArea`（`Projection.swift`）——块的开 / 长 / 撤、`turnActive`、
  半截留存全在这里，`TranscriptProjection.apply(_ input:)` 是新路统一入口（行 / 片段 / 工具 / 心跳 / 轮结束 / 终端结束）。
  `liveSnapshot` = 可见块 + 投影层算出的光标；`takeLiveChange()` 与上次发出的做差——纯追加文本发 `live_delta`，
  其余（新块、撤块、光标动）发 `live_reset`，没变不发。
- `LiveSessions`：每份状态多留一份 `projectedLive` 快照（与新路开着 的流共用同一个值类型），后来打开的流经
  `ProjectedSubscriber.seed` 拿到它 + 最近行；`ProjectedFeed.start` 依次接「最近行 → 进行中快照 → 读文件期间攒的事件」算进首条整串。
- Android：`BridgeEvent.ProjectedLiveDelta` / `ProjectedLiveReset`；`ProjectedList` 带 `liveBlocks` + `cursor`；
  ChatStore 照做（按终端隔离、找不到编号的 delta 忽略）；`projectedCursorAt` 把服务端锚定对应到渲染项
  （同条目多段正文贴末段、目标不在屏幕上退回 None），`ChatScreen` 新路下用它、旧路仍走 `cursorPlacement`。

**有意的决定 / 与票面的出入**

- **`step` 由 Mods 带在 row 上**，而不是 bridge 从旧路 `append` 事件反推：旧路 09 要删，新路的输入要自洽。
  `row.step` 只对主会话非合成 response 门有值，其它为 nil；解析时带了但认不出 → 整条不认（与其它字段同口径）。
- **进行中区域的状态机是从旧路 `LiveSessions` 搬过来的同形副本**（Standards 轴 P2 Duplicated Code）。两条路在 09 之前并存，
  本票没有把旧路改成调用新副本——旧路有自己的一套测试与事件形状（started/delta/commit/drop），硬抽共享件会把 09 的删除面
  拉进 04。**09 删旧路时，`LiveSessions` 里的 `Block` / `alignBlocks` / `finishTurn` / `land` 整片删除，这份副本就是唯一的一份。**
- 光标落点规则与 mods-live-channel 07 完全一致（贴正文末尾；末项是思考块 / 工具卡不画；末项是用户消息或空列表单独一行），
  只是判断从手机搬到了 bridge。手机端只做「编号 → 渲染项」的对应。
- 打开时首条整串带 `live`：有进行中块或 `replying` 时才带（空的不占字段）。
- 一轮结束留下的半截（GLOSSARY「进行中的块」）：下一轮开始的清场认两种信号——新片段 / 工具（`beginTurn`）、
  prompt 门来了「你说的话」的行（`isSpokenPromptRow`，与历史同一口径）。迟到的合成行 / 工具结果行不算下一轮开始。
- 思考块超过 2000 字后 `shown` 不再变化 → 不再推事件（与旧路 `grow` 的前缀判断同效）。

**测试**（每条新测试做过变异验证：bridge 15 个、Mods JS 3 个、Android 7 个，全部变红）

- 主缝 `ProjectedInProgressTests`（14 条）：首段开块 + 续段接字 + 落盘行取代 + 光标三段迁移 + turn_done 熄灭；
  漏片段被落盘行纠正；不同请求的块互不误撤；思考空串立刻占位、思考行落盘只收思考；工具卡按调用号取代、先落盘后到的 tool.call 不重开卡；
  说到一半打开补发全文；hello 恢复进行中块；被打断半截留存 + 心跳不撤 + 下一轮清场；迟到合成行原位取代被打断的工具卡；
  插话插入后光标 standalone；空正文不占位；正文行落盘连带收掉未落盘的思考；思考超长截断后停推；hello 同前缀补差 / 分叉重开。
- `ProjectedLiveTests.shape` 认得新事件；`ModsInstallerTests` 跟版本 0.6.0。
- Android：`ProjectedMappingTest`（list.live / live_delta / live_reset 映射、未知块跳过）、`ChatStoreProjectedTest`
  （打开带全文与光标、接字只接对应块、重设替换、按终端隔离）、`CursorPlacementTest`（新模型服从服务端锚定）、
  `ChatScreenCursorTest`（服务端说不画就不画 / 锚到已落盘条目画一个）。
- 全量：Swift `swift test --no-parallel` 70 + 403 全绿；Android `testDebugUnitTest` 513 条 + `spotlessCheck` 全绿；
  Mods JS `row-reports-check.mjs` / `tool-reports-check.mjs` 双 OK。iOS 未改（proto 纯增量，评审核对无受影响符号）。

**评审**（项目版 `/code-review`，两轴并行，一轮）：Standards——APPROVE-WITH-NITS：硬违规仅术语（GLOSSARY「进行中的块」
_Avoid_「草稿块」；已把指代块的「草稿 / 定稿」全换成规范词，spec 原文指动作的「草稿换定稿」保留在提交标题）；
判断项：进行中状态机与旧路同形（见上有意的决定）、同一 row 两套入口、`landedTools` 外挂、`ProjectedLiveBlockValue` 命名、
`live:` 默认值——留 09 删旧路时一并收。Spec——APPROVE：六项全落地、无超范围、无阻塞缺陷；P3 小注：新路仍复用旧路
`shownLiveBlocks`（当前 TEXT/THINKING/TOOL 行为等价）、`modsConnected = null` 让 `showWaitingReply` 在无光标时退回看 `working`——
05 / 09 清理。返修只动注释，未重开评审轮。

**真机验收清单**（设置 → 试验 →「新消息模型（试验）」打开；Mods 升到 0.6.0 后**已开着的 Claude 会话要 `/reload-plugins`**）：

1. 打开一个空闲会话，在 Mac 上发一句：Claude 一出字手机上就有，逐段长出来，光标贴在最后一个字后面闪。
2. 回复进行中退出会话再进：这一段从头到现在的全文都在，光标在末尾，后面的字接着长。
3. 让 Claude 输出一段长回复（带代码块更好）：过程中光标始终跟着正文走；说完光标熄灭，显示的内容与重开会话后完全一样、不出两遍。
4. 回复进行中（最好在跑工具时）看手机：「思考中」折叠卡出现 → 变成「已思考」；工具卡开始就出现、跑完结果回填到卡上（Code Mode 下成功的结果预览本来就是空的）。
5. Claude 回复中途按 Esc 打断：已说出来的半截留在屏幕上、光标熄灭；在 Mac 上再发一句，半截消失。
6. 回复中途插一句话（steer）：被 Claude 接收后出现在原位，此时光标在末尾单独一行；Claude 继续说后光标回到正文。
7. 已知限制（05–07 才做）：没有「等待中」占位、手机发送后那句要等写盘才出现、只显示最近 300 条、不能往上翻。

验收后：`zsh mac/build.sh --release`。
