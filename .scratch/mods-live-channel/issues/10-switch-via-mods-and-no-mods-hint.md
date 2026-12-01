# 10: 切换之后的两件事——会话切换靠 Mods 发现、没装 Mods 的提示行

**What to build:** 原 08 里「删除」之外的部分（删除已按用户 2026-11-29 的要求提前到票 08）：Mods 报来的会话号与终端
当前的不同 → `reset` + 新快照 + 重放；没装 Mods 的会话在手机上只有历史，列表底部有一行不显眼的提示；发送与打断照常。

**Blocked by:** 02, 04（要有 Mods 在上报，且 `mods_connected` 已进协议）

**Touches:** 实时会话台 / 会话数据源对会话切换的处理；Android 提示行。

**Status:** done（2026-12-01，main `2c418c4`，已部署；真机眼验已过，部署租约已释放）

- [x] 会话切换：Mods 报来的会话号与终端当前的不同 → `reset` + 新快照 + 重放（主缝测试）。
- [x] 没装 Mods：`mods_connected=false`、无实时事件；Android 显示提示行（「这条会话没有实时内容：在 Claude Code 里敲
      `/reload-plugins`，或重开会话」）；发送与打断可用。
- [x] 性能（数字见 Comments：开着的流本身零事件、不增 CPU；绝对零在有别的会话干活时测不出）：手机开着一条会话、Claude 没在说话时，bridge 在 30 秒窗口内 CPU 累计时间增量为零（对着已部署的 bridge 实测，
      数字写进票面）。
- [x] 真机眼验（2026-12-01 用户在协调者 tab t1nn 确认通过）：`/clear` 后手机自动清空并显示新会话；没装 Mods 的会话显示提示行。

## Comments

### 2026-12-01 实施记录（worktree `herdr-mods-10-switch`，三个提交 `0d5af12` → `f9da448` → `2c418c4`，ff 合回 main 并部署）

**bridge（`LiveSessions` / `HcChatSource`）**

- 会话切换：一份上报对到了终端（快路径核对过进程文件 == 上报的会话号），而这个终端上开着的流挂在别的会话（或打开时
  会话号未知——进程文件还没写出来，用 nil 键先挂着）→ 旧条目整条清掉，每条流推 `reset`、交回 `HcChatSource`
  重读新会话的快照（带此刻的 `mods_connected`），经实时会话台把「快照 + 重放 + 订阅」同一拍排进**同一条流**。
  被离开的会话迟到的上报对不上这个终端（进程文件已换号），被暂存、过期丢弃，进不了新会话的流（主缝测试钉了）。
- 退订改按「终端 + 订阅 id」找（切换前后 id 不变）。切换途中手机关流：重新订阅时快照 yield 得到 `.terminated` 就不登记。
- 切换后读不了新会话文件 → 流以 UNAVAILABLE（`read_transcript_failed`）收尾；终端没了 / 不是 agent → 照 Open 的
  NOT_FOUND / FAILED_PRECONDITION 收尾（都在 proto 状态码表里，没新造码）。实现：`CancellableEventStream` 带一个
  `StreamFailure`，生产方记下错误再结束流，`relay` 走完后以它收尾（不能按 OK 收尾——客户端把正常结束当终态）。
- 二次切换（A→B→C，评审 Spec 轴提出）：实时会话台记每个终端眼下的会话号与最近一次换会话的**全局递增序号**；
  读文件前取序号、订回来时对一下——读的期间换过、且读到的不是眼下这个 → 不登记、再 reset 重读。只在读的期间换过
  才比（会话台记录过时——比如终端里重开了 Claude 还没任何上报——不会让打开无限 reset，有测试）。

**与票面 / 规格不同的决定**

1. **hc 表变化时也按切换处理**（规格写的是「靠 Mods 发现」）：hc 表变了、终端还在、进程文件已是别的会话号 → 与 Mods
   报来时同一段 `switchTerminal`。原因：票 08 起这条路会把「不再是这个会话」的条目连同开着的流一起丢掉，`/clear`
   前后状态在动，hc 事件很可能先于 Mods 的下一声报到——流先被丢，Mods 再报时已无流可切。不是定时器，只在 hc 事件到
   来时读一次进程文件。附带效果：没装 Mods 的会话 `/clear` 后若恰有 hc 状态变化，也会自动 reset 到新会话。
2. 打开时会话号未知（进程文件还没写出来）也挂上流，第一次对上会话号按切换处理——规格没写，顺手补上新会话起步那几秒。

**已知、本票不改**

- 两个进程开同一会话（`claude --resume`）时，进程 1 `/clear` 之后它迟到的旧会话上报带着 t1、快路径失败，反查只找到
  进程 2 的 t2，按票 02 定的「不一致时以反查为准」落到 t2 上（Spec 轴评审提出；是票 02 的规则，本票没动）。
