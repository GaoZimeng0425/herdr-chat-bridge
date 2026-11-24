# 09: 测试基建——HerdrBridgeKitTests 旧 target 间歇崩溃（signal 13/5）

**What to investigate:** 全量 `swift test` 时旧 target `HerdrBridgeKitTests` 间歇性崩
（`swiftpm-testing-helper exited with unexpected signal code 13`，另见 signal 5 与
`Fatal error: Index out of range` 于 TranscriptReader 时代用例）。07 票两轴评审期间
实测：worktree 3 跑 1 绿 2 挂；**父提交 f77da15（本票之前）3/3 复现**——先于 07 票
存在，非本票引入；干净 HEAD 树提取同样复现。两 target 并行时更易触发，单跑较稳。

影响：合并门禁不可靠（全量回归要看运气）；HerdrChatClientTests（新 target）所有
运行中稳定全绿，不受波及。

**Blocked by:** 无

**Status:** done

- [x] 定位崩溃源（swiftpm-testing-helper 层面？某用例的并发竞态？双 target 并行资源）
- [x] 复现率量化（连续 N 跑的崩溃分布）
- [x] 修复或在 CI/本地门禁上给出稳定策略（如 --no-parallel 或串行 target）

## Comments

- 2026-11-24 triage → ready-for-agent，范围扩为「全量 swift test 负载下不稳定」：除 signal 13/5
  崩溃外，stateless-bridge 02/05/07/11 与 swift-grpc 04 票都记了高负载（并行 tab 编译，load
  50–90）下的间歇红：`HcClientTests.hcStateGoesUpDownUp` / `subprocessDeathRestartsWithBackoff`
  （固定 700ms 睡眠断言）、`RecoveryDisciplineTests.stopStartServerRecoversAgentsAndChat` /
  `oversizedSnapshotPassesThrough`、`HcAgentSourceTests.eventsFanOutAsUpdatedAndGone` /
  `setLabelSendsHcRequestAndUnknownTerminalIsNil`，单跑大多过。验收=人为加负载下全量
  `swift test` 连跑多次稳定全绿；修根因（计时断言改事件驱动 / 真竞态修实现），不靠放宽超时。

- 2026-11-21 由 07 票 Standards 轴评审发现并立票（评审实录见 07 工单 Comments）。
  先于 07 存在的证据：对 f77da15 做 git archive 干净树跑同命令 3/3 崩。

- 2026-11-24 done（merge 626b1ac；提交 766182a + baa4298）。走 /diagnosing-bugs：
  **复现循环** = N 个 CPU 空转进程 + 全量 `swift test --skip-build` 连跑（脚本在会话 scratchpad，
  形态：`(while :; do :; done) &` × N → 循环跑并 grep `failed after|unexpected signal`）。
  基线 load 60–90 下全量 **6/10 红**（HcAgentSourceTests ×4 + 一次 signal 6）。
  每个根因都先做出确定性变红的复现，再修：
  1. **signal 13/6 崩溃族**：`PermissionHookEndpointTests.runProcess` 用不抛错的
     `FileHandle.write(_:)`，hook 脚本快速失败不读 stdin 就退出 → EPIPE；SIGPIPE 未忽略时
     signal 13，已被 HcConnection 置忽略时 ObjC 异常 signal 6。修：写端 `F_SETNOSIGPIPE` +
     `write(contentsOf:)` 吞 EPIPE；回归锁 = 1MB stdin 给 `sh -c 'exit 3'`（旧实现确定性 signal 13）。
     另 `startInstallsSigpipeIgnoreProcessWide` 把整进程置 SIG_DFL 的窗口会让并行测试写死管道
     直接被杀——改装空处理函数（删 ignoreSigpipe 时该测试仍确定性红，已变异验证）。
  2. **订阅竞态**（HcAgentSource ×4 / StateSince / AgentLiveness）：fake hc 按
     FAKE_FRAME_GAP_MS 计时吐帧，满载下抢在 `subscribe()`/Watch 连上之前广播 → 漏帧、干等
     10s 心跳判死、收到 `status(hc_connected=false)`。修：`FrameGate`（TestSupport），订阅就绪
     后测试显式放帧。gap=0 时旧写法确定性红。
  3. **setLabel 请求连接竞态**：`start()` 只保证事件连接，请求连接独立起，满载下 python 冷启动
     超 2s 请求期限 → "hc connection closed"。修：withSource 先等请求连接 hello 通（慢启动包装复现）。
  4. **产品缺陷（HerdrChatClient，用户拍板本票修）**——`stopStartServerRecoversAgentsAndChat`
     间歇红的根因，内存追踪实证：① `FirstEventGate.wait` 取消竞态——RPC 瞬间失败时取消先于
     continuation 安装，onCancel 扑空，任务组永久挂起，会话流不报错也不重开；② `openLoop`
     违背文档纪律 ③：拿到过快照后出错直接结束会话，只能靠 onReady 碰运气。修：闸门记
     cancelled；拿到过首事件后出错按 backoffMs 退避重开（首开失败照旧抛）。回归锁
     `FirstEventGateTests`、`chatStreamRetriesAcrossStopStartGap`（停启空窗 2.5s），旧实现均确定性红；
     修后该套件 40/40 绿（原约 1/10–1/18 红）。
  5. 同族「固定睡后正向断言」改等条件/就绪信号（HcClient/HcConnection/SessionResolver/
     PermissionApproval Watch 就绪）；负向断言（「之后不再发生」）保留固定窗口。
  **门禁**：修复后全量 load 29–120 下 **33/33 绿**（含 0 负载 3 轮）；第二个提交后未再跑全量
  门禁（用户叫停测试），只跑了受影响套件。评审：Standards/Spec 两轴（项目版 /code-review），
  发现项已修；第二个提交的产品改动未再过独立评审。
  **未解释/未修**：ticket 原记的 signal 5 + `Index out of range`（TranscriptReader 时代用例）
  在 40+ 轮里未复现，没有证据可下结论；`oversizedSnapshotPassesThrough` 的负载红另立票 10
  （A/B：新旧客户端同负载下 1/10 vs 4/10，原本就有，与本票改动无关）。
  **注意**：用户点名的 RecoveryDiscipline 停启间歇红修的是产品代码——iOS 会话流在 bridge
  停→启时原本可能永久死掉，现在会退避自愈（iOS 暂缓，未真机验）。
