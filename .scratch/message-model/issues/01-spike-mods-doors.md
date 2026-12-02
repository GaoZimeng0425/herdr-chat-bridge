# 01: spike：实测 Mods 各个门

**What to build:** 实测确认规格里依赖的 Mods 行为，把结论写回规格（必要时修订后续票）。只用临时 Mods 做实验，不合进 main 的产品代码。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** None (can start immediately)

**Touches:** 临时实验用的 Mods；规格（结论回写）

**Status:** ready-for-agent

- [ ] 回复进行中说一句、等它被插入：插入的排队附件是否每次都走 delivery 门；事件里有哪些字段，`uuid` 是否与会话文件那一行一致，正文是原文还是包装过的
- [ ] 数组形式的门匹配能否一次订 response / tool-result / prompt / delivery / queue / command / notice，且会话里不出现「hook 被跳过」提示
- [ ] 入队那一刻（queue 门事件、带本轮标识的提交）与之后的插入（delivery）能否对上同一句；撤回 / 出队在 Mods 侧是否确实没有信号
- [ ] 压缩发生时 Mods 侧有什么可用的信号（供 06 决定何时去文件尾部补读）
- [ ] 工具结果、图片在事件里的形态与体积（供 03 / 08 定机械截断规则）
- [ ] 结论写进规格的「实施记录」，与规格不符之处标出并修订受影响的票
