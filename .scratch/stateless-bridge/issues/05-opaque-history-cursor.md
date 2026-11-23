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
