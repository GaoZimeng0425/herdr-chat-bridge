# 02: 手机认得出 agent

**What to build:** 手机的卡片与搜索结果行在头像右下角叠一个 agent 小图标，一眼分得出 Claude Code、omp、opencode；会话页副标题第一项写
agent 名；审批卡、提问卡标题这些写死「Claude」的文案改成 agent 名；会话页在「没报到 / 不可用」时显示一行提示，点名是哪条会话、要做什么。
此时 omp、opencode 的适配器还没接上，这两种提示行先由演示数据演示；真机上 omp、opencode 会话现在显示的是「X 还没接入」占位
（适配器状态缺省，已随 `32fb057` 落地），不是这两行。

来源：`.scratch/agent-adapters/spec.md`（手机侧、协议）。

**Blocked by:** 01（bridge 适配器骨架）——首条整串的「适配器状态」。

**Touches:** 卡片与搜索行的头像角标（新标准件，DESIGN.md 入表）；会话页副标题；会话页的「没接上」提示行；确认卡与空态文案；
协议映射；演示数据。

**Status:** ready-for-agent

- [ ] 三种 agent 各有一个小图标，叠在卡片头像右下角；搜索结果行同样；认不出的种类不叠；按压与涟漪裁进卡片圆角（DESIGN.md 总规矩 7）
- [ ] 新标准件与 token 进 DESIGN.md，token 改动与主题同一个 commit
- [ ] 会话页副标题第一项是 agent 显示名（Claude Code / omp / opencode），其后照旧是目录、分支、模型；认不出的种类不出这一项
- [ ] 审批卡、提问卡标题与全局空态的文案按 agent 显示名；用量页是 Claude 专属，文案不动
- [ ] 提示行：适配器状态「没报到」→「这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入」（按 agent 种类换文案）；
      「不可用」→ opencode 的提示；「缺省」→「X 还没接入：手机上看不到这条会话的内容」占位已随 `32fb057` 落地（见 Comments），本票给 agent
      显示名时把这句里的名字一起换掉
- [ ] 暗色底上图标与提示文字的对比度达标（用户对低对比敏感）
- [ ] 演示数据里三种 agent 的卡片、搜索行、副标题、两种提示行、改过的文案都能看到；样式 / 文案不加测试（2026-12-04 用户规定），
      只给有逻辑的部分写用例（图标与显示名按 agent 种类怎么选）
- [ ] 全量测试与截图比对通过；APK 装 Pad；真机眼验清单写在票面

## Comments

### 已经在主线上的（2026-12-04，`32fb057`，不在本票范围）

- 票 01 验收时用户在 Pad 上打开一条正在干活的 opencode 会话，正文是「空会话 · 从手机发第一句」——原稿把「缺省」定成「不显示」，
  没料到真机上的 omp / opencode 会话会顶着这句假话，直到各自的适配器接上。
- 已落地：`ProtoMapping` 取首条整串的 `adapter_state`（"ok" / "not_reported" / "unavailable"，缺省 = null）→ `ChatStore.adapterState` →
  `Snapshot.adapterState`；`chat/UnadaptedAgent.kt` 的 `unadaptedAgent(app, adapterState)`（缺省 + 不是 Claude Code = 没接入；Claude Code 的内容不靠这个状态，
  旧 bridge 也不带）；`ChatScreen` 在列表为空且没接入时写「<种类> 还没接入：手机上看不到这条会话的内容」（T3，同原占位）。
- 本票接着做：① agent 显示名定了以后，把这句占位里的名字（现在用 hc 上报的原名）换成显示名——入口只有 `ChatScreen` 那一处 `Text`；
  ② 「没报到 / 不可用」两行提示照原计划做，与这句占位并列（同一个居中占位，按状态换文案）；③ 截图基线里补一张「缺省」的。
- 测试：没留（用户 2026-12-04 规定不加样式 / 文案类测试；实现时加的 7 条已删）。
