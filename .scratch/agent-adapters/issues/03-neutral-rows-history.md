# 03: 中立行·历史侧

**What to build:** 投影改成只吃中立行（ADR 0001）：定下中立行与词典的接口；Claude 词典的历史侧把会话文件的行（含当前分支的选择）翻成
中立行；投影的历史路径不再认识 Claude 的行格式。用户看不到任何变化——Claude 的整串逐字节不变。

来源：`.scratch/agent-adapters/spec.md`（中立行与词典）；`docs/adr/0001-projection-eats-neutral-rows.md`。

**Blocked by:** 01（bridge 适配器骨架）——重构的是 Claude 适配器的内容路径。与 02 触点不重叠，可以并行。

**Touches:** 中立行与词典的接口；Claude 词典的历史侧（分支选择、行分类、工具摘要、任务变更、提示行）；投影的历史路径；
会话文件阅读到投影的接线。

**Status:** done（2026-12-04 合并 main：`136eb52` + 评审返修 `9123691`；19:13 已从 main 部署 bridge；纯 bridge 重构，手机 / Pad 不用换 APK、画面应与以前完全一样）

- [x] 投影的历史路径不再引用 Claude 的行类型：Claude 的行只出现在 Claude 词典与阅读器里
- [x] 中立行带稳定编号与关联号（工具调用号、块号），种类覆盖 spec 列的几类；不该显示的记录由词典丢弃
- [x] 现有投影测试（分支、提示行、工具卡回填、任务变更、排队附件、翻页）断言一字不改、全部通过；入口经 Claude 词典
- [x] 逐字节不变：Fixtures 里全部会话的整串（含进行中区域与光标）改动前后相同；Mods 的现有测试与 Android 截图基线不改即过
- [x] 立起词典一致性测试：喂「同一段对话」的录制，断言中立行与整串；本票只有 Claude 一份，接口留给后面的 agent
- [x] 性能不回退：打开 200MB 级会话的首屏时间与内存与改动前同量级（对照 HANDOFF 里性能事故修好后的数字）
- [x] 技术方案文档里投影一节按新结构更新（章节号被代码注释引用，重排前先搜）

## Comments

### 实施记录（2026-12-04）

- 中立行 `NeutralRow`（`NeutralRow.swift`）四类：`user`（正文 + 图片引用 + `spokenId`）/ `assistant`（内容块 `NeutralPart`：正文、思考、
  工具调用的开始，带调用号 / 工具名 / 摘要 / 任务变更；另带这一行里出现过的全部工具调用号 `landedTools`——外壳工具不出卡，调用号照样报）/
  `toolResults`（调用号、成败、预览、TaskCreate 的编号；工具看的图的引用）/ `notice`（已压缩 / 被打断 / API 出错）。每行带稳定编号
  （记录自己的 uuid）与时间戳。词典接口 `RowDictionary.rows(from:)`。
- Claude 词典 `ClaudeRowDictionary`（历史侧）：行分类、斜杠命令、打断标记、压缩边界、API 出错、工具结果、排队附件、工具摘要与任务变更、
  图片引用都从 `Projection.swift` 原样搬来。当前分支的选择也归它（包着原有的 `TranscriptBranch`：阅读器逐行 `locate`，读完问
  `currentBranch()`）。不该显示的、sidechain、没有 uuid 的行 → nil。
- 投影 `TranscriptProjection`：历史路径只吃中立行；成组、去重（`spokenId`、行编号）、回填、提示行排在哪留在投影。手动压缩后补读尾部
  （`applyTail`、`CompactionTailReader`）也吃中立行。
- 实时路径（`apply(mods:)`、`isSpokenPromptRow`）仍把 Mods 的行还原成文件行的样子、经 `ClaudeRowDictionary.row` 翻成中立行再接
  （`applyClaude`）——留给 04。
- `plainText` 从 `TranscriptProjection` 的静态方法提成 `Normalize.swift` 的自由函数（词典、投影的实时路径、进行中区域共用）。
- 测试入口：4 个既有测试文件里直接拿 Claude 行喂投影的 7 处调用改成经 `ClaudeRowDictionary`（断言一字未改；
  `TranscriptLinePeekTests` 一条说明基准的注释同步）。

