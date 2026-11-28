---
version: 1.1
name: herdr chat
platforms: [android, ios(待开工)]
source-of-truth: "android/app/src/main/kotlin/dev/local/herdrchat/ui/theme/Theme.kt、ios/HerdrChat/App/Theme.swift 与本表同步修改"
  button-primary: "#F4F4F5"      # 主按钮/发送键 = 浅底黑字（Grok 标志）
  on-button-primary: "#000000"
identity-palette:               # space 身份色（识别实体，非状态）：按 space 名 hash 稳定取色
  - "#2E6E7E"                   # 青
  - "#3D5A99"                   # 蓝
  - "#3E7D4E"                   # 绿
  - "#8C5A2E"                   # 橙
  - "#8C4A6B"                   # 粉
  - "#6B4A8C"                   # 紫
  - "#994A44"                   # 红
  - "#6E7A2E"                   # 黄绿
typography:
  screen-title: "19sp semibold"
  row-title: "14.5sp medium（行名称，层级靠字重不靠字号）"
  row-sub: "12sp secondary（位置/统计）"
  section-header: "11.5sp tertiary（分组标题）"
  tag: "10.5sp（描边小签：helpers/看板）"
  chip: "12.5sp（筛选胶囊）"
  bubble-user: "14.5sp / 行高 21sp（primary 色）"
  bubble-ai: "14.5sp / 行高 23sp（markdown，secondary 色区分 AI——弃 CLAUDE 小标，2026-11-20 用户拍板）"
  md-heading: "H1-H3 = 15.5/15/14.5sp semibold primary 色"
  md-code-block: "12sp 等宽 surface-row 底 10dp 圆角 行高 18sp（工具输出预览区同刻度——嵌在工具簇内时底色按层级用 surface-2，限高内滚不二次截断）"
  md-code-inline: "13sp 等宽 surface-row 底"
  md-link: "tint 色 + 下划线"
  md-spacing: "段距 7sp / 列表项距 4sp"
  tool-line: "12.5sp（簇内工具行）"
  micro-label: "11sp tertiary（微标注：排队/发送中/展开收起/turn 耗时签）"
  thinking-card: "11.5sp tertiary（思考卡：收起=思考中…/已思考+末行摘要，展开=纯文本限高 200dp 内滚不走 markdown。05 票）"
rounded:
  row-card: 16dp
  avatar: 12dp
  tool-cluster: 18dp
  confirm-panel-top: 26dp
  tag: 7dp                       # 描边小签（Common.Tag；stateless-bridge 11 从内联迁入）
  confirm-choice: 14dp           # 确认卡内的作答键、选择题选项行与文本框（stateless-bridge 11 收编，原 ConfirmChoice 内联 14）
  user-bubble: "22dp（右下角 7dp 收角）"
  input-field: 24dp
  chip: 18dp
spacing:
  row-outer: "16dp 水平 / 3dp 垂直"
  row-inner: "12dp 水平 / 10dp 垂直"
  section-indent: 34dp           # 分组标题左缩进（对齐卡片内文字）
  avatar: 36dp                   # 方圆角头像
  gap-inline: 13dp               # 头像与内容列
  question-scroll-max: 380dp     # 选择题卡多题内滚上限（stateless-bridge 11），提交键常驻可见
  screen-scroll-max: 160dp       # 读屏兜底卡的屏幕原文限高（stateless-bridge 12），选项键常驻可见
  block-gap: 10dp                # 会话页列表层块间距（User/AI/工具簇/思考卡两两一致，05 票收编——组件不带块间外距）
  chat-list-bottom: 34dp         # 聊天列表底部预留（fade.list-bottom 28 + 余量 6——滚到底时末块完整露出在渐隐之上；2026-11-28 真机反馈）
fade:
  list-top: 20dp                 # 列表上缘渐隐（android-pad 03 票；真 alpha mask 标准件）
  list-bottom: 28dp              # 列表下缘渐隐
glass:
  veil: "#E6000000（悬浮件底 ≈90% 黑，用户拍板「透明度 10%=遮蔽 90%，微见背后」；Haze 1.6.10 接入——API 31+ 真背景模糊 20dp+tint，API 30 回退仅圆角内 veil（Haze 回退 tint 会涂成方块底，实锤截图后改）。顶部高光线刻意省略：veil+描边已足够，黑底上加高光近不可见）"
  stroke: "1dp 白 8%"
  tab-height: 60dp               # 悬浮 Tab 胶囊最小高度（全圆；内容自适应但不低于此）
  tab-bottom: 14dp               # 胶囊距屏幕底
  list-clearance: 88dp           # 主列表底部预留（胶囊 60+底距 14+余量 14——末项可完整滚出胶囊区可点）
