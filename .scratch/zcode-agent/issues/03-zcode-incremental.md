# 03: Zcode 增量——sequence 游标轮询与订阅推送

**What to build:** 手机上开着的 ZCode 会话，新消息和状态变化实时长出（追加式，不重开不重拉）；agent 状态变化（idle→working→done 等）实时反映到列表。全程只读，不打扰 Desktop 正在驱动同一会话（US 3 的读侧、US 8、US 10 的基础）。

实现要点：

- `part.sequence` 自增列（带自动触发器，侦察已确认）做增量游标：记住已见 max(sequence)，轮询取新增；消息/部件按既有 normalize 合并语义归并（多 part 组装一条消息，对齐 Claude 侧 transcript 的合并做法）。
- 轮询节流（秒级足矣，ZCode 不是字符级流式；块级粒度见写路径）；游标持久化随订阅生命周期，重开从快照+增量无缝接续（US 10 断线重连语义）。
- 半行/坏行容错照 transcriptReader 先例：未知类型跳过不报错。
- 大库纪律：3.4GB 库上轮询必须是索引命中的窄查询（sequence 列有触发器维护），全表扫不可接受。

**Blocked by:** 02（读路径快照与挂点）

**Status:** ready-for-agent

- [ ] fixture 增量测试：追加 message/part 行 → 订阅端恰好收到新增内容的追加帧；坏 JSON 行跳过不炸
- [ ] 状态变化推送：fixture 里 presence/permission 变化 → 列表状态分组实时更新
- [ ] 真机链路：Desktop 侧驱动一个自建 ZCode 会话，手机端围观看到内容/状态实时长出（配合 04 的围观验收可同场做，但本票在写路径前就该能用 Desktop 自己的会话验证）
- [ ] 量化检查：3.4GB 真库上轮询空转的 CPU/IO 开销有量级结论（记录进验收），Desktop 写入高峰不误报不丢帧

## 实现记录（2026-11-21，worktree herdr-zcode-incr）

**票面假设纠偏**：`sequence` 列无索引（自动触发器只维护值）——任何 `ORDER BY sequence` / `WHERE session_id` 都是全表扫（实测 2.9s）。全部增量原语改 **rowid 驱动**（隐式 rowid 索引）：`WHERE rowid > cursor` 范围窄查 + `rowid IN (...)` 主键复读，rowid ≈ 自增 sequence 序（FK 保证 message 先于其 part 插入）。

**INSERT 走游标、UPDATE 走盯梢**（UPDATE 不换 rowid）：
- 新消息/新部件：message/part 双 rowid 游标，撞 limit 推进到实际取到的末行余量下拍续
- finish 落笔（在途→收尾）：signals 维护每会话尾行 rowid，逐拍 O(1) 复读（presence 会话通常个位数）
- 工具结果回填（running→completed）：Chat 订阅把 running 的 part rowid 登记 `watchParts`（多订阅共享 owner 集合），落定注销；快照窗口内未回填的也登记
- presence 表每拍全读（≤10 行，增删都可见）；session 表每拍重读（含 lastOutcome 更新）

**架构**：`ZcodePoller` actor 独立持有游标与盯梢集合，Agent/Chat 源各挂监听；首个监听者注册起拍（自转循环首拍前先睡一个 interval——不与 open() 的手动基线拍赛跑）、最后一个注销停拍并重置游标。Agent 源 diff 出 updated/gone、空间聚合变化推 snapshot（MultiAgentSource 重合并）；Chat 源按订阅缓存 append/update（空/坏 JSON 消息暂不发、后续 part 到齐再 append）。轮询失败节流 log（首拍+每 50 拍）。

**验收**：
- ✅ fixture 增量 7 用例：批次产出/静默空批/finish 转移/watched 回填/坏 JSON 不炸/agent updated+gone/chat append+update+工具回填/跨会话隔离
- ✅ 状态变化推送：presence 与 finish 维度均有（fixture 覆盖；真机链路随部署后自然验证）
- ✅ 真库量化（ZCODE_LIVE）：**空转 4.1ms/拍**（2s 周期 ≈0.2% 预算）、基线拍 38ms；本会话自身写库高峰无丢帧（批次持续非空且游标推进）
- 真机围观验证：随部署做（协议零改动，手机端流式事件路径已就绪）

**踩坑**：①fixture 的 UPDATE 拼串把 finish 键名写两遍（`"finish":"finish":"stop"`）→ json_extract 整拍 malformed JSON——症状是「第一拍基线、第二拍才炸」，排查时先怀疑了轮询竞态（顺带修了两个真竞态：循环首拍前加睡、盯梢登记改同步 await）；②perl 批量补 rowid 参数只打中一处构造器，partsAfter 漏传导致工具盯梢静默失效——批量编辑后要 grep 验收每个目标。
