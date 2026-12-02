# 01: spike：实测 Mods 各个门

**What to build:** 实测确认规格里依赖的 Mods 行为，把结论写回规格（必要时修订后续票）。只用临时 Mods 做实验，不合进 main 的产品代码。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** None (can start immediately)

**Touches:** 临时实验用的 Mods；规格（结论回写）

**Status:** done（2026-12-02，结论见规格「实施记录 / 01」）

- [x] 回复进行中说一句、等它被插入：插入的排队附件是否每次都走 delivery 门；事件里有哪些字段，`uuid` 是否与会话文件那一行一致，正文是原文还是包装过的
- [x] 数组形式的门匹配能否一次订 response / tool-result / prompt / delivery / queue / command / notice，且会话里不出现「hook 被跳过」提示
- [x] 入队那一刻（queue 门事件、带本轮标识的提交）与之后的插入（delivery）能否对上同一句；撤回 / 出队在 Mods 侧是否确实没有信号
- [x] 压缩发生时 Mods 侧有什么可用的信号（供 06 决定何时去文件尾部补读）
- [x] 工具结果、图片在事件里的形态与体积（供 03 / 08 定机械截断规则）
- [x] 结论写进规格的「实施记录」，与规格不符之处标出并修订受影响的票

## Comments

**2026-12-02**：实测完成，证据与结论在规格 `spec.md` 末尾「实施记录 / 01」。与规格不符、已修订的三处：

1. 撤回**有**信号（queue 门再报一次同文 = `popAll`），「这一轮结束就去掉」改成「撤回信号到就去掉、这一轮结束不去掉」（转成下一轮的那行在 `turn.complete` 之后才到）→ 改了规格「待落盘的用户消息」与 05。
2. delivery 事件只带渲染文本，不带原文 / `source_uuid` / `commandMode` → 03、05 的实时一侧按「来源 composer + 渲染文本含原文」配对，正文取入队原文。
3. 自动压缩在 Mods 侧没有信号；手动 `/compact` 有（command 门）。`session.compact` 事件不能订 → 06 改为手动压缩实时补读、自动压缩的提示行重开才出现（与 User Story 8 部分不符，2026-12-02 用户确认接受）。

另：Code Mode 下工具真结果不在 `session.append` 里（合成 tool_result 为空串），图片在 Poll 的 tool_result 与用户行两种位置 → 03、08 加了对应条目。实验在一次性分支 `spike/mm-mods-doors` 上做（复用 `scripts/mods-spike/` 实验台，加了逐步驱动场景与数组门探测 Mods），分支与 worktree 已删、未合入。
