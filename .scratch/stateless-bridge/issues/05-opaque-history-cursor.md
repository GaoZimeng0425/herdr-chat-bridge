# 05: 翻历史改用不透明游标

**What to build:** 往上滑动一页页加载更早的消息，每台设备各翻各的；会话被切换后用旧位置继续翻，会得到明确的失效提示并回到最新一页；首次打开就知道还有没有更早的消息（spec「游标与分页」）。

**Blocked by:** 03

**Status:** ready-for-agent

- [ ] proto：HistoryRequest 的 before 改为不透明游标（sessionId 加字节偏移，偏移指向该页最旧消息首条记录的行首）；首个快照和 HistoryReply 都返回"更早一页"的游标；没有更早时游标为空且 more=false
- [ ] 空游标返回最新一页；sessionId 不符或偏移越界返回 FAILED_PRECONDITION（消息注明游标失效）
- [ ] 从游标位置往前按块读，攒够 limit 条完整消息或读到文件头为止；超大单行不导致失败（参考 01 的结论）
- [ ] 回归测试 5（先红后绿）：空游标 → 最新页；过期游标 → 失效错误码
- [ ] Android：加载更早改用服务端给的游标，收到失效错误码时重新打开会话；iOS 只适配接口（iOS 无翻页 UI，属已登记欠账）
- [ ] proto、生成码（gen-proto.sh swift）、Android、iOS 同一个 commit
- [ ] Android testDebugUnitTest 全绿；swift test 全绿
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## Comments

**01 spike 结论对本票的影响（2026-11-23，协调者补）：**
- **同一 message.id 的记录在 jsonl 里不一定连续**：并行工具调用是 `assistant A → user(tool_result) → assistant A`，中间还可能夹 attachment 和 isMeta 的 user 记录。分组时，把"只含 tool_result 的 user 记录""isMeta 的 user 记录"和非 user/assistant 记录都排除在"消息"之外（spike 在 6 个大文件上验证，按此规则排除后不连续归零）。
- 分页切点只能落在一个消息组的首条记录上，否则一条消息会被拆到两页。
- 倒读跨块拼接不要用 `chunk + buf`（MB 级单行会退化成平方复杂度），改用块列表，找到换行再拼。实测 114MB 文件首页 41–232ms。
