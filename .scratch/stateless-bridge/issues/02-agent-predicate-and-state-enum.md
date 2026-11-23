# 02: 预重构：agent 判定收一处，状态入口解析成枚举，已结束终端移出列表

**What to build:** 已结束的终端从手机的 Inbox 和空间统计里一致地消失。顺带把"这个终端算不算 agent"收成单点定义，把 hc 的状态字符串在入口一次解析成枚举，为后续票铺路（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** done

- [x] "是 agent" = status 上报过、状态可识别、终端仍 live：只在终端模型上定义一次，快照、增量、空间统计、会话打开、写路径的权限检查全部引用它（审计时散在 6 处）
- [x] hc `status.state` 和终端 `state` 在 hc 数据入口解析成枚举，内部不再传字符串；未知值有明确的归类，不崩
- [x] 终端变为非 live 时 Watch 流推 `gone`；快照里也不再出现它
- [x] 测试走 spec 规定的 seam（fake hc + loopback gRPC）：fake hc 推一个终端结束事件 → Watch 流收到 gone，之后的快照里没有它；空间统计口径与列表一致
- [x] 修正或删除钉住"结束后仍推 updated"旧行为的测试
- [x] `swift test` 全绿；`zsh mac/build.sh` 构建通过

## 实施记录（2026-11-23，merge 222bae2）

- `HcModels.swift`：`HcAgentState`（idle/working/done/blocked/error/unknown(raw)）与 `HcTerminalState`（live/finished/unknown(raw)）在 hc 入口解析；不提供字符串字面量构造，内部无法再拿字符串比状态。未知 agent 状态 = 不可识别；未知终端生命周期 = 非 live。
- `HcTerminal.isAgent`（live ∧ status 可识别）是唯一定义，引用点：快照 `agentsList`、增量 updated/gone 分流、`toSpaces` 的 agent 数与 hottest、`HcChatSource.open`、写路径 `forwardToHc`、`setLabel`、mac 菜单栏 agent 计数。
- 终端 finished → 空间聚合变化先推整表 snapshot（已不含它），随后推 `gone`。
- 测试：`AgentLivenessTests`（fake hc + loopback gRPC）先红后绿——finished → gone、新 Watch 快照不含、空间计数与列表同口径、send/open 对已结束和未知状态的终端返回 FAILED_PRECONDITION。`HcAgentSourceTests` 里认定"finished 后仍 updated"的注释已删。
- 门禁：`swift test` 全量 135+42 绿；`zsh mac/build.sh` 构建 + 部署成功。
- **既有 flake（不是本票引入）**：机器高负载（load 约 90，多个 tab 并行编译）时，`HcClientTests.hcStateGoesUpDownUp` / `subprocessDeathRestartsWithBackoff`、`RecoveryDisciplineTests.oversizedSnapshotPassesThrough`、`LiveAppTests.stopStartServerRecoversAgentsAndChat`、`HcAgentSourceTests.setLabelSendsHcRequestAndUnknownTerminalIsNil` 会间歇红，单独重跑全绿；07 号 tab 确认它们在 main 上同样会红。
- 评审：用户要求本 tab 不开子 agent，项目版 /code-review 的两轴在会话内依次过。Standards 轴：去掉枚举的 `ExpressibleByStringLiteral`（它会让字符串字面量绕过枚举）。Spec 轴：验收项全覆盖，无范围外改动。
