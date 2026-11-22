# 07: turn 耗时小签——纯客户端 ts 计算零协议改动

**What to build:** 每轮回复的耗时小字。数据实锤（2026-11-22）：Claude jsonl 与
ZCode DB 每条消息都有时间戳（协议 ChatMsg.ts 已下发），turn 耗时=该 turn 的 user
消息 ts → 同 turn 末条 assistant ts 差，**客户端可算，协议零改动**。会话总跨度
（首末消息差）含大量空闲等待，不做——只做 turn 级。进行中的「已工作 Xs」是 01 票
（composer 占位符），与本票互不重叠（01=进行中、07=已完成轮的历史标注）。

1. **计算**（纯函数进 chat 包带测试，displayBlocks 同居）：输入消息序列，按 user
   消息切 turn，turn 内末条 assistant ts - user ts = 耗时；ts 解析失败/缺失（本地
   占位气泡）安全跳过。计算挂 displayBlocks 输出侧（如 turnDuration 块尾标注）或
   ChatScreen 渲染层按 messageId 归组，实施定夺但要可测。
2. **UI**：turn 内**最后一个渲染块**尾部右下小字「⏱ 42s」（<60s 显示秒、≥60s 显示
   「1m 12s」自适应；<1s 不显示）；C.T3 弱化 11sp；流式 working 中不显示（光标
   已在）；历史首屏与加载更早都要生效。

**Blocked by:** 无（纯 Android，任何时刻可做；建议排 05 之后让块间距先统一）

**Status:** done（2026-11-22；小票两轴合并评审 CHANGES_NEEDED→P2+P3×3 返修后过。真机眼验：turn 尾「⏱ Ns」、working 中不显、排队场景半程值不露）

- [ ] 长回复 turn 尾见「⏱ Ns/Nm」小签、短回复(<1s)无
- [ ] 快照首屏 / 加载更早 / 增量追加三路径都生效
- [ ] 计算纯函数单测（正常 turn/空 ts/单 assistant 无 user 兜底）
- [ ] working 进行中不显示（回归：光标正常）
