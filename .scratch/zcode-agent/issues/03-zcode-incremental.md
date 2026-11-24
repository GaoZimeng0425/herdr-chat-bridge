# 03: Zcode 增量——sequence 游标轮询与订阅推送

**What to build:** 手机上开着的 ZCode 会话，新消息和状态变化实时长出（追加式，不重开不重拉）；agent 状态变化（idle→working→done 等）实时反映到列表。全程只读，不打扰 Desktop 正在驱动同一会话（US 3 的读侧、US 8、US 10 的基础）。

实现要点：

- `part.sequence` 自增列（带自动触发器，侦察已确认）做增量游标：记住已见 max(sequence)，轮询取新增；消息/部件按既有 normalize 合并语义归并（多 part 组装一条消息，对齐 Claude 侧 transcript 的合并做法）。
- 轮询节流（秒级足矣，ZCode 不是字符级流式；块级粒度见写路径）；游标持久化随订阅生命周期，重开从快照+增量无缝接续（US 10 断线重连语义）。
- 半行/坏行容错照 transcriptReader 先例：未知类型跳过不报错。
- 大库纪律：3.4GB 库上轮询必须是索引命中的窄查询（sequence 列有触发器维护），全表扫不可接受。

**Blocked by:** 02（读路径快照与挂点）

**Status:** done（2026-11-22，两轴评审 APPROVED @7f092ff）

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

## 两轴评审记录（2026-11-22）

- **第一轮（1b9924d）**：CHANGES_NEEDED——P1×1（open 作 poller 首个监听者时快照↔基线拍之间插入行永久丢失，探针复现）+ P2×3（watchParts 无 watchedData 基线→登记后下一拍假 update；新会话 burst 时 turnCounts 双计；collect 游标推进早于尾段 throw 点→失败拍丢 INSERT 批不可重试）+ P3×7。专项验证干净的：watchParts 无界增长不会、停拍重置完整、rowid 撞 limit 不丢行、乱序自愈、agent 每拍全量重读开销 7.1ms 无虞。
- **返修（7f092ff）**：open 改「先取 maxRowids 锚→快照→primeNow(upTo:) 同步基线」（间隙行以增量送达、重叠行 update 幂等重推）；watchParts 同步补基线；turnCounts 先 +1 再补全量；游标推进推迟到成功末尾单一出口 + 盯梢段 try? 隔离；P3 全处置（死代码/finish 随 SELECT 取齐/补读 log/sessionId 严格过滤）。
- **复检（7f092ff）**：**APPROVED**——147/147 + 真库 live + 五探针（间隙送达/零变更无假报/回填正常/turn 恒 1/幂等重推）全部符合。残留观察（留痕不阻塞）：watchParts 补基线 try? 失败退化一次幂等假 update；collect 中段 throw 下拍重捞可能重复送达（snapshot 校准兜底）；loopTask 弱引用空醒（生产常驻无影响）。turn-burst 已固化回归用例（newSessionBurstCountsTurnOnce，148/148）。
- 跨票注记：票面验收 2 的「permission 变化」属 05 票（02 票已注记 pendingPermission 恒 false 的既定链），本票交付 presence/finish/列表增删三个维度。
- **真机围观清单**（部署后验）：重连不缺最新几条（P1 症状）、点开在途会话无闪重绘（P2-2 症状）、开着会话页看 Desktop 侧对话实时长出。
- 后续注记（2026-11-22，android-chat-v2 调研带入）：ZCode 官方远控有「非 owner 端不渲染流式正文」过滤（single-owner-stream-rendering.md）；我们 SQLite 直读是权威全量、无需照抄，Desktop 驱动时手机端照常全量渲染即等价 owner 视角。记档备查。

**Status:** done（2026-11-22，两轴评审 APPROVED @7f092ff）