large-screen:                   # 大屏形态（android-pad 02 票）：单断点，双栏 or 手机，无 Medium 态
  breakpoint: "840dp（window-core Expanded 窗宽下界，只看窗宽不看设备型号；策略收 PadLayout 纯函数）。<840 一律手机形——含 600，用户拍板「600 就跟手机一样」，刻意跳过 Medium 半宽双栏态"
  two-pane: "≥840 呈 ListDetailPaneScaffold 双栏：左列 = tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻）+ 底部胶囊行；右 pane = 选中会话聊天常驻（blocked 确认卡照常盖住 Composer）/ ⚙ 设置 / 未选中空态「从左侧选择一个会话」。AnimatedPane 仅作标准 pane 容器——Expanded 双栏常显、无转场可跑，不破无动画纪律（02 票评审 D3 记录）"
  left-bottom-row: "floating-tab-bar 同件复用：[Inbox|Spaces] 两 tab + ⚙（trailing 槽进同一玻璃胶囊，选中=chip 语言浅底黑字）；⚙=设置进右 pane，点任一会话让位回聊天；列表穿行其下、glass.list-clearance 底隙"
  selection: "选中会话 = shell 内部状态而非路由 push（saveable，旋转/跨 840 断点不丢）；双栏下系统返回键语义不被污染；ChatScreen 双栏不显返回箭头（列表常显），compact push 流保留"
  phone-unchanged: "<840 与现状一致：三 Tab pager + 悬浮胶囊 + push 聊天/返回栈零改动（600 回归有 Roborazzi 基线钉住）"
components:
  row-card: "会话行/空间行共用卡壳，见 §Components"
  screen-header: "三屏大标题"
  section-header: "分组小标题（间距单点 18dp）"
  dot-label: "状态点+文案"
  tag: "描边小签"
  fading-edges: "列表上下缘渐隐 modifier（Offscreen+DstIn 真 mask 不依赖背景色；android-pad 03 票；聊天消息列表同挂 05 票）"
  floating-tab-bar: "悬浮玻璃胶囊 Tab 栏（android-pad 05 票，用户拍板 liquid glass 悬浮形态）：底部居中不贴底不贴左右、列表穿行其下、选中项=chip 语言浅底黑字小胶囊；pad 双栏左栏底部胶囊行同款复用（02 票）"
  empty-state: "空态占位"
  tool-cluster: "工具簇折叠卡（会话页私有，暂不抽）"
  confirm-panel: "挂起确认时的底部确认卡（盖住 Composer，会话页私有；chatv2 04 票起，stateless-bridge 11 改盖住）。工具权限（stateless-bridge 10）= ⚠ 标题「Claude 想执行 <工具>」+ 说明（text-primary，可空）+ 入参摘要（等宽 text-secondary）+ 作答失败提示（warn 行）+ 等宽两键「拒绝 | 批准」（Surf2 `confirm-choice` 圆角，批准字色 tint）；选择题见 `question-panel` 行；读屏兜底（stateless-bridge 12）= ⚠「终端在等你选择」+ 屏幕原文（等宽 10.5sp text-secondary，超 `screen-scroll-max` 内滚、默认贴底）+ 作答失败提示 + 竖排全宽选项键（Surf2 `confirm-choice` 圆角，字色 text-primary；认不出选项则只显「认不出选项 · 去 Mac 处理」）；认不出的内容只显「去 Mac 处理」（zcode 只通知变体已随 zcode 支持移除 2026-11-23）"
  question-panel: "选择题卡（stateless-bridge 11，AskUserQuestion）：确认卡同停靠位同外形（Sheet 底 + confirm-panel-top），⚠ 标题「Claude 在问你」；每题 = header 用 Tag 小签（多选加 11sp tertiary「可多选」）+ 问题（13sp text-primary）+ 选项行（Surf2 `confirm-choice` 圆角全宽，单选 ○/● 多选 ☐/☑，label 13.5sp semibold + 说明 11.5sp secondary；选中 = 记号与 label 转 tint）+ 自由文本框（Surf2 `confirm-choice`，占位「或者直接输入…」）；选项与文字互斥；分页一次一题（2026-11-24 真机验收用户拍板），多题时标题行右端「‹ 1/2 ›」翻页（12sp secondary 页码，箭头两端置灰，按压裁进 `confirm-choice`）；单题超 `question-scroll-max` 内滚；底部全宽键（Surf2 `confirm-choice`）非末题 =「下一题」（本题答了 tint 才可点），末题 =「提交」（每题都答了 tint 才可点，否则 tertiary）；作答失败提示同 confirm-panel"
  scan-frame: "扫码取景框（扫码页私有）：居中 260dp 方形区域 + text-primary 色四角描边（臂长 14%·3dp），框下 C.Err 行内提示；相机权限被拒 = 空态文案 + Surf 底手动输入次按钮"
  widget: "Android 桌面小部件（RemoteViews，xml 镜像 token）：行卡 = RowCard（行题 text-primary、行副标题 text-secondary）；状态文案 = DotLabel、空态 = EmptyState、底部计数行一律 text-secondary——承载正文的位置不用 text-tertiary（黑底上对比度仅约 3:1；android-widget 06 票真机反馈「黑底黑字看不清」）"
