# 04: 搜索 / 跳转

> 2026-12-02 改写：session-card-v2（merge `6aa4162`）已经把子会话挂到父卡下面（`SessionCard` + `nestSessions`），
> 原票「子会话嵌套」「父会话行小签改成 N 个子会话」两项作废，搜索结果直接复用会话卡片；筛选 chips 已于 2026-12-01 删除；
> 演示数据的两项（子会话示例、假会话补模型名）移给 02（演示模式还没做），本票不再被 02 卡住。

**What to build:** Inbox 标题下常驻一行搜索框，点开是搜索页。还没打字时显示全部会话和全部空间（等于一个「全部列表」）；
打字后按会话标题、空间名、标签页名、项目目录、子会话的标题过滤，不分大小写、按子串匹配。
结果分「会话」「空间」两组：会话用 Inbox 同款会话卡片（带它的子会话），点会话进会话页，点空间进空间详情。

来源：`.scratch/parity-1-discover/spec.md` 实现决策第 12–18 条（第 15 条的「RowCard + 子会话小签」以 session-card-v2 为准）；
术语见 `GLOSSARY.md`「子会话（Sub-session）」。

**Blocked by:** 无（00、01 已完成；session-card-v2 已合入）。与 03、05、06 触点不重叠。

**Touches:** Inbox 头部（搜索框）；新搜索页与它的路由（根布局导航壳）；pad 左栏（搜索占左栏）；新的过滤纯函数；
空间行从 Spaces 页抽成共用件；DESIGN.md。

**Status:** done（2026-12-02；merge `1acfaf0`；真机眼验留用户）

- [x] Inbox 标题下常驻一行搜索框；点开进入搜索页并自动聚焦、弹出键盘。Spaces 页不放搜索框。
- [x] 过滤是纯函数：搜索词去首尾空白，不分大小写按子串匹配；范围 = 会话标题、空间名（`where` 的空间段）、标签页名
      （`where` 的标签页段）、项目目录（`cwd` 最后一段）、子会话的标题；空词不过滤。
      单测覆盖：五个范围各一条、大小写、首尾空白、空词。
- [x] 会话组：先按 session-card-v2 归拢（子会话挂父卡，父不在列表里时独立成卡），父卡或它的任一子会话命中即整张卡命中
      （卡里照常列出它的全部子会话）；顺序 = Inbox 同序（同一个分组函数再摊平，不显示组标题）。子会话不单独成卡。
- [x] 空间组：按 Spaces 页同序，只按空间名匹配；没有会话的空间也列出、置灰。空间行与 Spaces 页同一个组件。
- [x] 交互：点会话卡 / 子会话行 = 同 Inbox 的去向（agent 进会话页、普通程序进只读终端画面）；点空间行进空间详情；
      回车只收起键盘、不跳转；搜索词非空时显示清除按钮；两组都空时用 `EmptyState` 标准件。
- [x] pad（≥840dp）：搜索页占左栏；点会话 = 选中它并在右栏打开；点空间 = 左栏切到 Spaces 并下钻。600 宽保持手机形态。
- [x] DESIGN.md 先补「搜索框」再实现；预览与基线：Inbox 头部搜索框、带子会话的结果、空态（600 / 840）。
- [x] 单测、截图回归全绿；iOS 不动。
- [ ] 真机眼验留用户（手机 + pad）：按项目目录能搜到真实会话并点进去；搜子会话名能找到父卡；回车不跳转。

**Out of scope**

- 搜索对话内容；拼音搜索；跨机器搜索（等步 5 多机）。
- 「最近打开」列表。
- Spaces 页与空间详情页的搜索框。
- 演示数据（归 02）；小部件。

## 实施记录（2026-12-02）

提交：`1cae93c`（主体）+ `816af84`（两轴评审返修）+ `11afefd`（复审返修）+ `dadd5c1`（合 main），merge `1acfaf0`。

**做了什么**

