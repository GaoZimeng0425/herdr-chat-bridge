# 03: 每条 Open 流私有推送游标，查询无副作用

**What to build:** 多台设备同时开着同一个会话时互不影响：一台打开会话或往上翻历史，另一台的实时消息一条不丢；Claude 快速输出时每条消息最终都是完整的最新内容；`/clear` 或 `/resume` 后所有开着的流自动切到新会话（spec「状态模型」）。proto 不变。

**Blocked by:** None (can start immediately)

**Status:** done

- [x] 去掉"每个终端一份、所有订阅者共享"的 transcript 读取器；打开会话的首页和 History 当场读文件、算完即弃，不改任何共享状态
- [x] 每条 Open 流自己持有推送游标（打开时取文件末尾），只读新增字节推给这一条流，流结束游标即销毁
- [x] 推送路径不在共享 actor 上挂起（消除 actor 重入导致的乱序）
- [x] sessionId 变化时，每条流各自推 reset，再推按自己 limit 截断的新快照
- [x] 回归测试 1（先红后绿）：两条 Open 流，往 jsonl 追加一行，在文件变化被处理前对其中一条发 History → 两条流都收到这条消息
- [x] 回归测试 3（先红后绿）：快速连续追加、更新同一条助手消息的多行 → 流上最终是最新完整内容，不出现未知 id 的 update
- [x] 测试走 spec 的唯一 seam；ChatHubTests、TranscriptReaderTests 这类内部测试迁到 seam 或删除；Normalize 的纯函数测试保留
- [x] 历史 History 行为（按消息 id 翻页）保持兼容，游标改造在 05
- [x] `swift test` 全绿；`zsh mac/build.sh` 部署后，手机上开会话、来回翻历史，新消息照常到达

## 实施记录（2026-11-23，merge 498d4d8）

- **删 `ChatHub`**（每终端一份共享 reader + listener 表）。新增 `TranscriptFollower.swift`：每条 Open 流
  一个私有游标——自己的 `TranscriptReader`、vnode 监听、轮询 ticker、`watchSession`，全部信号进同一条
  `AsyncStream`，由一个 Task 串行消费；事件经 `emit` **同步** `yield` 进这条流的 continuation，不经任何
  共享 actor（消除逐 listener `await` 时下一次 poll 插队造成的乱序/停在旧内容）。首页与推送起点出自同一次
  `readAll`（监听先于读建立，无缝）。流终止 → `onTermination` → follower.stop()。
- **`HcChatSource`** 不再持有每终端/每订阅状态，`init(hc:options: TranscriptOptions)`。History 当场
  `readTranscript` 算完即弃，**不必先 Open**；会话文件未落盘 → INVALID_ARGUMENT「会话未落盘」（原「会话
  未打开」语义随共享状态一起消失；客户端不依赖该文案）。按消息 id 翻页行为不变（游标改造在 05）。
- 截断重写：只推 reset + 按 limit 的新快照（旧实现会在 reset 后再把全量逐条 append 一遍，重复）。
- **测试**：`PrivateCursorTests`（seam）——回归 1（原子替换写绕开 vnode + 3s 轮询，History 抢先：旧实现两条流
  都收不到 append）、回归 3（3 条流 × 120 行同 message.id 快写：旧实现停在 68 段）先红后绿；原
  `ChatHubTests`/`TranscriptReaderTests` 的行为（半行缓存、迟到 tool_result→update、截断→reset+快照、
  另一台关流不影响本流）迁到 seam 后删除。swift test 173 全绿（131 服务端 + 42 客户端）。
- **真终端 e2e**（临时测试未提交）：对 working 中的真 Claude 终端开两条流 90s，A 流期间发 6 次 History，
  两条流收到的 13 个 append/update 序列完全一致。
- **真机**：mac/build.sh 部署后手机打开 working 会话，「加载更早」翻页 ×3 后回底部，新消息照常实时到达。
- **既有 flake（非本票）**：`RecoveryDisciplineTests.stopStartServerRecoversAgentsAndChat` 满载并行偶红，单跑 3/3 绿。
- **Live 测试环境限制**：`HC_LIVE=1 LiveChatTests` 在 worktree 下起真 claude 会卡信任弹窗（worktree 路径未信任），
  读路径用例前置 `ready` 失败——与本票无关；在主仓目录跑才有意义。
- 顺带发现既有 bug → 新票 13（pid 文件尾部残留垃圾致会话解析失败）。

