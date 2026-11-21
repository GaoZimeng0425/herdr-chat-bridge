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
