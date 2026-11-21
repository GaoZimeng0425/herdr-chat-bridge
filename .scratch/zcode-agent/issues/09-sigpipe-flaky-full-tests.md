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

**Status:** needs-triage

**复现/诊断路径（/diagnosing-bugs 匝道）：**

- [ ] tight loop：`for i in $(seq 1 20); do swift test || break; done` 跑到红，记下败的 suite 组合
- [ ] 二分 suite 组合定位最小并发对（怀疑 HcConnectionTests × ZcodeWriterTests）
- [ ] 定位后修法候选：测试侧串行化 spawn 类 suite（.serialized）/ Process 管道
      SIG_IGN（`signal(SIGPIPE, SIG_IGN)` 全局置一次）/ 换掉 readabilityHandler
      用 `readDataToEndOfFile` + Task
- [ ] 修完连跑 20 次全绿收口

**Blocked by:** 无（票 04 已合并与否不依赖本票）