---

# herdr chat DESIGN.md

视觉与交互的**单点规范**。三端（Android/iOS）与 Android 桌面小部件遵循同一份。
改 token = 改本表 + `Theme.kt`（或 iOS 对应）同一个 commit。

## 总规矩（照 pulse 惯例，2026-11-20 用户连续反馈后立）

1. **新 UI 一律优先组装 §Components 标准件**（Common.kt + RowCard.kt）；
   标准件覆盖不了的形态，**先补本表再造，不私开同义新件**。
2. **卡片底色统一 `surface-row`**——不用底色区分强调；强调只靠分组位置 + 状态点。
3. **不用分割线**——分组靠留白 + SectionHeader。
4. **tint 只做点缀**（勾/spinner/链接），不大面积铺；大面积动作按钮一律浅底黑字。
5. 状态色只出现在 ≤7dp 的小点上。
6. **身份色**（identity-palette）只用于 space 头像底——区分实体用的稳定色
   （同名同色，hash 取色），不是状态色；配白字。
7. **交互态裁形**（2026-11-21 用户拍板）：按压/涟漪/选中的反馈必须裁进组件圆角——
   可点组件 `clip(shape)` 先于 `background`/`clickable`（或直接用 `Surface(onClick=…)` /
   标准件，自带裁形）；直角反馈盖在圆角卡上 = 违规。

## 风格依据

Grok（xAI app）的简洁语法：纯黑底、大间距、16-22 圆角、AI 输出无气泡容器
（secondary 色纯文本流区分 AI，不用小标）、仅用户消息有容器。定稿原型：
`prototype/hifi-grok.html`（含落地对照表）；竞品参考：`prototype/refs-gallery.html`
（R7 needs-you 分组、R9 扫码配对等结论）。

## Components

- **RowCard**（`ui/RowCard.kt`）：行卡壳 = surface-row 底 + 16 圆角 + 36dp 头像 +
  统一内外距。会话行与空间行共用，中间内容与 trailing 各自定义。`dim=true` 置灰
  （空空间）。**加新列表行先想它。**设置页「断开连接」行同壳消费（`S.rowCard`）；
  按压反馈裁形已修（总规矩 7 存量清理，ui-press-state 01 票）。
- **ScreenHeader / SectionHeader / DotLabel / Tag / EmptyState**（`ui/Common.kt`）：
  见 frontmatter。SectionHeader 间距单点 18dp（历史三处 20/16/24 不一致已收编）。
  （SourceBadge 已随 zcode 支持移除，2026-11-23。）
- **会话页私有**（单处使用，出现第二个调用方再抽）：ThinkingCard（思考卡，05 票，ZCode
  reasoning 先例）、ToolCluster（工具簇折叠卡，
  **跨消息合并**：连续消息里的工具段合成一簇，默认折叠一行摘要 `Bash ×3 · Read ×1`，
  running 带转圈；合并逻辑 = `chat/displayBlocks` 纯函数带测试）、ComposerBar（一体化
  输入容器，chatv2 01 行为 + 容器形）、ConfirmPanel（blocked 时盖住 Composer，
  chatv2 04 票）、ConnState（流式光标 StreamingCursor 已撤，见「会话页」）。

## 组件组织（对照 Now in Android 官方范式，2026-11-21 引入）

官方样例 Now in Android 的 designsystem 分 `theme / component / icon` 三包，上一层
core:ui 放跨 feature 组合件。映射到本仓（单 module）：

1. **三层归位**：token（`ui/theme/Theme.kt`）→ 标准件（Common.kt / RowCard.kt）→
   组合件（屏私有，如 ToolCluster/ConfirmPanel）。新件先归层再动手。
2. **包装而非重绘**：新标准件优先包装 M3 官方组件（如 `Surface(onClick=…)` 自带
   裁形与无障碍语义），保持官方 API 习惯面；官方没有的形态才用 Foundation 自绘，
   自绘必须 `clip(shape)` 先于 `clickable`（总规矩 7）。存量自绘件补裁形即可，不重写。
