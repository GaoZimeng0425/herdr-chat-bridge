# 03: 每条 Open 流私有推送游标，查询无副作用

**What to build:** 多台设备同时开着同一个会话时互不影响：一台打开会话或往上翻历史，另一台的实时消息一条不丢；Claude 快速输出时每条消息最终都是完整的最新内容；`/clear` 或 `/resume` 后所有开着的流自动切到新会话（spec「状态模型」）。proto 不变。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] 去掉"每个终端一份、所有订阅者共享"的 transcript 读取器；打开会话的首页和 History 当场读文件、算完即弃，不改任何共享状态
- [ ] 每条 Open 流自己持有推送游标（打开时取文件末尾），只读新增字节推给这一条流，流结束游标即销毁
- [ ] 推送路径不在共享 actor 上挂起（消除 actor 重入导致的乱序）
- [ ] sessionId 变化时，每条流各自推 reset，再推按自己 limit 截断的新快照
- [ ] 回归测试 1（先红后绿）：两条 Open 流，往 jsonl 追加一行，在文件变化被处理前对其中一条发 History → 两条流都收到这条消息
- [ ] 回归测试 3（先红后绿）：快速连续追加、更新同一条助手消息的多行 → 流上最终是最新完整内容，不出现未知 id 的 update
- [ ] 测试走 spec 的唯一 seam；ChatHubTests、TranscriptReaderTests 这类内部测试迁到 seam 或删除；Normalize 的纯函数测试保留
- [ ] 历史 History 行为（按消息 id 翻页）保持兼容，游标改造在 05
- [ ] `swift test` 全绿；`zsh mac/build.sh` 部署后，手机上开会话、来回翻历史，新消息照常到达
