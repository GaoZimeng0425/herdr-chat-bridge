# 09: 测试基建——HerdrBridgeKitTests 旧 target 间歇崩溃（signal 13/5）

**What to investigate:** 全量 `swift test` 时旧 target `HerdrBridgeKitTests` 间歇性崩
（`swiftpm-testing-helper exited with unexpected signal code 13`，另见 signal 5 与
`Fatal error: Index out of range` 于 TranscriptReader 时代用例）。07 票两轴评审期间
实测：worktree 3 跑 1 绿 2 挂；**父提交 f77da15（本票之前）3/3 复现**——先于 07 票
存在，非本票引入；干净 HEAD 树提取同样复现。两 target 并行时更易触发，单跑较稳。

影响：合并门禁不可靠（全量回归要看运气）；HerdrChatClientTests（新 target）所有
运行中稳定全绿，不受波及。

**Blocked by:** 无

**Status:** needs-triage

- [ ] 定位崩溃源（swiftpm-testing-helper 层面？某用例的并发竞态？双 target 并行资源）
- [ ] 复现率量化（连续 N 跑的崩溃分布）
- [ ] 修复或在 CI/本地门禁上给出稳定策略（如 --no-parallel 或串行 target）

## Comments

- 2026-11-21 由 07 票 Standards 轴评审发现并立票（评审实录见 07 工单 Comments）。
  先于 07 存在的证据：对 f77da15 做 git archive 干净树跑同命令 3/3 崩。