3. **图标集中**（= NIA 的 NiaIcons）：新建 `ui/Icons.kt` 收口全部图标，组合代码里
   不散落 glyph 字符串；存量文字图标（✋/⋯）在下次动到所在屏时迁移。
4. **标准件带 Preview + 截图回归**（2026-11-21 起升级）：每个标准件配 `@Preview` 变体
   （dim / identity 色 / 长文本），Roborazzi 把 Preview 自动变截图测试——基线入仓
   `app/src/test/resources/roborazzi/`，`testDebugUnitTest` 默认 verify（改坏即红）；
   重录 = 删对应 png 后跑 `recordRoborazziDebug`。（取代此前「以 Preview + 真机代之」表述）
5. **拆 module 的触发条件**：标准件被第二个 app/模块消费（widget、未来桌面端）时
   才抽独立 Gradle module（= NIA 的 core:designsystem）——现在不拆。

## 交互模式

- **IA（定稿 B）**：底部三 Tab Inbox / Spaces / 设置；首启未配置 → 引导页；
  Index 看板 = Inbox 顶部筛选 chips（单行横滚 + 右缘渐隐），不是独立视图。
  **chips 动态**（2026-11-21 三轮拍板）：全部 + 置顶（pinned 字段）+ 现存 index label
  去重按首现序——没有的 label 不出 chip（死分类 = bug 温床）。
- **Inbox 分组序**：需要你（blocked/error，blocked 在前）→ 置顶 → 回复中 → 空闲 → 完成
  （全部直显，不折叠）。置顶条目不重复进状态组。
- **会话页**：AI 无气泡（secondary 色文本流）；块级流（working 末条为进行中的纯文本，
  两段式渲染）；**无流式光标**（2026-11-28 撤）：原先它单独占一行、不贴文字末尾；消失
  时机只能挂会话状态，后台任务没跑完就一直闪——协议不带「消息写完」信号，改成贴末尾后
  时机仍做不准。贴末尾本身不难，要恢复得先解决时机（参照的 T3 Code markdown 同样没有
  流式光标）。工具段跨消息合成一簇、默认折叠；「↑ 加载更早」= chat.history。**头部单行**：
  返回 + 标题（单行省略）；状态行移除（列表已有状态点）。**进入即落在最新一条**
  （2026-11-28 真机反馈：不要从顶部动画滚下来）：列表初值就是末块，不经过滚动调用；
  滚到底时末块完整露出在渐隐之上（`spacing.chat-list-bottom`）。末块比屏幕高时停在该块
  开头——这是列表初值的固有行为（要停在结尾得等首帧测出块高再滚一次，会闪一下开头），
  不是拍板结果，待定。
- **输入栏占位符**：idle =「发一句话 · 输入 / 选命令」——`/` 命令入口的唯一常驻提示
  （2026-11-28 真机反馈：输入栏上方的引导胶囊撤掉）；其余态见「已工作计时占位符」。
- **输入栏范式**（2026-11-21 真机反馈三轮拍板，grokbot 对齐；chatv2 01 行为 + 容器形
  2026-11-22 结合落地）：**一体化容器**——+ / 输入 / 发送嵌在同一个 24 圆角 surface
  容器内（不是三个独立按键），多行生长时两侧按键贴底；两来源行为一致；发送键三态见
  下；+ = 附件/贴图占位（二期）；发送失败照常走「占位 Failed + 重试」路。
- **发送键三态**（chatv2 01 票，2026-11-22 拍板）：`idle=发送 / working+空草稿=停止
  （点击=打断）/ working+有草稿=发送（语义=排队，两端 harness 自带，协议零改动）`；
  草稿 per-terminal 持久化（进程重启存活）；排队中的用户气泡带「排队中 · 本轮结束后处理」
  小标（queued && working 才显，会话 idle 自然消失）。
- **已工作计时占位符**（chatv2 01 票）：working 期间输入框占位符 =「已工作 Xs · 继续
  输入将排队」（计时入占位符不加独立行，2026-11-22 grill 拍板；blocked 让位等待确认
  文案）；idle 即隐；断连重连不归零——服务端 stateSince=状态迁移时刻（锚），手机只做
  now-锚渲染，锚缺失（旧 bridge）退化为纯排队提示不显计时。
- **手工看板分类已删**（2026-11-21 用户推翻）：idea/waiting/done 是固定语义分类，
  不该手机手设——⋯ 菜单与 setIndex 链路整体移除；Inbox 的 index chips 仅作历史
  label 的只读筛选（Mac 侧 hc 仍可设置），AgentRow 的 index Tag 同为只读展示。
