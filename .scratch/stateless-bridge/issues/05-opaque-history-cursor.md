# 05: 翻历史改用不透明游标

**What to build:** 往上滑动一页页加载更早的消息，每台设备各翻各的；会话被切换后用旧位置继续翻，会得到明确的失效提示并回到最新一页；首次打开就知道还有没有更早的消息（spec「游标与分页」）。

**Blocked by:** 03

**Status:** done（merge 1e1b369；真机验收：短会话项 agent 验过，余项 2026-11-24 用户眼验确认无问题）

- [x] proto：HistoryRequest 的 before 改为不透明游标（sessionId 加字节偏移，偏移指向该页最旧消息首条记录的行首）；首个快照和 HistoryReply 都返回"更早一页"的游标；没有更早时游标为空且 more=false
- [x] 空游标返回最新一页；sessionId 不符或偏移越界返回 FAILED_PRECONDITION（消息注明游标失效）
- [x] 从游标位置往前按块读，攒够 limit 条完整消息或读到文件头为止；超大单行不导致失败（参考 01 的结论）
- [x] 回归测试 5（先红后绿）：空游标 → 最新页；过期游标 → 失效错误码
- [x] Android：加载更早改用服务端给的游标，收到失效错误码时重新打开会话；iOS 只适配接口（iOS 无翻页 UI，属已登记欠账）
- [x] proto、生成码（gen-proto.sh swift）、Android、iOS 同一个 commit
- [x] Android testDebugUnitTest 全绿；swift test 全绿
- [x] 真机验收（部分完成，余项留用户，见下）（2026-11-24 用户确认：「我之前都看过, 没什么问题」，余项按用户眼验通过销账；09 菜单入口因 Thaw 不显示图标未眼验，用户决定先不管）：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## Comments

**01 spike 结论对本票的影响（2026-11-23，协调者补）：**
- **同一 message.id 的记录在 jsonl 里不一定连续**：并行工具调用是 `assistant A → user(tool_result) → assistant A`，中间还可能夹 attachment 和 isMeta 的 user 记录。分组时，把"只含 tool_result 的 user 记录""isMeta 的 user 记录"和非 user/assistant 记录都排除在"消息"之外（spike 在 6 个大文件上验证，按此规则排除后不连续归零）。
- 分页切点只能落在一个消息组的首条记录上，否则一条消息会被拆到两页。
- 倒读跨块拼接不要用 `chunk + buf`（MB 级单行会退化成平方复杂度），改用块列表，找到换行再拼。实测 114MB 文件首页 41–232ms。

## 实施记录（2026-11-23）

- **proto**：`HistoryRequest.before` 字段号不变、语义改不透明游标；`ChatSnapshot`/`HistoryReply` 增
  `string before = 3`（更早一页的游标，`more=false` 时为空）。游标 = base64url(`v1|<sessionId>|<offset>`)，
  offset = 该页最旧消息**首条记录的行首**；解析取最后一个 `|`，解不开/旧客户端传来的消息 id 一律按失效。
- **失效**：sessionId 不符、offset 越界或 `offset-1` 不是换行（截断重写）→ `FAILED_PRECONDITION`，
  message 前缀 **`cursor_expired`**（同码已被 `not_an_agent` 占用，客户端靠前缀区分）。空游标 = 最新页。
- **倒读**（`TranscriptPager.swift`）：`readPageBackward` 64KB 块倒读、块列表拼行（MB 级单行线性），
  看到第 limit+1 个消息组即停；计组键 `messageGroupKey` 与 normalize 同源。按 01 spike 规则，
  isMeta 的 user 记录不再是消息——rebase 06 后收进 `userInputText` 单点，**连带 06 的 working 计时也
  不再把图片元信息记录当用户输入**（补了 StateSince 测试）。用户可见变化：`[Image: original …]`、
  `<local-command-caveat>` 这类系统注入不再显示成用户气泡。
- **快照游标**：`TranscriptReader` 记行偏移，`normalizeIndexed` 给出每条消息首条记录下标；04 的
  `Attachment.attach` 返回 `IndexedTranscript`，`FollowEvent.reset` 带新会话 sessionId——切换后新快照
  的游标属于新会话（测试 + 变异验证）。
- **Android**：`ChatStore.historyCursor()/moreHistory` 取代 `oldestMessageId()`；「加载更早」只在 more 时
  显示（首个快照即知）；`isCursorExpired` → Toast「会话已切换，已回到最新」+ 重开会话。Pad 预览数据设
  `moreHistory` 保持截图基线不变。**iOS**：kit `BridgeEvent`/`ChatStore` 适配游标（无翻页 UI，欠账照旧）。
- **测试**：`HistoryCursorTests` 8 条（seam：fake hc + 临时 claude 目录 + loopback gRPC）——回归 5 前半
  （空游标）与后半（会话切换/截断/畸形游标）均先红后绿；分组不拆页（并行工具调用夹 tool_result/isMeta/
  attachment，limit=1 逐页拼回 == 全量快照）；1.2MB 单行跨块；切换后新快照游标有效。老测试 5 处
  「消息 id 当游标」迁到新契约。
- **真实数据**：本机 119/101/85MB 会话从末尾翻到文件头，拼出消息与正向全量归一化逐条相同（0 差异）；
  首页 114–842ms（debug 构建，机器 load ~50，波动大）。
- **门禁**：swift test 148 + 43 全绿；Android testDebugUnitTest 165 全绿；iOS、mac `xcodebuild` 通过（未部署）。
- **/code-review**（用户要求不开子 agent，本会话逐轴审）：Standards 修了 `readPageBackward` 超 50 行、
  游标解析脆弱；遗留 nit——倒读读盘出错时按「到头」处理（`more=false`）。Spec 修了第 10 条「失效提示」。
- **既有 flaky（负载下）**：`RecoveryDisciplineTests.stopStartServerRecoversAgentsAndChat`、
  `HcAgentSourceTests.eventsFanOutAsUpdatedAndGone` 在 load ~50 时间歇红，单跑多数通过，与本票无关。
- **顺带发现**：06 的 `lastTimestamp` 倒读用 `chunk + carry` 拼接（spike 指出的平方退化形态），命中即停
  所以通常无碍；需要时可改用本票的 `forEachLineBackward`。

### 真机验收步骤（留用户）

部署本 main（`zsh mac/build.sh`，注意与 09 的 hook 验收错开）+ 装 `android/app/build/outputs/apk/debug/app-debug.apk`：
1. 打开一个长会话：顶部出现「↑ 加载更早」；短会话（不足一页）不出现。
2. 连点加载更早直到翻到会话开头：消息不重复、不缺，翻到头后入口消失。
3. 翻到一半时在电脑上 `/clear`：再点加载更早 → Toast「会话已切换，已回到最新」，界面回到新会话最新页。
4. 两台设备各自翻到不同位置，互不影响。


### 真机验收记录（2026-11-24，06 票 tab 顺带，部署 main 494b32b + 装 debug APK）

- 步骤 1 短会话一半 ✅：t1bz 会话约 35 条消息（< Open 默认 limit 50），滑到顶是首条「继续」，没有
  「加载更早」入口。
- 步骤 1 长会话一半、步骤 2–4 ⏳ 留用户：当时唯一的 agent 就是 t1bz，没有超过 50 条消息的会话；
  `/clear` 要改真会话，两台设备也没有，没替用户新建或改动会话。
- 操作注意：在手机上用 adb 滑动，不要从顶部起手、不要斜着滑，否则会触发系统 app「一步」（One Step）。
  用 x 固定的中部竖直慢滑（`input swipe 540 900 540 1500 400`）没问题。
