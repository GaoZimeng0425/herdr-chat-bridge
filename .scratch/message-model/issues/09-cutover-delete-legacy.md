# 09: 切换并删除旧路

**What to build:** 新消息模型成为唯一的路：手机默认走新路、试验开关删除；bridge、手机、Mods 里的旧逻辑全部删掉，只剩投影层一套。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 08

**Touches:** 手机（新路默认、删开关与旧归并逻辑）；bridge（删按行类别转换的旧归一化、旧的落盘取代规则、倒读翻页器与游标）；协议（删旧事件，iOS 改到能编译）；文档（技术方案、GLOSSARY 复核、HANDOFF）

**Status:** done（2026-12-03 合并 main `d38d411` 并部署，Mods 0.11.0 已装、APK 已装 Pad；用户 Pad 真机验收通过（2026-12-03））

- [x] 手机删除：追加 / 覆盖归并、占位按文字替换、临时块去重、光标推断、跨页合并兜底；交互层（自动加载、视口保持）保留
- [x] bridge 删除：按行类别转换的旧归一化、实时会话台里逐类行的落盘取代规则、倒读翻页器与不透明游标
- [x] 协议删除旧的追加 / 覆盖 / 进行中块事件与 history 游标；iOS 跟着改到能编译
- [x] 核对：bridge 没有定时器、不反复读文件；长会话打开耗时与内存占用记录在规格里
- [x] 文档：技术方案改写消息链路章节；GLOSSARY 复核「落盘取代」「实时会话台」「进行中的块」等条目；HANDOFF 同步
- [ ] 真机眼验清单（留用户，见实施记录）：steer 全流程、改写后重开、图片、翻历史、长会话打开速度
- [x] 全量测试全绿

## 实施记录（2026-12-03）

- 范围：proto 删 `Open` / `History` 与旧事件、三端同 commit 重生成；bridge 删 `TranscriptNormalizer` / `normalizeRecords` / `readWholeTranscript` / `TranscriptPager` / `ChatMsg` / 旧块状态机，`HcChatSource` 只剩 `openProjected`；Android 删「新消息模型（试验）」开关与全部旧路分支、启动时清掉旧偏好键；iOS 客户端库改走 `OpenProjected`（只保证能编译）；`herdr-chat-dump` 走 `openProjected`。
- **用户决定**：手机「没装 Mods」提示行直接删，不移植；Mods 剩下的语义过滤（子代理的片段 / 工具 / 输入、`/` 开头的输入不报）在本票搬进投影层——Mods 0.11.0 照报并带 `agentId`。
- **Mods 0.11.0**：不再报 `append` / `userAppend` / `user_input` 块；`prompt` 报 `{text, queued, agentId}`、`turn_done` 报 `{aborted}`；子代理的片段带它自己那次请求的 `step`。0.9.0 的旧上报得 422、`user_input` 块跳过；0.10.0 不带 `agentId` 的当主会话。**已经开着的会话要 `/reload-plugins`**。
- **补回的行为**：打开时还对不上会话（Claude 刚起、进程文件还没写出来）的流按终端挂着等，对上时以 `session_switched` 结束让手机重开，终端没了时收到「终端没了」——旧路有、删旧路时一起丢了（`ModsSessionSwitchTests` 两条新测试）。
- **有意保留**：Android 本地占位与投影层同文「发送中」块的去重，只在 `Sending` 时生效（评审后收窄：发送失败留着的那句不再挡）。
- **已知退步（iOS，按「iOS 暂缓」不修）**：发送成功即撤本地那句，iOS 不画进行中区域，那句话要等落盘才重新出现。
- 核对与实测见规格「实施记录 · 09」：会话路径没有定时器、打开时读一次；208 MB 会话 release 构建打开 5.2–6.7 秒、进程常驻峰值约 79 MB。
- 测试：只测旧路的删掉（`HistoryCursorTests`、`ModsThinkingAndPromptTests`、`ModsTurnDoneTests` 与各文件里的旧用例），共享行为的迁到新路；新增 `ProjectedSubagentTests`、等会话的两条、发送失败不挡占位（Android）；修了一条会抢拍的旧测试（`failedSendLeavesNoPlaceholder` 只等一条事件）。swift test 75 + 374、Android `testDebugUnitTest` 全绿；iOS 编译过；两个 Mods 检查脚本 OK。
- 评审（两轴）：Standards 无硬违规，返修了 `forEachLineBackward` 挪进 `BackwardLines.swift`、删墓碑注释；Spec 指出 Mods / 实时会话台残留的判断与 04 留下的 `landedTools` 外挂，已在本票收掉；`ProjectedLiveBlockValue` 沿用 `…Value` 惯例不改名。复评两轴 PASS；留着不改的判断题（都是既有写法、本票没新增）：AppViewModel 里清旧偏好键用裸字符串（同旁边的 `cmdpal.favorites`，删掉的键不值得再立常量）、iOS ChatStore 原地改数组（iOS 暂缓）、`InMemoryChatSource` 的重复 guard（测试假实现）、按 `LiveBlockKind` 分支的几处 `when`、`queued`（Mods / 投影输入）与 `waiting`（协议 / 手机）两个名字（05 定的协议字段）、主会话用 `agentId == nil` 表示。

**真机眼验清单（留用户）**

1. 回复进行中从手机发一句（steer）：发送中 → 等待中 → 插进这一轮，全程只有一个气泡。
2. 在电脑上改写最后一句（Esc Esc 回退）后在手机重开：只看到当前分支。
3. 有图片的会话：滑到才加载、点开全屏。
4. 往上翻历史到很早：自动加载、视口不跳。
5. 打开最大的那个会话：转圈几秒后出现，之后冒字正常。
6. 已开着的 Claude 会话 `/reload-plugins` 后冒字、工具卡照常；开一个带子代理的任务，子代理的片段不出现在主列表的进行中区域。