- **确认（blocked）**：blocked 以服务端挂起的确认（prompt）为准，不看 agent.state
  （stateless-bridge 10）。**确认卡盖住 Composer**（2026-11-24 真机验收用户拍板，推翻 chatv2 04 票
  「停靠 Composer 上方、输入栏常驻」）：挂起期间底部只有确认卡（`confirm-panel-top: 26dp` 顶圆角，
  工具权限见 `confirm-panel` 行、选择题见 `question-panel` 行），输入栏与停止键都不显示；草稿
  per-terminal 持久化，卡撤后原样回来。交互态裁形照总规矩 7；作答后卡片等服务端 resolved 才撤
  （任一端先答，其余设备随之撤卡）。
- **Spaces**：一列全部空间（含 0 agent，置灰沉底）；点进空间内列表（复用 Inbox
  分组 + tab 号序）。
- **`/` 命令面板**（cmdpal 02 票）：草稿以 `/` 开头（无空格段） → 输入栏上方停靠候选列（Sheet 底 + `confirm-panel-top`
  顶圆角，ConfirmPanel 同款位；blocked 让位确认卡）。过滤 = 前缀>子串；**点选 =
  补全名字不提交**（参数补完手动发）；点选填 `/name `；清单 =
  打开会话拉 CommandsService.List（失败态可点重试；空态带「新装 skill 需重启会话
  生效」caveat——Claude 的 skill 发现是会话启动扫描）。
- **快捷 chips 行**（cmdpal 02 票）：输入栏上方 LazyRow（Index chips 既有范式，
  `S.chip` 裁形）；只显示收藏，无收藏时整行不出现（引导胶囊已撤，2026-11-28
  真机反馈——`/` 入口提示改放输入栏占位符）；面板条目长按收藏/取消（星标即时
  反馈）；收藏全局存 DataStore（name），重启仍在。

## 交互纪律

- **无动画**（2026-11-20 用户拍板）：页面/Tab/列表变化一律瞬切瞬变，不加任何转场与位移动画；HorizontalPager 仅作状态保持容器（userScrollEnabled=false）。

## Do's and Don'ts

- ✅ 空间/终端数等弱信息用 secondary 小字；❌ 不给它们彩色
- ✅ 未知/无值安静留空；❌ 不写「未知 / —」占位
- ✅ 主按钮浅底黑字；❌ 蓝底大按钮（tint 沉淀给系统层）
- ❌ 不加分割线、不给强调组换底色（2026-11-20 两次拍板否决）
- ✅ 按压/涟漪被圆角裁住（clip 先于 clickable / 用标准件）；❌ 直角反馈盖圆角卡（2026-11-21）

## 已知偏差（重构时收编，不新增）

- `AgentRow(emphasized)` 参数已无视觉作用（底色统一后），待删
- BridgeClient.State→色 的 when 映射在 InboxScreen 与 SettingsScreen 各一份（2026-11-21 review 发现，重构时收 Common.kt）
- RowCard 头像白字 `0xFFF4F4F5`（=C.T1）与 Tag 边框 `0xFF303036` 未走 token 表（同上，收编时机：下次动到时）
- rounded 内联值待逐票迁入 `S`（已收：row-card 16dp、chip 18dp、confirm-panel-top 26dp（cmdpal 02，ConfirmPanel 存量同引）、confirm-choice 14dp 与 tag 7dp（stateless-bridge 11）；Inbox chips 存量 18dp、avatar 12dp、CTA 16dp 等仍内联——新代码不新增内联，存量动到时迁入）
- `EmptyState` 内多余的一层 Column（无害，顺手清）
- 会话页流式输出的自动跟随仍是 `animateScrollToItem`（存量，与「无动画」纪律未对账）；
  且点「↑ 加载更早」后列表变长会再次触发它，用户被拉回底部、看不到刚加载的内容
  （2026-11-28 行为测试实测，改动前就有）——两件事在同一处逻辑，工单
  `.scratch/android-chat-v2/issues/08-scroll-follow.md`
- ConnState 可改为 DotLabel 变体（颜色映射不同，暂保留）
- iOS 端（07 票）接入 **token 层**：ios/HerdrChat/App/Theme.swift（颜色/圆角/
  状态点映射，纯黑底 Grok 风）；**排版刻度（sp→pt 映射）与组件细节（row-card
  骨架、描边小签全参数、气泡收角）留 UI 完整票**——07 是协议迁移最小闭环，
  token 之外的不完整遵循以本条豁免，完整对齐立票后删本行
