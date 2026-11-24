# 08: BridgeRuntime 组合根与同步边界盒子收编

**What to build:** 让组合与生命周期有单一归属，减少手工维护的 drop 闭包与 `@unchecked Sendable` 盒子。
spec 结论 P3-8。

- `BridgeRuntime.swift:55-147` 的 `start()` 串起 hc / approvals / agents / chat / server / hookEndpoint
  与 3 个 drop 闭包、versionBox；`:158-169` 手工逆序 teardown。抽出明确的生命周期对象（或 builder），
  `start()` 只负责编排，失败回滚由该对象统一负责。
- 收编同步边界盒子：`VersionBox`（`:263-283`）、`RecoveryFlag`（`BridgeClientService.swift:427-439`）、
  `FirstEventGate`（`:443-490`）。先逐个判断能否改成 actor 隔离 / `withCheckedContinuation` 结构化写法；
  不能的保留但集中到一处并写清为何必须 `@unchecked Sendable`。

**证据：** 同一个"同步闭包读不到 actor 状态"的问题在服务端与客户端各催生一个锁盒子。

**验收标准：**
- [ ] `start()` 中直接持有的组件引用数下降，teardown 由单一对象负责
- [ ] `@unchecked Sendable` 盒子数量下降或每个都有"为何不能 actor 化"的注释
- [ ] 菜单「停止→启动」连续 20 次无端口残留 / 无 hc 子进程泄漏（自动化测试或 ad-hoc 脚本）
- [ ] `swift test` 全绿

**Blocked by:** 无

**Status:** needs-triage