- `chat/SessionSearch.kt`：`searchSessions` / `searchSpaces` / `spacesInDisplayOrder` 三个纯函数。会话先按 session-card-v2 归拢（`inboxSessionGroups`）再摊平，父卡或任一子会话标题命中即整卡命中；空间按 Spaces 页同序只按名匹配。`where` 拆段收成 `Grouping.kt` 的 `whereSpace` / `whereTab`（SessionCard 同用）。
- `ui/SearchScreen.kt`：`SearchEntry`（Inbox 标题下常驻、只读入口）+ `SearchScreen`（返回钮 + 输入框；第一次进页自动聚焦弹键盘，从会话返回不再弹；回车只收键盘；有词才出 40dp 清除钮，输入框不跳高）；两组都空时，有词说「没有匹配的会话或空间」，空词沿用 Inbox 的 `NoSessionsState`（连接中加载态 / 未连接 / hc 未连接 / 暂无 agent）。
- 导航：手机走 `Search` 路由；pad ≥840 由 shell 状态 `searchOpen` 让搜索占左栏（点会话 = 选中并在右栏打开；点空间 = 收起搜索、左栏切 Spaces 并下钻；系统返回键先收起搜索）。跨断点：展开时 `Search` 路由回壳、收窄时（且左栏在 Inbox）由 `Search` 路由接管——搜索词不跨断点保留。
- 共用件：`SpaceRow` 从 Spaces 页抽出；`S.inputField`（Composer 同用）、`S.listClearance` 收成 token；`HerdrIcons.Search` / `Clear`；DESIGN.md 补 `search-box` / `space-row`。

**测试**：`SessionSearchTest` 7 条（五个范围、cwd 只看末段的反例、大小写、首尾空白、空词与 Inbox 同序、子会话命中父卡、孤儿子会话、空间序）；`SearchScreenBehaviorTest` 9 条（Inbox 入口、自动聚焦与全部列表、按目录过滤、清除钮、回车不跳转且词保留、点卡 / 子会话行 / 空间行去向、pad 左栏点会话与点空间、空词无数据的空态、无匹配空态）。Roborazzi 新增 5 张（`SearchAll600` / `SearchQuery600` / `SearchNoMatch600` / `PadShellSearch840` / `PadShellSearchEmpty840`），重录 8 张（Inbox 头部多一行搜索框，逐张对过旧图，别无差异）。合 main 后 Android 全量 430 条全绿，spotlessCheck 过。

**变异验证**：14 个，全部被杀（cwd 全路径、子会话不参与匹配、区分大小写、不去空白、标签页段不搜、空间不按 Spaces 序、清除钮常显、回车清空词、不自动聚焦、空态文案丢、点空间无反应、入口不开搜索、pad 点空间不切 tab）。第一轮「回车清空词」存活，补断言后被杀。

**评审**（项目版 `/code-review` 两轴，两轮）：第一轮 Standards APPROVE-WITH-NITS（硬违规：图标未走 HerdrIcons；判断项：`where` 第三份解析、生产路径静默默认参数、88dp 未入 token）、Spec APPROVE-WITH-NITS（缺 840 两张基线、返回后键盘重弹、空词无数据文案、pad 返回键与收窄衔接）→ `816af84` 全修。第二轮两轴 APPROVE-WITH-NITS（在 Spaces 页收窄被拉进搜索页 → `11afefd` 修；`noSessionsText` 挪 Common）。

**有意留下的**：`SpaceRow` 里原样搬来的内联 `RoundedCornerShape(4.dp)` 状态点与「›」文字图标（改了会动 Spaces 基线，留给下次动 Spaces 时迁）；`autoFocusSearch` 只为预览关光标闪烁；pad 搜索那张基线里输入框仍画出光标（Robolectric 宽屏下的初始焦点，连跑两遍稳定）；「只聚焦一次」、返回键、跨断点衔接没有自动化测试。

**真机眼验（留用户）**：手机与 pad 各一遍——Inbox 标题下有搜索框，点开自动弹键盘；按项目目录名能搜到真实会话并点进去；搜子会话名能找到父卡；回车不跳转；从会话返回搜索页键盘不再弹；pad 上搜索占左栏、点空间切到 Spaces 下钻、返回键先收起搜索。
