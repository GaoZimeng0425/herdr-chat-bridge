# 02: 手机认得出 agent

**What to build:** 手机的卡片与搜索结果行在头像右下角叠一个 agent 小图标，一眼分得出 Claude Code、omp、opencode；会话页副标题第一项写
agent 名；审批卡、提问卡标题这些写死「Claude」的文案改成 agent 名；会话页在「没报到 / 不可用」时显示一行提示，点名是哪条会话、要做什么。
此时 omp、opencode 的适配器还没接上，这两种提示行先由演示数据演示；真机上 omp、opencode 会话现在显示的是「X 还没接入」占位
（适配器状态缺省，已随 `32fb057` 落地），不是这两行。

来源：`.scratch/agent-adapters/spec.md`（手机侧、协议）。

**Blocked by:** 01（bridge 适配器骨架）——首条整串的「适配器状态」。

**Touches:** 卡片与搜索行的头像角标（新标准件，DESIGN.md 入表）；会话页副标题；会话页的「没接上」提示行；确认卡与空态文案；
协议映射；演示数据。

**Status:** done（2026-12-04 合并 main：`88bd186` + 评审返修 `0f0b8a3`；APK 18:07 已装 Pad；真机眼验清单见 Comments「待用户」）

- [x] 三种 agent 各有一个小图标，叠在卡片头像右下角；搜索结果行同样；认不出的种类不叠；按压与涟漪裁进卡片圆角（DESIGN.md 总规矩 7）
      ——搜索行复用会话卡所以同样有；角标不是按钮、没有按压态，卡片的按压仍裁在 16dp 圆角里
- [x] 新标准件与 token 进 DESIGN.md，token 改动与主题同一个 commit ——`AgentBadge` 与 `agent-badge` / `agent-badge-icon` / `agent-badge-bleed`
- [x] 会话页副标题第一项是 agent 显示名（Claude Code / omp / opencode），其后照旧是目录、分支、模型；认不出的种类不出这一项
- [x] 审批卡、提问卡标题与全局空态的文案按 agent 显示名；用量页是 Claude 专属，文案不动
      ——实际的 Claude 会话写「Claude Code 想执行 …」「Claude Code 在问你」；没有 agent 信息的夹具 / 预览回退「Claude」
- [x] 提示行：适配器状态「没报到」→「这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入」；「不可用」→ opencode 的提示；
      「缺省」→「X 还没接入：手机上看不到这条会话的内容」，认得出的种类用显示名
- [x] 暗色底上图标与提示文字的对比度达标 ——角标近白圆底 + 黑图形（对卡片底 17:1）；三种提示与「空会话」占位都用 secondary（对黑 7.6:1）
- [x] 演示数据里三种 agent 的卡片、搜索行、副标题、两种提示行、改过的文案都能看到；样式 / 文案不加测试（2026-12-04 用户规定），
      只给有逻辑的部分写用例 ——**只做了一半**：演示模式（parity-1-discover 02）还没做，改为 Android Studio 预览（`ui/AgentPreviews.kt`）；
      逻辑用例 11 条
- [x] 全量测试与截图比对通过；APK 装 Pad；真机眼验清单写在票面

## Comments

### 实施记录（2026-12-04）

- **种类与显示名**：`chat/AgentKind.kt`——claude-code / omp / opencode 三种，各有显示名与「没接上时要做的事」（`reconnectHint`）；
  认不出的种类不叠角标、副标题不出 agent 名。
- **角标**：`Common.AgentBadge`，叠在 `SpaceAvatar` 右下角（`SpaceAvatar` 多一个可选参数 `app`，会话卡传 `agent.app`）。图形用三家官方图形
  单色化：Claude 星芒（simple-icons 的官方路径）、opencode 的「方框 + 下半块」（官方 favicon-v3，裁到图形外沿）、omp 的 π（官方 icon.svg，
  笔画加粗——16dp 下原图的笔画不到 2dp；没保留橙色插件接头）。资源在 `res/drawable/agent_badge_*.xml`。顶部横幅没叠（工单没要求，
  横幅的数据里也没有 agent 种类）。