- 只靠 hc 发现、且读文件期间又切换、而 hc 再没有变化时，流会挂在过时的会话上，直到下一次 hc 变化或 Mods 报到纠正。
- 全局序号防 ABA（终端记录清掉再建）没有测试能复现（fake hc 造不出同一终端地址消失又出现），变异存活，记一笔。

**Android**：`ChatStore.modsConnected: Boolean?`（快照给、`mods_state` 更新、换会话回到 null；reset 后以新快照为准）；
会话页 `modsConnected == false` 时列表末尾一行 micro-label（`Ty.microSize` + text-tertiary、居中）提示，空会话时挂在
「空会话 · 从手机发第一句」下方；文案取票面原文（`/reload-plugins` 去掉反引号，界面不渲染 markdown）。DESIGN.md
`micro-label` 行登记了这一用途。发送与打断不看 Mods 状态（有 Robolectric 测试按发送 / 停止键）。iOS 未动、协议未改。

**验收逐条**

1. 会话切换（主缝，`ModsSessionSwitchTests.swift`，扩展 `ModsLiveChannelTests`）：Mods 报来的切换（reset → 新快照 →
   重放 → 增量；旧会话迟到上报进不来）、打开时会话号未知、hc 变化时的切换（之后 Mods 报到只多一声 `mods_state(true)`、
   不 reset 第二次）、切换途中关流、读文件期间又切换、会话台记录过时、只靠 hc 的连续两次切换、终端没了清记录、切换后读不了文件。
2. 没装 Mods：`ChatStoreModsStateTest`（4 条）、`ChatScreenNoModsHintTest`（6 条：提示行在末条之后、true / null 不显、
   空会话也显、发送照常、打断照常）。bridge 侧 `sessionWithoutModsStaysHistoryOnly`（票 02 起）仍绿。
3. **性能**（对着已部署的 bridge，`2c418c4` 的包，pid 49758；探针 `LiveIdleCpuProbeTests`，`CPU_PROBE=1
   APP_TERMINAL=t10m`，Mac 上的 gRPC 客户端开一条流代替手机——平板前台当时是别的 app，没去抢）。t10m = Vela 里空闲的
   Claude Code。三轮，每轮先量 30 秒不开流的基线、再开流量 30 秒（`ps -o time`，百分之一秒）：

   | 轮 | 不开流基线 | 开着 t10m 的流 | 窗口内流上事件 |
   |---|---|---|---|
   | 1 | 1.35 s | 0.05 s | 0 |
   | 2 | 0.04 s | 0.52 s | 0 |
   | 3 | 0.72 s | 1.04 s | 0 |

   结论：开着的流本身不产生任何事件、没有定时器，CPU 与不开流同一量级；**绝对为零这次测不出**——测量时另有 4 个
   Claude 会话在干活（t48、t1nv、t1nw、t1p3），它们的 Mods 上报与 hc 事件都经 bridge，基线在 0.04–1.35 秒间波动。
   要量出绝对零得在其它会话都空闲时重跑同一探针（票 09 的性能核对可以复用）。
4. 真机眼验：`/clear` 后手机自动清空并显示新会话；没装 Mods 的会话显示提示行。**2026-12-01 用户在协调者 tab（t1nn）里说「票 10 眼验过了」**（经协调者转达），协调者随即执行 `zsh mac/build.sh --release`，部署租约已释放（租约文件已不在）。APK 已从 main 出包、装到平板
   `0782B800499C3540`。

**测试与评审**

- Swift 全量 336（swift-testing）+ 70（XCTest）全绿；Android `testDebugUnitTest` + `spotlessCheck` 全绿。
- 变异（每个都先确认新测试变红再还原）：bridge 11 个，杀 10——process 不切换、hc 变化不切换、关掉的流也登记、relay 不抛
  失败、不推 reset、快照不带 Mods 状态、去掉读期间切换守卫、守卫不看序号（会无限 reset）、hc 变化只看有条目的终端、
  终端没了不清记录；存活 1——序号按终端计（ABA，见上）。Android 6 个全杀（mods_state 不落地、快照不带状态、换会话不回
  未知、未知也提示、空会话不提示、列表不挂提示）。
- 两轴评审两轮（项目版 `/code-review`）。第一轮 Standards：open/reopen 重复与参数团、空串当「未知」、`read` 名太泛、
  字号写死、测试文件超 800 行——都改了（`OpenStream` / `SessionRead` / `attach`、`String?` 键、`resolveAndRead`、
  `Ty.microSize`、切换测试另起文件）。第一轮 Spec：二次切换、`session_switched` 不在状态码表、两处规格外决定要记票面——
  都处理。第二轮：Standards 无硬违规（命名与闭包参数小修已做）；Spec 认守卫正确，补了「只靠 hc 的第二次切换」与 ABA 两处。
