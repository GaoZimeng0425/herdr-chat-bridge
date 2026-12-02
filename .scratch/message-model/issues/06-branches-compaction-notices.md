# 06: 分支、压缩与提示行

**What to build:** 新路下：改写或回退过的会话重开后只显示当前分支；并行工具的结果一个不丢；上下文压缩后出现一行「已压缩上下文」，压缩前后的内容接得上（手动 `/compact` 实时出现；自动压缩重开才出现——01 实测 Mods 侧没有自动压缩的信号，2026-12-02 用户确认接受，不为此在一轮结束时补读文件）；被打断、API 出错时有一行提示。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 05

**Touches:** 投影层（当前分支、兄弟行补回、压缩衔接）；bridge 在压缩发生时补读会话文件尾部；手机新增提示行（已压缩上下文、打断、API 出错）

**Status:** ready-for-agent

- [ ] 当前分支：从最新叶子顺 `parentUuid` 往上走，补回挂在链上节点下的兄弟行，被放弃的分支不进结果；顺序仍是文件先后，时间戳不参与
- [ ] 压缩边界经 `logicalParentUuid` 接上压缩前的内容，显示一行「已压缩上下文」
- [ ] 手动压缩：command 门送来 `<command-name>/compact</command-name>` 那一行时（压缩已完成，时刻与边界行相差约 20 毫秒；文件可能晚写），bridge 等文件写出后去尾部补读 Mods 看不到的行（边界、摘要、附件）
- [ ] 自动压缩：没有实时信号（01 实测：七个门上无事件，`session.compact` 被越过不能订，`session.measure` 不可靠），提示行重开时出现；实时一侧照常接后续的行
- [ ] 夹具形状照 01 实测：自动压缩时这一轮的用户行排在边界行**之前**、经 `logicalParentUuid` 接上；手动压缩的边界带 `compactMetadata.preservedSegment`，摘要行 `isCompactSummary`，之后是命令两行与 `Compacted` 回显
- [ ] 打断、API 出错显示一行提示
- [ ] 截图基线：三种提示行
- [ ] 主缝测试用真实形状夹具覆盖：改写分支、并行工具结果、压缩、打断；全量测试全绿