- **副标题**：`chatSubtitle` 多一项 `app`：「agent 名 · 项目目录 · 分支 · 模型」。
- **确认卡 / 提问卡**：`ConfirmPanel` / `QuestionPanel` 多一个必传的 `agentName`，三处标题按它写。
- **会话页的提示**：`chat/AdapterNotice.kt` 的 `adapterNotice(app, adapterState)` 取代 `32fb057` 的 `unadaptedAgent`——缺省 =「X 还没接入…」
  （认得出的用显示名，认不出的照 hc 上报的原名点名）；没报到 / 不可用 = `AgentKind.reconnectHint`（同一种 agent 两种状态同一句——规格原文是
  「按 agent 种类给」）；正常、没上报种类、Claude Code 不出。同一个居中占位，字色 secondary，长句居中折行（左右内距 32dp）。
- **预览**：`ui/AgentPreviews.kt`——三种 agent 的卡片、副标题 + 三种提示、omp / opencode 名字的确认卡与提问卡。写成 private：仓里每个
  非 private 的 `@Preview` 都会被 Roborazzi 自动收成截图用例（要配基线），等于变相加样式测试。

### 验证

- 逻辑测试 11 条（先红后绿）：`AgentKindTest` 2、`AdapterNoticeTest` 4（只钉「出不出、是不是同一句」，不钉文字）、`ChatSubtitleTest` 加 1。
  样式 / 文案没加测试。
- Android 全量 563 条：首轮只有 4 条截图比对红（空态文案变了两张基线、两个新预览没基线），处理后截图比对 75 条绿；返修后定向重跑
  逻辑测试与截图比对，都绿。
- 对比度（评审员实算）：角标圆底对黑图形 19:1、对卡片底 17:1；提示文字 secondary 对黑 7.6:1（原来的 tertiary 只有 3.3:1）。
- 两轴评审各一轮，都是 REQUEST_CHANGES、无 P0。规范轴：P1 预览不能是 internal（同一轮已改）、P2 `DESIGN.md` 副标题「三样」改「四样」。
  规格轴：P1 认不出但上报了种类的 agent（如 codex）在缺省时被重写漏回了「空会话」（已修并加用例钉住）、P2 预览里补 omp / opencode 名字的
  确认卡与提问卡、P3「空会话」占位提到 secondary。返修后没再开评审轮：两条 P1 都是评审员给了修法、并由测试钉住的改动。
- 没验到的：真机画面（装包时 Pad 在别的应用里，没拉前台）；「没接上 / 不可用」两种提示在真机上要等票 05 / 10 之后才可能出现，
  现在只在预览里看得到。

### 待用户：真机眼验清单

- Inbox 里 omp、opencode 的会话卡，头像右下角有各自的小角标（π / 方框）；Claude 的卡片是星芒；搜索页的结果行同样有。
- 点开一条 omp 或 opencode 会话：顶栏副标题以「omp ·」「opencode ·」打头；Claude 会话是「Claude Code · 目录 · 分支 · 模型」。
- opencode 会话正文：「opencode 还没接入：手机上看不到这条会话的内容」，字比之前的「空会话」亮。
- 新开一条还没有消息的 Claude 会话：「空会话 · 从手机发第一句」还在，字变亮了。
- 下次 Claude 要你批准工具时，确认卡标题是「Claude Code 想执行 …」；提问卡是「Claude Code 在问你」。
- 没有会话时 Inbox 的空态写的是「Herdr 里没有在跑的 Claude Code、omp 或 opencode」。

### 此前已在主线上的（`32fb057`，留作记录）

- 票 01 验收时用户在 Pad 上打开一条正在干活的 opencode 会话，正文是「空会话 · 从手机发第一句」——原稿把「缺省」定成「不显示」，
  没料到真机上的 omp / opencode 会话会顶着这句假话，直到各自的适配器接上。
- 已落地：`ProtoMapping` 取首条整串的 `adapter_state`（"ok" / "not_reported" / "unavailable"，缺省 = null）→ `ChatStore.adapterState` →
  `Snapshot.adapterState`；`ChatScreen` 在列表为空且没接入时写「<种类> 还没接入：手机上看不到这条会话的内容」。当时加的 7 条测试按用户规定已删。
