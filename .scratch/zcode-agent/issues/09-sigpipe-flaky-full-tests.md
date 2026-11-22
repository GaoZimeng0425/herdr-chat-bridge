# 09: 全量测试间歇 signal 13（SIGPIPE）杀 swiftpm-testing-helper

**What:** `swift test` 全量并行混跑时，偶发 `unexpected signal code 13`（SIGPIPE）
直接杀死测试 runner（swiftpm-testing-helper），整跑假红。票 04 复检期间实测：
9 跑 6 绿 3 败；**基线对照（票 04 之前的 68712b3）5 跑 2 败同款**——预存问题，
非票 04 引入；票 04 新增的 3 个 spawn 测试理论上放大触发窗口。

**已知事实（票 04 复检轮实测）：**

- `ZcodeWriterTests` ×6、`HcConnectionTests` ×6 各自隔离全绿；崩溃只在全量并行
  混跑时出现，崩点都在 hc 假子进程（python fake_hc.py）与 zcode 假 CLI（python
  fake_zcode_cli.py）并行 spawn 的窗口。
- 归属猜测：Swift Testing 并行 × Foundation Process/管道（readabilityHandler +
  Pipe）并发交互；SIGPIPE 来自某处对已关管道端的写（Foundation 默认不忽略
  SIGPIPE 的话子进程退出竞态可触发）。

**Status:** done（2026-11-23，merge fd68ccd；两轴 APPROVED @9dba5a8+63c036c，Standards 首轮 CHANGES_NEEDED→返修复核过。/diagnosing-bugs 全程：tight loop + suite 二分 + 突变探针）

**收官结论——四个根因（修前 15 跑 10 红 → 终验 plain swift test 20/20 绿，全链 130+ 轮零复发）：**

1. **signal 13（主诉，8/10 红）**：`HcConnection.writeLine` 写已死子进程 stdin——Darwin `write(2)` 先投 SIGPIPE（默认=杀本进程）再谈 errno，代码里的 `catch(EPIPE)` 是死代码；修=`launch` 幂等 `signal(SIGPIPE, SIG_IGN)`（票面候选 2，落在 kit 生产源码——**生产同病**：hc 死亡+并发写会杀整个 bridge app）。最小并发对=HcClientTests×HcConnectionTests（1/12），红率随 spawn 并发升高（halfA 8/15）。
2. **Whois.runProcess 挂死（诊断期新发现）**：`waitUntilExit` 退出通知路径满载丢通知（sample 栈钉住，1.5h 挂死）；修=terminationHandler 形（run 前挂回调，退出时读 EOF 必然立刻返回）。无确定性回归缝（需 Foundation 丢通知才触发），看门狗 loop 零挂死代验。
3. **固定睡断言族（ChatHub:144/HcClient:134/155）**：满载下协作线程池饿死 vnode/轮询任务数百 ms（同族先例=FileHandle.bytes 饿死注记），事件会到只是晚到；修=`TestSupport.awaitUntil` 等条件（5s 上限）替换固定睡，并收编既有同义 `pollUntil`。appendedLines 的中间 sleep 语义承重保留。
4. **ZombieFacts/Recovery serverIsStopped（1/20）**：同端口重启旧 listener 释放滞后（graceful shutdown 异步）+ serve Task 调度滞后——bind 一次失败 serve 即死，listeningAddress 空转重试无效；修=BridgeServer.start 有界整体重建（5×~1s），生产菜单「停止→启动」同吃健壮性。

- [x] tight loop：全量 15 跑 10 红（分布：signal13 8/10 + gRPC/断言族 2/10）
- [x] 二分 suite：halfA/halfB → A1/A2 → 对——最小对 HcClient×HcConnection（票面怀疑对 ZcodeWriter×HcConnection 40 连绿排除）
- [x] 修法：候选 2 SIG_IGN 落 kit + 三个诊断期新根因各自修
- [x] 修完连跑 20 次全绿收口（第五轮终验 20/20；期间各轮验证累计 130+）

> 回归锁：`startInstallsSigpipeIgnoreProcessWide`（信号处置断言，突变验证禁用修复→红）；评审记录的两条不阻塞残留：测试内 SIG_DFL→IGN 毫秒窗理论可与并行 suite 的 kill→finish 写窗叠加（极低概率，复发则该 suite .serialized）、start 重试内 try? 吞取消（cancel 调用方跑满 ~6s 才抛）。

**Blocked by:** 无（票 04 已合并与否不依赖本票）
