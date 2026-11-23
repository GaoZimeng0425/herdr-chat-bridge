# 06: 计时从 jsonl 推导

**What to build:** 列表和会话里的"空闲了多久""已工作多久"可信，bridge 重启后不归零、不跳变；服务端不再存计时锚点（spec「列表与连接」，用户拍板）。

**Blocked by:** 02, 03

**Status:** done（merge a6f39d5；真机眼验待部署窗口，协调者放行后做）

- [x] state_since 按状态从会话文件推导：working 取当前轮最后一条用户输入的时间戳；idle、done 取最后一条记录的时间戳；blocked 先取最后一条记录（10 落地后改为挂起审批的产生时刻，在 10 的验收里更新）
- [x] 会话文件不存在时为 0，客户端不显示计时（确认两端已按 0 处理，否则补上）
- [x] 删除服务端的锚点表及其测试；proto 里 state_since 的注释改为新语义
- [x] 测试走 seam：写入带时间戳的 jsonl，Watch 快照里的 state_since 等于推导值；重建服务端后值不变
- [x] swift test 全绿

## 实施记录（2026-11-23）

- `StateSince.swift`：`deriveStateSince(pid:state:claudeDir:)`，从文件尾倒序按 64KB 块读，半行跨块拼接，
  命中即停；working 用 `userInputText`（与 normalize 的 user 气泡同一口径：type=user、非 sidechain、
  字符串 content 剥系统标签后非空，tool_result 不算），其余状态取首个带可解析 timestamp 的完整记录。
- `HcAgentSource` 删 `anchors`/`now`/`workingSinceFallback`，改注入 `claudeDir`（nil=~/.claude）；
  删 `lastRecordTs` 及其两条测试和锚点两条测试；`toAgent` 的 `stateSince` 改必传，去掉 status_ms 回退。
- 0 的两端处理已确认、无需改：Android `relTime`/`workingElapsed` 对 ≤0 返回空/不显示；iOS 不显示计时，
  `InboxGrouping` 仅按值排序（0 沉底）。
- 测试：`StateSinceTests` 5 条，打在 AgentSource seam（Watch 直接转发 `snapshot()`/`subscribe()`，
  故等价于 Watch 快照值）：idle 末条记录、working 本轮用户输入、无会话文件/无时间戳为 0、跨块+末尾半行、
  重建 source 值不变 + working→idle 的 `updated` 换值。跨块用例做过变异检查（只读末块 → 变红）。
- 门禁：`swift test` 180 全绿（rebase 13 后）；mac app `xcodebuild` 编译通过（按协调者要求未跑 build.sh 部署）。
- `/code-review` 两轴（协调者要求不开子 agent，故本会话内逐轴审）：Standards 修了两处注释错位/残留；
  Spec 无缺口。已知取舍：每次出 Agent 视图都现读文件（与 hasTranscript 同量级的本机 I/O）；
  长轮次 working 最坏要倒读到本轮输入处。
- 时序 flake：本票各轮全量 swift test 均未复现 HcClientTests 等既有 flake。
