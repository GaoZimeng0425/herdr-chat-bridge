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

**追加观测（2026-11-22，票 05 两轮评审亲跑全量）：**

- 票 05 轮：Standards 轴 5+ 轮全量绿中撞 `ChatHubTests.truncatedFilePushesReset`
  （ChatHubTests.swift:144）全量并行下 1/5 间歇败、隔离 6 连绿——模式与 SIGPIPE 主诉
  同族（全量并行才现、隔离即绿），但崩点不在假子进程 spawn 窗口，属另一处并发脆点，
  归并本票诊断范围。
- Spec 轴另见 worktree `watchStreamBehaviourAcrossServerRestart` 1/8 间歇（同样
  隔离绿）；主仓 `truncatedFilePushesReset` 1/6 复现（与 Standards 轴互证，非本票
  diff 引入）。
- 两轴多轮亲跑全程未见 signal 13 本体——SIGPIPE 触发窗口可能随 suite 数变化漂移，
  紧 loop 复现时以「任何全量并行间歇红」为准入，别只盯 signal 13。

- 复检轮再添一处：`HcClientTests.swift:134` 间歇 1 次（隔离 5 连绿，模块在票 05 diff 外）
  ——三处观测（ChatHubTests:144 / HcClientTests:134 / watchStreamBehaviourAcrossServerRestart）
  同族模式：全量并行才现、隔离恒绿、非票内引入。

**复现/诊断路径（/diagnosing-bugs 匝道）：**

- [ ] tight loop：`for i in $(seq 1 20); do swift test || break; done` 跑到红，记下败的 suite 组合
- [ ] 二分 suite 组合定位最小并发对（怀疑 HcConnectionTests × ZcodeWriterTests）
- [ ] 定位后修法候选：测试侧串行化 spawn 类 suite（.serialized）/ Process 管道
      SIG_IGN（`signal(SIGPIPE, SIG_IGN)` 全局置一次）/ 换掉 readabilityHandler
      用 `readDataToEndOfFile` + Task
- [ ] 修完连跑 20 次全绿收口

**Blocked by:** 无（票 04 已合并与否不依赖本票）