### 验证

- 全量 `swift test --no-parallel`：498 条绿（返修后的 `9123691` 上重跑）。新增 `ClaudeRowDictionaryTests` 10 条（先红后绿：第一版红在
  `cannot find 'ClaudeRowDictionary'`）+ `RowDictionaryConsistencyTests` 1 条。
- 逐字节不变：改动前后各抓一遍指纹——整串（limit 0）/ 末 10 条 / 每一条 / 工具两行的编号 / 逐条翻页（limit 5）/ 进行中区域与光标 /
  `endOffset` / `rowOffsets` 的 SHA256——10 个夹具 + 7 份真实会话快照（0 / 0.8 / 3.3 / 12.1 / 35.5 / 73.3 / 218.5 MB）全部相同，
  debug 与 release 两种构建下都相同。探针是临时文件（`Adapter03FingerprintProbeTests`，环境变量门控，没入库）。
- 性能（release 构建，`readProjectionRead` 读一遍的耗时：改动前一次 → 改动后三次）：
  218.5MB 4609 → 4686 / 4684 / 5120 ms（最小值 +1.6%）；73.3MB 1700 → 1701 / 1707 / 1717；35.5MB 854 → 929 / 1075 / 1206；
  12.1MB 137 → 154 / 239 / 155。读取期间的进程驻留增量同量级（218.5MB 那份 5 → 5 / 0 / 11 MB）。
  **中等文件的最小值高 9–13%**：同一个构建连续三遍的波动就有 ±40%，debug 构建下方向还相反（改后快 25–30%）——分不清是噪声还是
  每行多几毫秒的分配；绝对值几十毫秒，200MB 级不回退。
- Android 截图基线：`android/` 没有任何改动、协议没动，没重跑 gradle。
- 两轴评审各一轮。规范轴 APPROVE：P2「词典里的 `promptText` 与 `plainText` 逐字节相同」已删（`9123691`）；两条 P3 没改
  （`applyAssistant` / `applyToolResults` / `appendNotice` 收拆开的 `(id, ts)`；`applyClaude` 纯转发，等 04 删）。
  规格轴 REQUEST_CHANGES，唯一实质发现是 P1「验收第 7 条技术方案未更新」（实施者原计划合并后写）→ 已随收官文档提交。
  规格轴评审员独立重跑了指纹对照与两条新测试，并亲核了下面「见过」集合那一处。
- 部署：合并后从 main 跑 `zsh mac/build.sh`（90 秒），19:13:40 新进程起、监听 7790。**没做**对已部署 bridge 的 RPC 级对照
  （要起 hc，用户规定先问）——真实会话快照走的就是适配器打开会话时调的同一个 `readProjectionRead`。

### 给票 04 的话

- 要换成「Mods 的行 → 中立事件」的地方：`ClaudeRowDictionary` 里「实时那条路暂借的入口」一节（`isSpokenUserRow`），以及
  `TranscriptProjection` 的 `fileRow` / `promptContent` / `applyClaude` / `isCompactCommand` / `isSpokenPromptRow` / `delivered` /
  `queueReported`。
- 投影的「见过」集合现在只记翻成了中立行的行（改动前所有带 uuid 的非 sidechain 行都记）。它唯一的用处是 `tailWanted` 的
  `!seenRows.contains(uuid)`；`/compact` 命令行在文件里是普通用户行、照样翻成用户气泡，所以语义没变——04 动实时路径时留意。
- 词典一致性测试接新 agent：往 `recordings` 里加一份（记录编号按 u1 / a1 / t1 / r1 / n1、时间戳同值），期望值不动。
- 没做的：`RowDictionary` 目前只有一个实现（omp / opencode 的词典在 06 / 11）；工具结果的「详情引用」仍是行编号 + 阅读器记的
  字节偏移，omp 的会话文件不是这种形状时要另想。
