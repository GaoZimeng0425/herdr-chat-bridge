# 04: Claude 重启和会话文件未落盘的跟随

**What to build:** 在电脑上重启某个终端里的 Claude 之后，已经开着这个终端的设备自动清空并显示新会话；Claude 刚起、还没说过话时打开会话，它一开口消息就出现，不用退出重进（spec「状态模型」最后两条）。

**Blocked by:** 03

**Status:** done

- [x] 终端的 foreground.pid 变化时，该终端每条开着的 Open 流推 reset 和新快照，推送游标指向新会话文件；与 sessionId 变化走同一条路
- [x] 会话文件不存在时 Open 返回空快照，流保持打开；文件出现后开始推送 append
- [x] 回归测试 2（先红后绿）：一条流开着 → 改终端 pid（新 pid 文件指向新会话）→ 另一台设备 Open → 第一条流收到 reset 加新快照
- [x] 回归测试 4（先红后绿）：会话文件不存在时 Open → 创建文件并写一行 → 流上收到 append
- [x] `swift test` 全绿

## 实施记录（2026-11-23，merge 651c89a）

- **Open 流跟随终端而非固定 pid**：`TranscriptFollower.start` 收 `initial` 与 `locate`
  （`hc.get(terminal).foreground.pid → resolveSession`，每次现查），`watchSession` 改为只收 locate
  闭包（pid 版无调用方已删），去重 key 加入 pid。pid 变化（Claude 重启）与 sessionId 变化（/clear、/resume）
  都经 `Attachment.follow()`：显示着旧会话内容 → reset + 按本流 limit 截断的新快照；pid 文件暂缺（Claude
  退出到 shell 的间隙，foreground 指向 zsh）忽略不误 reset。
- **未落盘**：Open 不再走「无 follower 的死流」分支，reader 为空照常跟随；文件出现后当前内容逐条 append。
  真实重启序列 = Claude 先写 `sessions/<pid>.json`、首句话才写 jsonl → 流上 reset + 空快照，之后 append。
- **测试**：`FollowRestartTests`（seam）——回归 2（fake hc 新开关 `FAKE_FRAMES_WAIT_FILE` 按时机推
  foreground 事件，另一台 Open 拿到新会话快照后，第一条流应收到 reset + snapshot[新会话]）、回归 4，
  旧实现下均红（流上无后续事件）、改后绿。worktree 全量 175（133+42）连续两次全绿。
- **既有 flake（非本票）**：`RecoveryDisciplineTests.stopStartServerRecoversAgentsAndChat`（客户端假源，
  单套约 2/5 红）、`HcClientTests.hcStateGoesUpDownUp`（满载偶红，单跑 3/3 绿）。
- 未做真机 / 真终端验收（工单验收标准只要求 swift test）；尚未 `mac/build.sh` 部署。
