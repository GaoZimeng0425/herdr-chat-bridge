---
version: 1.1
name: herdr chat
platforms: [android, ios(最小闭环，不跟新功能)]
source-of-truth: "android/app/src/main/kotlin/dev/local/herdrchat/ui/theme/Theme.kt 与本表同步修改；ios/HerdrChat/App/Theme.swift 只跟基础 token——会话页消息样式（md-*）只落 Android（2026-11-28 拍板）"
colors:
  bg: "#000000"                  # 纯黑底（Grok 风，无分割线，留白分组）
  surface-row: "#17171B"         # 卡片底（行卡片、报错卡 / 空白卡的大卡）
  surface-emphasis: "#1F1F24"    # 抬升一档的底：头像底、状态卡的图标圆底与横条（Theme.kt C.Surf2）
  surface-sheet: "#131316"       # 底部抽屉 / 确认卡底
  tint: "#7AB6FF"                # 唯一强调色，不大面积使用
  state-ok: "#4ADE80"            # 状态色的用处见总规矩 5
  state-warn: "#FBBF24"
  state-err: "#F87171"
  text-primary: "#F4F4F5"
  text-secondary: "#9B9BA3"
  text-tertiary: "#5F5F66"       # 分组标题 / 占位 / 时间
  button-primary: "#F4F4F5"      # 主按钮/发送键 = 浅底黑字（Grok 标志）
  on-button-primary: "#000000"
  press-overlay: "#14FFFFFF"     # 按压态均匀纯色叠层（白 8%；HerdrTheme 统一覆写 LocalIndication，替代 Android 12+ 系统噪点波纹）
  md-card: "#111111"            # 会话页：代码块底 / 表头底（T3 Code 暗色主题，下同）
  md-border: "#191919"          # 会话页：代码块与表格外框、引用竖线、分隔线、表格网格线
  md-user-bubble: "#161616"     # 用户气泡底
  md-foreground-muted: "#838383" # 会话页弱化色：工具行标签、思考预览
  md-foreground-secondary: "#C6C6C6" # AI 消息里的行内代码（T3 取 foreground-secondary；弱化灰真机偏暗，2026-11-28 用户反馈后提亮）
  md-link: "#3B70F1"            # markdown 链接
  md-danger: "#FF6467"          # 失败的工具（图标 40% 透明度、✕）
  md-success: "#34D399"         # 「已复制」
  tools-badge-bg: "#38FB923C"   # tools 圆形角标淡橘半透明底（专用，非状态色；session-card-v2）
  tools-badge-fg: "#FDBA74"     # tools 圆形角标浅橘字（专用，非状态色；session-card-v2）
  context-bar-track: "#24242A"  # 会话卡左侧上下文环的轨道（session-card-v2 原是底部 3dp 横条，moshi-parity 04 换成环）
  skeleton: "#1F1F24"           # 骨架屏的灰条与气泡（components.skeleton；黑底上看得见、不抢眼）
  skeleton-raised: "#2A2A31"    # 摆在卡片 / 代码块 / 面板 / 抽屉底上的骨架灰条（亮一档，不然和底色糊在一起）
  child-connector: "#3A3A42"    # 子会话圆角竖折连线（session-card-v2）
  tag-border: "#303036"         # 描边小签的边框（Tag；2026-12-03 动到 Tag 时从内联收编）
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
  row-title: "14.5sp medium（行名称，层级靠字重不靠字号；单行省略）"
  row-sub: "12sp secondary（位置「空间 / tab」/ 统计 / 子会话名；单行省略）"
  row-meta: "11sp tertiary（会话卡第三行「分支 · 模型 · effort」/ 相对时间；单行省略）"
  section-header: "11.5sp tertiary（分组标题）"
  tag: "10.5sp（描边小签；tools 角标同字号 semibold）"
  ring-number: "11sp semibold primary（会话卡上下文环心的已用百分比；moshi-parity 04）"
  bubble-user: "按 md-body 走 markdown（primary 色）"
  md-body: "16sp / 行高 23sp（markdown 正文与 AI 文本流，primary 色）"
  md-h1-h6: "21/19/17/15/15/15sp，行高 = 字号 ×1.35，bold，primary 色"
  md-code-block: "14.4sp（正文 ×0.9）等宽，行高同正文 23sp，primary 色，md-card 底 + md-code-frame 圆角 + 发丝边框，内边距 12，上距 4 下距 12；默认横向滚动不折行"
  md-code-inline: "14.4sp（正文 ×0.9）等宽；AI 消息里 foreground-secondary 色、无底色；用户气泡里 primary 色 + 18% 白底（md-user-code-bg）。T3 原值是弱化灰 / 78% 白字，真机偏暗，2026-11-28 用户反馈后提亮"
  md-link: "md-link 色，无下划线"
  md-spacing: "段落下距 8；标题上距 8；用户气泡里最后一块不留底距（气泡内边距上下各 8.75，留了就是上 8.75 下 16.75、文字偏上）；软换行：AI 消息渲染成空格、用户消息保留换行；列表符号与正文同色、符号后间距 12、紧凑列表项之间不留距 / 宽松 8；引用文字与正文同色、竖线 2dp + 间距 12；分隔线上下 8"
  md-row: "14sp / 行高 19sp foreground-muted（工具行标签、进行中的思路预览）"
  md-caption: "12sp / 行高 16sp 等宽刻度（只定字号与行高，颜色随用处定：工具调用详情的正文 primary / secondary，tool-detail；工具行里的内联预览 2026-12-03 已删）"
  md-label: "13sp medium 78% 白（「展开全文 / 收起」行）"
  md-micro: "11sp medium（「已复制」md-success 色）；代码块语言名 = 正文 ×0.9 ×0.85 medium，primary 色 60%"
  micro-label: "11sp tertiary（微标注：发送中/展开收起/块下方的 block-meta（时间 / turn 耗时签）/提示行 notice-row）"
  thinking: "md-row 刻度（思考块：行头「思考中 / 已思考」；进行中先露至多 4 行思路 + 带微光的「思考中」行；展开后限高 336 内滚）"
  segmented-label: "13sp（分段钮文字；选中 semibold 浅底黑字 on-button-primary，未选 secondary）"
  font-scale: "app 内文字缩放四档（`ui/theme/Theme.kt` `FontScale`；桌面小部件与系统 Toast 不在其中）：小 0.875× / 标准 1.0×（默认）/ 大 1.15× / 特大 1.35×；`HerdrTheme` 在系统给的 sp→dp 换算结果上乘本档倍率（`LocalDensity`），只缩文字（sp）不缩间距与图标（dp），与系统字体大小叠乘——Android 14+ 系统字体放大后的换算是非线性的，所以是乘结果而不是按 fontScale 重算（重算会让倍率随字号漂移）；即刻生效、DataStore 持久化"
rounded:
  row-card: 16dp
  avatar: 12dp
  confirm-panel-top: 26dp
  tag: 7dp                       # 描边小签（Common.Tag；stateless-bridge 11 从内联迁入）
  confirm-choice: 14dp           # 多行的选择题选项行与文本框（stateless-bridge 11 收编，原 ConfirmChoice 内联 14；单行作答键 2026-12-02 起改 pill）
  user-bubble: 20dp                # 用户气泡，四角同圆
  md-code-frame: 8dp             # 代码块 / 表格外框
  md-tool-row: 5.25dp            # rounded.md-tool-row：工具行 / 「展开全文 / 收起」行的按下底（rounded-md）
  child-row: 6dp                 # 子会话行点击裁形（session-card-v2）
  input-field: 24dp              # 输入坞容器（glass-pill 材质）：Composer 一体化容器，命令面板打开时与它合成同一个胶囊（上半截）
  text-field: 16dp               # 文本输入框（Common.kt GhostField：配对页手输框、新建会话面板；new-space-and-session 03）
  pill: "全圆（CircleShape）——单行按钮 / 断开连接 / 次按钮的裁形，glass-pill 的默认形状"
spacing:
  row-outer: "16dp 水平 / 3dp 垂直"
  row-inner: "12dp 水平 / 10dp 垂直"
  section-indent: 34dp           # 分组标题左缩进（对齐卡片内文字）
  avatar: 36dp                   # 方圆角头像（不再挂未读点）
  status-card-max: 320dp         # 报错卡 / 空白卡最大宽（components.error-card）
  status-card-icon: 40dp         # 卡上图标的圆底
  context-ring: 36dp              # 会话卡左侧上下文环的外径（占原空间头像的位置；轨道与弧同宽；session-card-v2 原是底部贴边 3dp 横条 context-bar-height，moshi-parity 04 换成环）
  context-ring-stroke: 3dp        # 上下文环的线宽（弧圆头、从 12 点顺时针）
  identity-dot: 8dp               # 会话卡第二行行首的空间身份点（头像换成环后身份色挪到这里，同名同色；moshi-parity 04）
  floating-glyph: 36dp            # 玻璃浮动钮的视觉外径（全圆；压在内容之上的次级钮，触达层另算；moshi-parity 02）
  floating-glyph-icon: 18dp       # 玻璃浮动钮里的图形
  jump-bottom-end: 16dp           # 会话页「跳到底部」钮的视觉圆距消息区右缘
  jump-bottom-inset: 10dp         # 同上，距消息区底边
  usage-chip-bar: "46×5dp 全圆"   # Inbox 标题行账户用量小条里的进度条（session-info 03）
  usage-bar-height: 6dp          # 用量页每个窗口的进度条高（全圆；session-info 03）
  sheet-grab: "36×4dp 全圆"       # 底部抽屉顶端的拖拽把手（app-sheet；session-info 02）
  info-row: "8dp 纵"             # 会话信息抽屉每行的上下内距（session-info 02）
  status-indicator: 12dp         # 会话卡右侧状态标记占位格（四态同一外径 8dp：红/绿实心点、黄/灰圆环 1.5dp 线宽；子会话行缩为 6.5dp/1.25dp。2026-12-02 用户拍板：尺寸一致、不要半环）
  tools-badge-min: 18dp          # tools 圆形角标最小宽高（超过 99 显「99+」）
  icon-badge: 24dp               # 图标徽外径（命令面板行的来源图标，全圆玻璃底）
  icon-badge-glyph: 14dp         # 图标徽里的图标
  agent-badge: 16dp              # agent 小角标外径（叠在 36dp 头像右下角；agent-adapters 02）
  agent-badge-icon: 11dp         # agent 小角标里的图形（盒）
  agent-badge-bleed: 2dp         # agent 小角标超出头像右 / 下边缘的量
  harness-logo: 20dp            # 会话页头部标题块最左边的 harness 品牌图形外框（图形等比放进这个方块；components.harness-logo）
  harness-gap: 8dp              # harness logo 与右边两行文字的间距（components.chat-header）
  header-sub-top: 3dp           # 会话页头部第二行与标题行的距离（components.chat-header）
  composer-status-side: 16dp    # 输入框下面状态行的左右外距（与输入框同缘；components.composer-status）
  composer-status-pad: "12×3dp"  # 状态行可点区的内距（左右 × 上下）
  composer-status-bottom: 5dp   # 状态行与屏幕底边的距离
  composer-status-gap: 8dp      # 状态行各项之间的间距
  child-connector: "线宽 1.5dp、底左圆角 7dp、缩进 20dp"  # 子会话竖折连线（session-card-v2）
  banner-outer: "16dp 水平 / 8dp 距顶（状态栏之下）"  # 顶部横幅外距（parity-1-discover 05）
  tab-badge-min: 16dp            # 胶囊 tab 角标最小宽高（超过 99 显「99+」；parity-1-discover 05）
  gap-inline: 13dp               # 头像与内容列
  question-scroll-max: 380dp     # 选择题卡多题内滚上限（stateless-bridge 11），提交键常驻可见
  block-gap: 10dp                # 会话页列表层块间距（User/AI/工具日志/思考块两两一致，05 票收编——组件不带块间外距）
  block-meta-top: 2dp            # 块下方微标注行（时间 / turn 耗时签）与块的距离（components.block-meta，message-time）
  # 下面 md-* 尺寸换算自 T3 的 Tailwind 类名；T3 配置的 rem = 14（metro.config.js），不是网页默认的 16
  md-tool-icon-slot: 21dp         # 工具行图标格（h-6；图标本身 14dp），图标格与标签间距 5.25（gap-1.5）
  md-tool-row-min: 28dp           # 工具行最小高（min-h-8）；行左右内边距 1.75（px-0.5）；行距 1
  md-tool-mark-slot: 14dp         # 行尾「✕ / 箭头」的占位格（h-4；图标本身 11dp），两者间距 1dp（gap-px 是字面 1px）
  md-tool-group-max: 256dp        # 展开后的工具列表限高（超出内滚；只在溢出的那一侧有 12 的边缘渐隐）
  tool-detail-section-gap: 14dp  # 工具详情页段与段之间的距离（tool-detail）
  tool-detail-title-gap: 4dp      # 工具详情页段标题到正文的距离（tool-detail）
  md-thinking-indent: 24.5dp      # 思考文本相对行头的左缩进（ml-7）
  md-thinking-max: 336dp          # 思考文本限高（max-h-96；只在溢出时底部渐隐）
  md-code-header-min: 32dp        # 代码块头部栏最小高；动作图标 14dp、间距 14
  user-bubble-max-width: "85%"    # 用户气泡最大宽（占内容宽）
  chat-image: "280×200dp"         # 会话里图片框（message-model 08）：固定大小，取到前后一样大、列表不跳；父级更窄时随父级收窄（components.chat-image）
  user-fold-height: 176dp         # 用户消息折叠后露出的高度；总高达到 352dp（= 2 × 176）才可折叠
  user-fold-fade: 24.5dp          # 折叠底部渐隐（h-7）
  user-show-more-min: 38.5dp      # 「展开全文 / 收起」行最小高（min-h-11），上距 5.25（mt-1.5）；整行可点，文字靠右 78% 白
  fab: 40dp                     # 浮动操作按钮的视觉外径（全圆；Common.kt Fab；new-space-and-session 03；2026-12-19 用户嫌 56 大缩到 48，12-20 定 28，12-28 用户嫌小定 40——外面另有一圈 48dp 触达层，见 components.fab）
  fab-glyph: 20dp               # 浮动操作按钮里的「+」（与输入栏的 + 同大）
  fab-end: 16dp                 # 浮动操作按钮的视觉圆距屏幕（或 pad 左栏）右缘（触达层比它再往外多 4dp）
  fab-bottom: 88dp              # 浮动操作按钮视觉圆的底边 = 悬浮胶囊之上再空 14（胶囊底距 14 + 高 60 + 空隙 14；数值同 glass.list-clearance；触达层再往下多 4dp，离胶囊顶还有 10dp）
  list-clearance-with-fab: 142dp # 带浮动按钮的列表底部预留（fab-bottom 88 + fab 40 + 余量 14：末项完整滚出按钮范围；Inbox / Spaces / 空间内页）
  user-bubble-padding: "12.25dp 横 / 8.75dp 纵"  # 用户气泡内边距（px-3.5 py-2.5）
  chat-list-side: 18dp           # 聊天列表左右内距（骨架屏同用）
  chat-list-bottom: 34dp         # 聊天列表底部预留（fade.list-bottom 28 + 余量 6——滚到底时末块完整露出在渐隐之上；2026-11-28 真机反馈）
  streaming-cursor-width: 2dp    # 打字光标竖条宽（mods-live-channel 07，components.streaming-cursor）
  follow-slack: 32dp             # 会话页跟随列表末尾：一次滚动停下来时末项底下藏着不超过这么多就继续跟（mods-live-channel 03，TailFollow）
  skeleton-line: 12dp            # 骨架屏一条文字的高（全圆；components.skeleton）
  skeleton-line-small: 8dp       # 骨架屏一条小字的高（在真文字那一行的高度里居中）
  skeleton-line-gap: 11dp        # 同一段里行与行的间距（连同条高 = md-body 行高 23）
  skeleton-block-gap: 24dp       # 骨架屏块与块的间距
  skeleton-bubble: 42dp          # 骨架屏一只用户气泡的高
  skeleton-shimmer: 160dp        # 扫过骨架的亮带宽
  user-rail-touch: 28dp          # 会话页左缘指示条触摸带的宽（components.user-rail）
  user-rail-inset: 4dp           # 指示条横线离屏幕左缘
  user-rail-tick: "6×2dp（当前那条 12×2dp）"  # 指示条一条横线
  user-rail-spacing: 12dp        # 指示条相邻两条的常距
  user-rail-spacing-min: 6dp     # 条数多时最密压到这里，再多只画当前附近一段
  user-rail-height-max: "60%"    # 整列最高占对话区的比例
  segment-min: 52dp             # 分段钮每段最小宽（Common.SegmentedChoice；长标签各段自行撑宽）
  segment-outer: 4dp            # 分段钮玻璃胶囊容器内距
  segment-gap: 2dp              # 分段钮段间距
  segment-padding: "12dp 横 / 8dp 纵"  # 分段钮段内距
  switch-track: "44×26dp"        # 滑动开关轨道（Common.ToggleSwitch）
  switch-thumb: 18dp             # 滑动开关圆钮
  switch-inset: 4dp              # 圆钮离轨道边
fade:
  list-top: 20dp                 # 列表上缘渐隐（android-pad 03 票；真 alpha mask 标准件）
  list-bottom: 28dp              # 列表下缘渐隐
glass:
  veil: "#E6000000（悬浮件底 ≈90% 黑，用户拍板「透明度 10%=遮蔽 90%，微见背后」；Haze 1.6.10 接入——API 31+ 真背景模糊 20dp+tint，API 30 回退仅圆角内 veil（Haze 回退 tint 会涂成方块底，实锤截图后改）。顶部高光线刻意省略：veil+描边已足够，黑底上加高光近不可见）"
  stroke: "1dp 白 8%"
  pill-fill: "#14FFFFFF"         # 玻璃胶囊控件底（白 8%）：作答键 / 选项行 / 输入栏 / 次按钮——都落在平黑底或 Sheet 底上，背后没有内容可模糊，所以是「提亮」配方而不是 veil 的「遮蔽」配方；不加颗粒（用户 2026-12-02 嫌过按压雪花纹）
  pill-stroke: "#29FFFFFF"       # 玻璃胶囊控件描边（1dp 白 16%）：比底亮一档，描边才看得见
  tab-height: 60dp               # 悬浮 Tab 胶囊最小高度（全圆；内容自适应但不低于此）
  tab-bottom: 14dp               # 胶囊距屏幕底
  list-clearance: 88dp           # 主列表底部预留（胶囊 60+底距 14+余量 14——末项可完整滚出胶囊区可点）；带浮动按钮的列表改用 spacing.list-clearance-with-fab（搜索页等没有按钮的仍用本值）
large-screen:                   # 大屏形态（android-pad 02 票）：单断点，双栏 or 手机，无 Medium 态
  breakpoint: "840dp（window-core Expanded 窗宽下界，只看窗宽不看设备型号；策略收 PadLayout 纯函数）。<840 一律手机形——含 600，用户拍板「600 就跟手机一样」，刻意跳过 Medium 半宽双栏态"
  two-pane: "≥840 呈 ListDetailPaneScaffold 双栏：左列 = tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻）+ 底部胶囊行；右 pane = 选中会话聊天常驻（blocked 确认卡照常盖住 Composer）/ ⚙ 设置 / 未选中 = `empty-card`「从左侧选择一个会话」。AnimatedPane 仅作标准 pane 容器——Expanded 双栏常显、无转场可跑，不破无动画纪律（02 票评审 D3 记录）"
  left-bottom-row: "floating-tab-bar 同件复用：[Inbox|Spaces] 两 tab + ⚙（trailing 槽进同一玻璃胶囊，选中=chip 语言浅底黑字）；⚙=设置进右 pane，点任一会话让位回聊天；列表穿行其下、spacing.list-clearance-with-fab 底隙；左栏右下角有浮动「+」（`fab`），点开新建会话面板（`create-session-sheet`；停在某个空间里时默认建在这个空间）"
  selection: "选中会话 = shell 内部状态而非路由 push（saveable，旋转/跨 840 断点不丢）；双栏下系统返回键语义不被污染；ChatScreen 双栏不显返回箭头（列表常显），compact push 流保留"
  phone-unchanged: "<840 与现状一致：三 Tab pager + 悬浮胶囊 + push 聊天/返回栈零改动（600 回归有 Roborazzi 基线钉住）"
components:
  row-card: "通用行卡壳（空间行共用），见 §Components"
  user-bubble-waiting: "等待中占位（message-model 05）：用户气泡整只 50% 不透明度（C.WaitingAlpha）+ 气泡内末尾一行 11sp secondary「等待中」；发送中占位就是普通用户气泡"
  session-card: "会话卡片（Inbox / 空间详情 / pad 左列共用，session-card-v2）：沿用 RowCard 16dp 圆角与 surface-row 底，左中右三栏全部单行省略——左 36dp 上下文环（`context-ring`，moshi-parity 04 换掉空间头像；手机认得出的 agent 在右下角叠 agent 小角标）；中 title / 行首身份点 + 空间 · tab（纯数字显 #N）/ 深灰小字「分支 · 模型 · effort」（缺哪项不显示哪项、不留孤立分隔点；session-info 01）+ 圆角竖折连线挂单层子会话行（图标 + 名 + 小状态点，每行独立可点）；右 相对时间 / 四态状态标记（同一外径 8dp：需要你红实心点、回复中黄圆环、完成未读绿实心点、完成已读与空闲灰圆环，无状态短字）/ 浅橘圆形 tools 角标（为 0 隐，>99 显 99+）。原底部贴边 3dp 上下文用量进度条已撤（用量挪进左侧的环）"
  context-ring: "上下文环（ui/SessionCard.kt `ContextRing`，moshi-parity 04，对标 Moshi 卡片左侧的 context ring）：占原空间头像的位置（spacing.context-ring 36dp），轨道 context-bar-track、从 12 点顺时针按**已用**比例画弧（口径与全 app 一致：会话页输入框下面、用量页都写已用；Moshi 默认写剩余，这里不跟），线宽 context-ring-stroke 3dp、弧圆头；弧色 = 用量分档（`usageToneFor`：<50% 绿 / 50–80% 黄 / ≥80% 红）。环心写已用百分比（取整，`ring-number` 刻度）。读不到（窗口为 0）时只有轨道、不写字（安静留白）。认得出的 agent 右下角照叠 agent 小角标。读屏念「上下文已用 N%」。不是按钮、没有按压态"
  chat-header: "会话页头部（单栏 push 的会话页与 pad 右栏共用，ui/chat/ChatHeader.kt）：返回钮（双栏不显）+ 标题块（两行；2026-12-20 用户定「顶部应该只有两行，一行标题加 harness，其他放第二行」；2027-01-01 用户定第二行只说在哪个项目）。第一行 = 标题块最左边的 harness logo（`harness-logo`，`harness` 槽，会话页给、与文字隔 `harness-gap`；认不出的种类没有）+ 标题（13.5sp semibold text-primary）。第二行 = 副标题「项目目录 · 分支」（parity-1-discover 03；分支 session-info 01）= `row-sub` 刻度、行高收紧到 16sp，缺哪项不显示哪项、不留孤立分隔点，与标题隔 header-sub-top。模型 / effort / 上下文用量 2027-01-01 起不在头部，在输入框下面（`composer-status`）：头部放不下，进度条又占得太长。两行都单行省略；副标题为空时不出第二行。标题块（logo + 两行）可点（session-info 02）：点开会话信息抽屉（`session-info-sheet`），按压裁进 `rounded.child-row` 6dp；一枚 12dp tertiary 下箭头（HerdrIcons.ExpandMore）提示可点，跟在标题块最后一行的末尾（第二行 → 标题）。标题右边有一个槽（`trailing`），默认不放东西；tool-detail 用它放「已复制」与复制钮，会话页用它放活动 pill（`activity-pill`，有在跑的事时才出）。"
  terminal-screen: "普通程序子会话只读终端画面页（session-card-v2）：顶栏返回 + 标题 + 手动刷新钮（不自动轮询）；主体用 md-card 底 + md-code-frame 圆角裁形 + 发丝边框，等宽 text-primary（md-caption 字号/行高）展示 ReadScreen 原文，支持横纵滚动与选中复制，无输入与按键交互；头一次读屏时同一个框里摆几行骨架（`skeleton`）"
  screen-header: "三屏大标题"
  section-header: "分组小标题（间距单点 18dp）：左缩进 section-indent 34dp，面板里贴边的分组传 indent 0（new-space-and-session 03）"
  dot-label: "状态点+文案"
  tag: "描边小签（Common.kt Tag）：默认 rounded.tag 7dp 圆角、1dp tag-border 描边、内距 6×1、10.5sp secondary；pill = true = 胶囊小签（rounded.pill 全圆、内距 8×3——命令面板行的来源签，2026-12-03 用户定「右侧标签应该是胶囊形状」）"
  icon-badge: "图标徽（Common.kt IconBadge）：icon-badge 24dp 全圆玻璃底（glass-pill 材质）里一枚 icon-badge-glyph 14dp secondary 图标，标示一行的类别，不是按钮、没有按压态；命令面板行的来源图标（内置=终端 / 插件=拼图 / 技能=闪电 / MCP=集线器，2026-12-03 用户定「左侧有个 icon 标识」）"
  agent-badge: "agent 小角标（Common.kt AgentBadge，agent-adapters 02）：16dp 近白圆底（text-primary）+ 黑色（bg）agent 图形 11dp——Claude Code 星芒 / opencode 方框 / omp π（三家官方图形，单色化；`res/drawable/agent_badge_*.xml`）——叠在 36dp 头像右下角、右 / 下各出血 2dp。只有手机认得的种类（`AgentKind`：claude-code / omp / opencode）才叠；搜索行复用会话卡所以同样有。底与图形都是固定色、不跟卡片底色走：在身份色头像上和暗色卡片上对比度都在 17:1 以上。不是按钮、没有按压态"
  composer-status: "输入框下面的状态行（ui/chat/ComposerStatusLine.kt；2027-01-01 用户定「Composer 下面也可以加一些 status」，取代原先头部第二行里的那几样）：一行 11sp secondary、行高 14sp 的小字，左边模型 · effort（bridge 给的原值；Claude 会话两项都还没有时写「选择模型」），右边上下文用量短条（`UsageBar`，固定 usage-chip-bar 46×5dp 全圆，绿 / 黄 / 红同一套分档）· 已用百分比 · 账户额度「5h 7%」「7d 76%」（认得的窗口都列；用到 80% 起字转 err 色）；各项之间 composer-status-gap。左右外距 composer-status-side、距底 composer-status-bottom，分左右两个点击区（各自内距 composer-status-pad，按压裁进 `rounded.child-row`；model-effort-picker 03）：左边开切换模型的弹窗（`model-switch-sheet`；不是 Claude 的会话没有切换入口，左边点开的也是会话信息），右边开会话信息抽屉（`session-info-sheet`）。放不下时先省略模型名，其余按内容定宽。缺哪项不显示哪项，一项都没有整行不出；额度是 Claude 账户的，别的 agent 不显示。键盘弹着时收起，确认卡盖住输入栏时也不出。内容是纯函数 `sessionStatusFor`（chat/SessionStatus.kt）与 `usageBriefsFor`（chat/AccountUsageModel.kt）。读屏只在条上念一次「上下文已用 N%」"
  harness-logo: "harness logo（Common.kt HarnessLogo）：标一条会话是哪个 agent 跑的的品牌图形，品牌色原样、不带底、不上色，等比放进 spacing.harness-logo 20dp 的方块——Claude Code（橙色方块图形）与 opencode（白框 + 灰内框，深色底那一版）取自 svgl.app，omp（近白 π + 橙色插头）svgl 上没有、用 omp 仓库的官方图形（`res/drawable/logo_*.xml`）。只有手机认得的种类（`AgentKind`）才有。与 `agent-badge` 是同一批种类的另一套用法：那个是列表头像上的单色小角标，底与图形都是固定色；放在会话页头部标题块的最左边、跟标题同一行顶对齐（chat-header 的 `harness` 槽）。不是按钮、没有按压态"
  adapter-notice: "会话页看不到内容时的居中提示（agent-adapters 01 / 02，ChatScreen 消息区）：bridge 报的适配器状态为缺省 / 没报到 / 不可用时整串为空，消息区正中一张 `error-card`「看不到内容」，说明里写是哪条会话、要做什么（`adapterNotice`：缺省 = 这种 agent 还没接入；没报到 / 不可用 = 按 agent 种类给要做的事）。适配器状态还有一种「版本旧」（mods-outdated）：那条会话历史照常、实时不完整，不出这个居中提示——进入时经 `AppToast` 提示一次（`outdatedModsNotice`，只有 Claude Code 出），换到同类会话再提示；看着会话的中途才得知版本不符（Mods 的心跳后到）时，这条流以会话换了收尾、重开后状态翻成版本旧，提示当场弹。同一个位置的 `empty-card`「空会话」只留给真的还没有消息的会话（2026-12-04 用户真机反馈：opencode 正在干活，不能被说成空会话）"
  fading-edges: "列表上下缘渐隐 modifier（Offscreen+DstIn 真 mask 不依赖背景色；android-pad 03 票；聊天消息列表同挂 05 票）"
  floating-tab-bar: "悬浮玻璃胶囊 Tab 栏（android-pad 05 票，用户拍板 liquid glass 悬浮形态）：底部居中不贴底不贴左右、列表穿行其下、选中项=chip 语言浅底黑字小胶囊；pad 双栏左栏底部胶囊行同款复用（02 票）。角标槽（parity-1-discover 05）：tab 文字右侧 6dp 一枚 `tab-badge`，Inbox 格 = 「需要你」组条数，为 0 不出；选中态与无障碍语义（Role.Tab + 选中/未选中）不变，角标另报「N 个需要你」"
  tab-badge: "胶囊 tab 角标（parity-1-discover 05）：状态红底（`C.Err` #F87171）+ 黑字（on-button-primary）10.5sp semibold、全圆、最小 tab-badge-min、左右内距 4dp；>99 显「99+」。红色 = 「需要你」的状态色，见总规矩 5 的例外"
  top-banner: "顶部横幅（parity-1-discover 05）：挂在根布局顶部全局插槽（`TopSlotHost`，内容来自应用状态；演示条之后同挂这里），悬浮于整屏之上不挤压内容、pad 横跨两栏；外距 banner-outer。卡形 = row-card 16dp 圆角 + glass.veil 底 + glass.stroke 描边（与胶囊同材质，背后有内容但不走 Haze）；内容 = 36dp 空间头像（与会话卡同一件 SpaceAvatar）+ 标题（row-title 单行省略）/ 事件文案（row-sub：「需要你」「出错了，需要你」「完成了」）+ 右侧 8dp 状态点（需要你 / 出错 红、完成 绿）。整卡可点 = 打开该会话并消失，按压裁进圆角；5 秒自动消失；同一时刻只一条，新来的替换旧的；无动画（瞬现瞬隐）"
  glass-pill: "玻璃胶囊控件材质（Common.kt `Modifier.pillGlass`；2026-12-02 用户拍板「button 和 tab 都改成玻璃胶囊」的第一步——只换皮不动结构）：clip → 半透明提亮底（glass.pill-fill）→ 1dp 发丝描边（glass.pill-stroke），按压反馈裁进胶囊（总规矩 7）。单行的用全圆 `pill`（确认卡作答键与读屏选项、设置「断开连接」、引导页「连接」），输入坞用 `input-field`（命令面板打开时合成同一个胶囊的上半截，中间的发丝线也用 `glass.pill-stroke`）、多行的选择题选项行与文本框用 `confirm-choice`。不走 Haze——这些控件背后没有内容。主按钮（发送键 / 选中 tab / 引导页「扫码配对」/ 报错卡、空白卡大卡上的键）仍浅底黑字；Tab 栏外层已是玻璃胶囊，里面的 tab 不单独套玻璃（套了只是多盖一层黑）。第二步（输入栏浮到消息列表之上、真模糊）另立票"
  error-card: "报错卡（ui/StatusCard.kt `ErrorCard`，2027-01-02 用户定「报错有报错卡」，规矩见总规矩 8）：err 色警告图标 + 标题（出了什么事）+ 说明（原因 / 怎么办，可无）+ 键（「重试」等，可无）。大卡 = 整区居中（`CardArea`，装不下可滚；有悬浮胶囊与「+」的列表页底部让出 list-clearance-with-fab）、最宽 status-card-max、surface-row 底 + row-card 圆角、内距 20×22，图标 20dp 放在 status-card-icon 圆底（surface-emphasis）里，标题 14.5sp medium primary、说明 12.5sp secondary 居中折行，键 = 全圆浅底黑字。横条（compact）= 一行：surface-emphasis 实心底、不描边（不和玻璃胶囊的按键混，也能直接压在正文上）+ row-card 圆角、内距 12×10，图标 16dp、标题 13sp、说明 11.5sp 靠左，键是右端 tint 字、整条可点。用在——大卡：列表连不上 Mac / hc 未连接 / 令牌不认、会话没打开成、看不到内容（`adapter-notice`）、终端读不到、工具详情拿不到、没有相机权限；横条：没更新成、命令清单拉取失败、内联改动拿不到、会话信息没取到、作答没送达（「已在别处处理」不是失败，走 `AppToast`）、引导页连接失败、扫到的不是配对码"
  empty-card: "空白卡（ui/StatusCard.kt `EmptyCard`，2027-01-02 用户定「空白有空白卡」）：形状、尺寸、大卡与横条两种同 `error-card`，只是图标换成说明这里该有什么的那枚（缺省收件箱）、secondary 色。用在——大卡：还没有会话、暂无空间、空间里没有会话 / 空间已经不在了、没有匹配的会话或空间、空会话、终端还没有输出、这次调用没有内容、还没有用量数据、pad 右栏「从左侧选择一个会话」；横条：命令面板的「无可用命令」（带「刷新」）与「无匹配命令」"
  usage-chip: "账户用量小条（session-info 03）：Inbox 标题行右侧、连接状态之前；bridge 给过读数才出。全圆可点（按压裁进 pill），左 usage-chip-bar 进度条（context-bar-track 轨道，填充按用量分档：<50% 绿 / 50–80% 黄 / ≥80% 红，与上下文进度条同一套）+ 11.5sp secondary「5h 47%」+ tertiary 14dp 右箭头（HerdrIcons.Forward）；取 5 小时窗口，没有就取 7 天；重置时刻已过按 0% 算（本地钟每 30 秒重算，不向 bridge 取数）。点开进用量页"
  usage-page: "用量页（session-info 03，取 parity-wireframe C4 的子集：整页推，不做线框里的刷新钮 / 套餐行 / 各会话上下文余量）：顶栏返回 + 「用量」；额度用完时顶部一行 15dp err 色警告图标（HerdrIcons.Warning）+ 13sp err 色「5 小时额度已用完，15:10 恢复」（隔天带日期）；SectionHeader「Claude 额度」下 5 小时 / 7 天各一行（14.5sp primary 标题 + 右侧 12.5sp secondary「47% · 1 小时 8 分后重置」，用完转 err 色；下面一条 usage-bar-height 全圆进度条，配色同 usage-chip）；一行 12sp tertiary「N 分钟前更新（来自 Claude Code 最近一次请求）」；SectionHeader「提醒」下「额度恢复时提醒我」开关行（`toggle-switch`，只存设置）。没有读数时 `empty-card`。手机与 pad 都整页推（同 terminal-screen）"
  search-box: "搜索框（parity-1-discover 04）：surface-row 底 + input-field 24dp 圆角整条裁形，左 16dp 放大镜（text-tertiary）+ 14sp 文字；两种形态同一外形——Inbox 标题下常驻的入口（只读，占位「搜索会话、空间、目录」，整条可点进搜索页）与搜索页顶部的输入框（返回钮 + 输入框，进页自动聚焦弹键盘，回车只收起键盘，有词时右端圆形清除钮，按压裁进圆角）"
  space-row: "空间行（RowCard 消费者，Spaces 页与搜索页空间组共用）：空间头像 + 名 + 「N 个会话 · M 个终端 · 最热状态」/ 空空间置灰「M 个终端 · 没有在跑的会话」+ 最热状态点 + ›"
  loading-toast: "浮动的加载提示（ui/StatusCard.kt `LoadingToast`，总规矩 8）：压在内容上方居中的一颗玻璃胶囊（`glass.veil` 底 + `glass.stroke` 描边、全圆、距顶 8、内距 14×8），16dp tint 转圈 + 13sp secondary 说明；不占排版，出现 / 消失不挤内容。用在会话页消息区顶部：「正在加载历史消息…」「更新中…」，以及新建的会话等启动时骨架屏上的「正在启动 Claude Code…」"
  skeleton: "骨架屏标准件（ui/Skeleton.kt，2027-01-02 用户定「能用骨架屏的地方尽量用骨架屏」，规矩见总规矩 8）：照真内容的位置、尺寸、外框摆灰条，内容到了原地换上、面板尽量不跳。`SkeletonArea` = 一片骨架（带一道很淡的亮带：白 10%、宽 skeleton-shimmer、竖直，从左扫到右，节奏同工具行微光；里面的灰条读屏不念，只念一句「…加载中…」）；`SkeletonBar` = 一条灰条（默认 skeleton-line 高、全圆；小字 skeleton-line-small；黑底用 `skeleton`，卡片 / 代码块 / 面板 / 抽屉底用 `skeleton-raised`）；`SkeletonText` = 一行文字：占满真文字那一行的高、灰条居中，跟着字号缩放走；`SkeletonCodeLines` = 几行等宽小字。用在：第一次打开会话（`chat-skeleton`）；会话列表（Inbox、搜索页、空间内页）与空间列表连接中（分组标题条 + 几张卡：左 36dp 环 / 头像位、几行字、右端一条；卡片外形同 row-card，放不下从下面裁）；命令面板（图标徽 + 名字与说明 + 小签，高同候选列的限高）；终端读屏、内联改动（同一个框里几行）；工具详情（两段「小标题 + 几行」）；会话信息抽屉里 bridge 那几行；关标签页前问里面有什么（三行说明 + 两个键）"
  chat-skeleton: "会话骨架屏（ui/chat/ChatSkeleton.kt，2027-01-01 用户定「message loading 应该有骨架屏」）：第一次打开会话、内容还没回来时，消息区照会话的样子摆几轮灰条——右边你的气泡（skeleton-bubble 高、`rounded.user-bubble`）、左边回复的几行字（skeleton-line 高、全圆、长短不一），灰条与亮带用标准件 `skeleton`，左右内距与底部预留同消息列表，贴着底摆、放不下从上面裁。读屏读作「会话加载中…」。新建的会话等 Claude Code 启动时，上面再浮一颗 `loading-toast`「正在启动 Claude Code…」"
  toggle-switch: "滑动开关（ui/Common.kt `ToggleSwitch`，2027-01-01 用户定）：开 / 关两态一律用它，不再写「开 / 关」文字加对勾。全圆轨道 switch-track：开 = 浅底黑钮靠右（on-button-primary，同分段钮选中段），关 = `glass-pill` 底 secondary 钮靠左；瞬切无动画。放在 `SwitchRow`（ui/SettingsScreen.kt）行末：label 在左、点整行切换，按压裁进行卡圆角；无障碍 = Role.Switch。用处：设置页「保持屏幕常亮」、用量页「额度恢复时提醒我」"
  segmented-choice: "单选分段钮（ui/Common.kt `SegmentedChoice`，2026-12-02 用户定「选择应该是 toggle button」）：一行里选一个、选项名都短的单选——玻璃胶囊容器（`glass-pill` 材质，内距 segment-outer）里若干段，每段不窄于 segment-min、内距 segment-padding、段间 segment-gap；选中段 = 全圆浅底黑字（on-button-primary）semibold，未选段 = secondary 色；按压裁进段的全圆（总规矩 7），无动画；无障碍 = 单选钮组（selectableGroup + Role.RadioButton）。选项要说明时把名字缩短、在下面灰字只说明选中的那一档（设置页「工具调用」），不退回逐行打勾"
  markdown: "会话页 markdown 渲染器（ui/markdown）：commonmark 同步解析 + 自己逐块渲染，首帧即有真实高度；不用 compose-richtext（它的解析在副作用里异步做，首帧为空，「列表初值即末块」的落点会偏到更早的消息；且不公开语法树）"
  md-code-frame: "代码块：头部栏（语言名 + 自动换行开关 + 复制）+ 等宽正文；单遍线性扫描语法高亮（GitHub Dark 配色：注释/字符串/数字/关键字/函数调用五类）"
  tool-log: "工具调用的工作日志（T3 Code 三层）：单次调用 = 一行；多次调用默认收成一行组头——进行中显示当前在跑的那件事、「图标 + 标签」整体带微光（一道 72dp 宽的亮带从图标扫到文字末尾，扫 1.35s 停 1.45s），结束后是整组汇总（按种类计数，按优先级取前两类的描述，其余并成「另有 N 个操作」，最多三段）；组头图标 = 全组同一种工具时用该种图标，混合组用统一的锤子图标，组头不带失败标记。点开是逐行列表（限高 256 内滚，只在溢出的那一侧有 12 的边缘渐隐），再点某一行打开这次调用的详情（`tool-detail`；行尾箭头 = 可点，进行中的卡没有箭头）。行 = 21dp 图标格（图标 14，种类：命令=终端 / 读取=眼睛 / 修改=铅笔 / 搜索=放大镜 / 联网=地球 / 子任务=机器人 / 计划=对勾 / 提问=对话 / 技能=闪电 / 其它=扳手）+ 单行标签（服务端给的调用摘要，空白折叠、上限 200 字）+ 右侧「已复制」（1.2 秒后消失）/ 失败 ✕ / 展开箭头（均 11dp，占 14dp 格）；最小高 28、行距 1、按下裁 6dp；长按复制摘要与预览。**改动类工具的行（Edit / Write / apply-patch 等，`showsInlineDiff`）点开先在行下内联看 diff**（`inline-diff`，moshi-parity 06），不从行上直接跳详情页"
  streaming-cursor: "打字光标（mods-live-channel 07，2026-12-02 用户定「贴正文末尾」）：tint 色竖条（与输入框光标同色）、宽 streaming-cursor-width、高 1em，1 秒一闪（亮 500ms / 灭 500ms 硬切）。只在回复进行中画，亮灭与落点照 bridge 投影层给的光标（message-model 04，不看会话状态、手机不自行推断）：锚定在 AI 正文（进行中的、或这一轮刚落盘的）→ 贴在最后一个字后面（行内占位 0.5em）；单独一行（Claude 还没出字）→ 在 AI 的位置单独一行（行高同正文）；末块是代码块（未闭合、或刚闭合的围栏）→ 另起一行；不给锚定（工具卡、思考块自带微光）或锚定的那项不在屏幕上 → 不画。光标在画时列表末尾不叠「等待回复…」微光行（优先光标，见交互模式「等待状态统一」）"
  thinking-block: "思考块（T3 的 thought 行与 reasoning 组）：进行中且还没展开时，行头直接显示至多 4 行思路（大脑图标顶对齐、弱化色），下面跟一行带微光的「思考中」，点一下展开；展开后思考全文按 markdown 渲染（正文刻度），限高 336 内滚；结束后默认收起，行头是「已思考」。与 T3 的结构差：T3 把思考和紧随的工具调用放进同一组、思路预览挂在工具组头上；这里思考与工具是两种独立的块"
  chat-image: "会话里的图片（message-model 08，ui/chat/ChatImage.kt）：整串里只有引用，图片框进入屏幕（列表滑到它）时才向 bridge 取，同一张只取一次、会话页开着时留着。框 = spacing.chat-image 固定大小、md-card 底 + 1dp md-border 发丝边框 + rounded.md-code-frame 8dp 裁形；三态同一个框：占位 = 20dp tertiary 图片图标 + micro-label「PNG · 418 KB」、取到 = 图等比放在框里（Fit，空出的两边露 md-card 底）、取失败 = 碎图图标 +「图片加载失败 · 点按重试」（点按重取，不自动重试）。位置：你粘贴的图在用户气泡里文字之后（上距 6）；工具看的图独占一块、靠左，打断前后工具组的合并；连着几张竖排间距 6。点已取到的图开 image-viewer；按压裁进圆角（总规矩 7）"
  image-viewer: "全屏看图（message-model 08，2026-12-03 用户定「固定框 + 点开全屏」）：整屏黑底（bg）对话框，图等比放满；双指缩放 1–5 倍、放大后可拖动；点一下或返回键收起；无动画、无保存 / 分享等其它操作（spec Out of Scope）"
  tool-detail: "工具调用详情（tool-detail，ui/chat/ToolDetailPage.kt）：点一张已落盘的工具行打开的整屏页（承载同 image-viewer：整屏 bg 对话框，返回键 / 返回箭头收起，无动画）。顶栏就是标准件 chat-header：返回钮 + 工具标签 + 副标题「工具名 · 成功 / 失败 / 没有结果」（secondary，不着色），标题右槽（trailing）放「已复制」与复制钮（取到前只有返回与标签）。正文按段竖排（左右 18，列表懒加载）：段标题 11sp medium tertiary（失败段 md-danger），上距 tool-detail-section-gap、到正文 tool-detail-title-gap；正文 12sp 等宽（md-caption 刻度）折行、不横向滚动，长文按行分块（每块至多 2000 字）；改动段逐行着色（+ md-success、- md-danger、@@ tint，其余 secondary），说明段 secondary，其余 primary。取的时候正文区是骨架屏（`skeleton`）；拿不到 = `error-card`「拿不到这次调用的详情」（带「重试」，不自动重试）。复制 = 整份详情（每段标题 + 正文）进剪贴板"
  notice-row: "提示行（message-model 06）：会话里发生过的事，不是谁说的话——列表里独占一块、居中 micro-label（行高 caption 16），不带头像、不带按压态；不加分割线、不用状态色（总规矩 3 / 5）。四种：「已压缩上下文」、「已打断」、API 出错照原文（至多 3 行省略）、「<谁> 发来消息」（队友 / 别的会话发来的，只说是谁、不出原文）。打断前后的工具不跨它合并；「仅回答」也留着它；它是末块且 Claude 又在回复时光标单独一行"
  block-meta: "块下方的微标注行（message-time，ui/chat/BlockMeta.kt `BlockMetaLine`）：会话页每一块的下方、靠右一行 micro-label（行高 caption 16），上距块 spacing.block-meta-top——这一块的时间在前、turn 耗时签（⏱ Ns，仍只在该轮最后一块）在后，中间一个「·」（`14:02 · ⏱ 1m 03s`）。时间 = 块靠到的那条消息的 ts（协议 ProjectedEntry.ts，这一条第一行的时间戳）：用户气泡 / AI 正文 / 思考 / 图片 / 提示行取自己那条（思考跨消息合并的取首条），工具组取组里第一个工具所在的那条。写法按手机所在时区：今天「14:02」、昨天「昨天 23:50」、今年更早「12月18日 03:12」、不是今年带年份；不做日期分隔行。没有 ts 的块不出时间（进行中的块、手机自己临时显示的那句——落盘后跟着正式那条出现）；时间与耗时签都没有时这一行不占高度。时间取哪条、怎么写是纯函数 `chat/BlockTime.kt`，带测试"
  fab: "浮动操作按钮（Common.kt `Fab`，new-space-and-session 03；2026-12-28 用户嫌 28 小，改定 40 并加触达层）：列表页右下角的主按钮——spacing.fab 40dp 全圆、浅底黑字（button-primary / on-button-primary；总规矩 4：主按钮一律浅底黑字、tint 只点缀），里面一枚 spacing.fab-glyph 20dp「+」（HerdrIcons.Add）。触达分层：视觉圆外面一圈透明触达层，外径 = Material 最小交互尺寸（48dp，四周各多 4dp）——外层自己可点，按压反馈经共用的 InteractionSource 画在视觉圆上、裁进圆（总规矩 7）；触达层要真占布局位，普通 clickable 的 48dp 兜底会让给底下被直接点中的列表行。悬浮不占布局位——视觉圆距右缘 spacing.fab-end，底边在悬浮胶囊之上再空 14（spacing.fab-bottom），触达层离胶囊顶还有 10dp；所在列表底部留 spacing.list-clearance-with-fab。手机上 Inbox / Spaces 两页有（设置页不放），pad 双栏在左栏，空间内页也有（点开默认就建在这个空间）。无障碍读法「新建会话」。行为：底下垫着可点的一层（滚动的列表行）时，视觉圆外、触达层内归按钮，出了触达层归底下那层——没有测试钉（样式改动不加测试，2026-12-28 用户拍板），当初是用一次性探针核的"
  text-field: "文本输入框（Common.kt `GhostField`，new-space-and-session 03 从配对页提上来）：M3 TextField 换皮——surface-row 底、rounded.text-field 16dp、无指示线、13sp primary、光标 tint；占位 12sp tertiary 单行。只做单行（配对页的地址 / token、面板里的目录与空间名）；键盘类型由调用方给（目录走默认的路径键盘，token 是密码键盘，其余普通文字）"
  app-sheet: "底部抽屉标准件（ui/AppSheet.kt，底部抽屉一律用它，不用 M3 的 ModalBottomSheet）：开源库 dokar3/sheets（2027-01-02 用户定：手势、动画、遮罩、键盘避让都照库自带的，库什么样就什么样，不自己加手势、不给库写测试），本仓只套外形：Sheet 底 + confirm-panel-top 26dp 顶圆角 + 顶端 sheet-grab 把手（tertiary 色），最宽 640，pad 上同样贴底。`height` 定展示高度（占状态栏以下的几成；不给 = 照内容高），高抽屉统一用 `TALL_SHEET` 0.85。带列表的定高抽屉用 `SheetFrame` 摆（2027-01-02 用户定：抓手和底部按钮是一体的，中间是滚动列表）：标题与底部按钮固定，只有中间在滚；中间左右内距 18，底部按钮上 14、左右 18、下 22"
  radio-mark: "单选记号（ui/Common.kt `RadioMark`）：16dp 圆，未选 = tertiary 1.5dp 空心，选中 = tint 实心；只是记号，点按与语义在所在的单选行上（`create-session-sheet`、`model-switch-sheet`）"
  create-session-sheet: "新建会话面板（ui/CreateSessionSheet.kt，new-space-and-session 03）：点列表页的 `fab` 弹出的底部抽屉——承载、外形、把手用 `app-sheet`（提交中关不掉），标题「新建会话」14sp semibold primary；定高 `TALL_SHEET`，用 `SheetFrame` 摆：标题与底部「创建」固定，只有中间滚（只在溢出的那一侧有 12 的边缘渐隐，同 `tool-log`）。正文（CreateSessionContent，行为测试对着它测）：「放进哪」逐行单选——每个现有空间一行（左 36dp SpaceAvatar、名 13.5sp semibold、「N 个会话」/「没有在跑的会话」11.5sp secondary、右 16dp 单选记号），末行「新空间…」（左 36dp 槽里一枚 `icon-badge` 的 +）；单选行 = `glass-pill` 材质 + `confirm-choice` 圆角全宽、内距 row-inner、头像槽与文字间距 gap-inline、行间 3dp，选中 = 记号转 tint 实心、名字转 tint（同选择题选项行）。选「新空间…」后多出：「目录」= 现有空间的目录去重后一排可横向滚的小胶囊（`glass-pill` 全圆、12sp、内距 14×8；选中浅底黑字 = chip 语言，同悬浮 Tab 栏）+ 一行「浏览 Mac 上的文件夹…」（进 `folder-picker`）+ 下面的 `text-field`（点小胶囊或在 `folder-picker` 里选定即填入完整路径，也可以手输；以 ~ 开头的由 bridge 展开）、「空间名」= `text-field`（可空，不填按目录名）。面板不问第一句话、模型与 effort，都进了会话再说、再选。分区小标题用标准件 SectionHeader（indent 0）。底部「创建」= `primary-button`：没选放进哪、或新空间没填目录时不可点，提交中键里转圈。面板内不加分割线（总规矩 3）、不用状态色（总规矩 5）。在空间内页点开时默认选中那个空间。没建成只提示（AppToast「没能新建：<原因>」），面板和填的内容都留着；建成即关面板、直接进这条会话"
  text-action: "可点的一句次要文字（ui/Common.kt `TextAction`，「从个人文件夹开始」这类另一条路；报错与重试走 `error-card`）：13sp secondary，内距 12×8，按压裁进 6dp 圆角"
  primary-button: "整宽主按钮（ui/Common.kt `PrimaryButton`，抽屉底部用）：全圆浅底黑字 semibold 14sp、内距纵 13；不可点时玻璃胶囊 + tertiary 字；提交中键里 12dp 转圈、不可点、照旧浅底黑字"
  folder-picker: "选 Mac 上的文件夹（ui/FolderPicker.kt，folder-picker，2027-01-02 用户定「应该加一个选择文件夹的功能」）：新建会话面板里点「浏览 Mac 上的文件夹…」后，同一个抽屉换成的一页，高度与面板相同、也用 `SheetFrame` 摆（一级一级走、来回切换时抽屉不伸缩）。顶上 `chat-header`：返回（系统返回键同义，回到填好的面板）+ 这个文件夹的名字（个人文件夹 / 整台 Mac）+ 路径（个人文件夹缩写成 ~）。中间是行：第一行「上一级」（到顶就没有），下面每个子文件夹一行——`glass-pill` 材质 + `confirm-choice` 圆角全宽、内距 12×12、行间 6、18dp secondary 图标 + 13.5sp primary 名字 + 16dp tertiary ›；没有子文件夹 = `empty-card` 横条「里面没有文件夹」，太多时末尾写「太多了，只列了前 N 个」。底部固定 `primary-button`「选这个文件夹」= 选屏上这个。往里点时原来那级先留着，超过 0.3 秒才换骨架（`skeleton`，行只描边不铺玻璃底，不然灰条看不见）。打不开：原来那级留着、上面一条 `error-card` 横条（原因 + 重试）；头一次就打不开则这条居中，下面另给「从个人文件夹开始」（`text-action`）"
  session-info-sheet: "会话信息抽屉（session-info 02，ui/chat/SessionInfoSheet.kt）：点会话页头部或输入框下面状态行的右半边弹出的底部抽屉（`app-sheet`）；标题「会话信息」14sp semibold primary；下面逐行键值：左 13sp secondary 标签、右 13sp primary 值（靠右，单行省略；「用过的技能」可折至 3 行，项目与分支 2 行），行上下 info-row 内距，不加分割线（总规矩 3）。行序：模型（模型 · effort）/ 项目（目录名）/ 分支 / 上下文（「73%（730k / 1M）」，窗口未知只给已用）/ 总 token（「24.5M（输出 170k）」，输入含缓存）/ 压缩次数（为 0 不出）/ 会话时长（「27 小时 35 分」）/ 缓存命中（一位小数百分比）/ 缓存到期（钟点，过了写「已过期」）/ 权限模式（中文名；跳过所有确认时值用 err 色，见总规矩 5）/ 后台（「N 个在跑」，为 0 不出）/ 用过的技能（按首次出现「tdd · grilling」）。取不到的项整行不出、不留空行；bridge 那几项头一次还在取时，Agent 已有的几行下面接几行骨架（`skeleton`），取到换上、取失败换成 `error-card` 横条「其余几项没取到」（带「重试」；手上有上一次的结果就留着，不出卡）。行规则是纯函数 `chat/SessionInfoRows.kt`"
  model-switch-sheet: "切换模型与 effort 的弹窗（model-effort-picker 03 / 04，ui/chat/ModelSwitchSheet.kt）：点状态行左边的「模型 · effort」弹出的 `app-sheet`（照内容高）；标题「模型与 effort」14sp semibold primary，下面一行 11.5sp secondary 说明「换模型会重读全部上下文；选的模型和 effort 也会成为新会话的默认。」，有确认卡时换成原因并整体不可点。逐行单选（`glass-pill` + `confirm-choice` 圆角全宽、内距 12×14、行距 3dp；名字 14.5sp，选中 = 名字与记号转 tint，记号 = `radio-mark`）：四个系列的最新版，当前模型不在其中时最前面多一行、名下写「当前」且不可点。点一下就换、不用再按确认；在换的那行记号换成 16dp tint 转圈、其余行不可点；没换成退回原值，那行名下写原因（11.5sp secondary）；发出了但确认不了写「已发送，未确认」。换成后弹窗留着。可选项在取时摆骨架（`skeleton`），取不到出 `error-card` 横条带「重试」。模型行下面是 `effort-slider`"
  effort-slider: "分档滑动条（同文件 `EffortSlider`，model-effort-picker 04）：M3 `Slider`，一档一个停靠点，手势与停靠点照库自带的，只把滑块与已选轨道上 tint；上面一行「Effort」14sp semibold（在换时后面跟 12dp tint 转圈；读不到当前档位写「当前档位未知」），下面一行档位名 11.5sp secondary 均分、当前那档 tint。只列当前模型支持的档位（当前模型不在可选之列时整条不出）。松手才换，松在原档不换；换模型途中、有确认卡时不可拖。再下面按需 11.5sp secondary：「已发送，未确认」、「max 只对当前会话有效」、没换成的原因（滑块退回原档）"
  session-action-sheet: "长按会话卡片的面板（ui/SessionActionSheet.kt）：承载与外形用 `app-sheet`。先是会话标题 14.5sp medium，下面两行选项「置顶 / 取消置顶」「关闭标签页」（`glass-pill` + `confirm-choice` 圆角全宽、内距 12×14、行间 6dp）。关标签页不可撤销，再点一层确认：标题「关闭标签页？」+ 13sp secondary 逐行写会结束什么（标签页里几个终端、各是什么、谁正在回复、子任务数、是否连空间一起关）+ 等宽两键「取消 | 关闭」（`glass-pill` 全圆，关闭字色 tint，同 confirm-panel 的两键）。问内容时是骨架屏（`skeleton`）；关闭途中两键换成一颗写「正在关…」的键（微光、不可点）。子会话里的普通程序长按没反应（置不了顶，也没有自己的标签页）"
  user-rail: "会话页左缘指示条（ui/chat/UserRail.kt，手机与 pad）：一句你说过的话一条短横线（含还没落盘的「发送中 / 等待中」；队友 / 子代理消息、任务结果、定时、系统提示不算），从上到下按先后排，整列在对话区里竖向居中；不到 2 条不出；整段会话都列：还没载入的那些由 Mac 打开会话时给目录（编号 + 开头几十个字，2027-01-01 用户定），点了先把历史一次补到那句再跳，等的时候顶部出「正在加载历史消息…」、又点了别的就改去那句、自己滑开 / 回了底部 / 发了话就不跳了（历史照样接上），没补到 Toast 说一声、原地不动；旧版 Mac 不给目录时只列已载入的。当前那一轮（停在底时是最后一句，不在底时是可视范围顶上那一行所属的那句；按着滑时是手指指的那句）= 12×2dp text-primary，其余 6×2dp text-tertiary；左缘内距 4dp、常距 12dp、放不下压到 6dp、再放不下只画当前附近一段，外面还有的那一头 4 条由淡到实（透明度 0.25 / 0.5 / 0.75 / 1）；整列高不超过对话区的 60%。压在列表上、不占排版。触摸带 28dp 宽、只占指示条的高：点一下跳到最近那条；按住 0.2 秒或上下滑时右侧浮出那句话开头（单行截断，`glass.veil` + `glass.stroke` 裁 `rounded.pill`，13sp）、每换一句轻震一下，松手跳到浮出来的那句，滑出带外接着往更早 / 更晚数；先横向动的、带外起手的不管（系统返回手势照常）。跳 = 让那句话停在可视范围顶上，远的先瞬移到跟前再滑最后一段（这是「无动画」的例外），系统关了动画就直接到；跳走就不再跟底，真到了底才接着跟（差一点点到底也不往下贴，不然会把那句顶出去）。每条读屏读作「跳到：<开头>」，键盘聚焦到的那条同样变长变亮"
  confirm-panel: "挂起确认时的底部确认卡（盖住 Composer，会话页私有；chatv2 04 票起，stateless-bridge 11 改盖住）。工具权限（stateless-bridge 10）= ⚠ 标题「<agent 名> 想执行 <工具>」（agent 显示名，agent-adapters 02）+ 说明（text-primary，可空）+ 入参摘要（等宽 text-secondary）+ 作答失败提示（`error-card` 横条）+ 等宽两键「拒绝 | 批准」（玻璃胶囊 `glass-pill` 全圆，批准字色 tint）；选择题见 `question-panel` 行；认不出的内容只显「去 Mac 处理」（读屏兜底已于 2026-12-02 移除；zcode 只通知变体已随 zcode 支持移除 2026-11-23）；手机上答不了的提问（omp 的提问是一张表单，agent-adapters 09）= ⚠ 标题「<agent 名> 在问你」+ 表单的纯文字原文（12sp text-secondary、行距 18sp，超高同选择题内滚）+ 11sp tertiary「这道题手机上答不了 · 去 Mac 回答」，没有作答键"
  question-panel: "选择题卡（stateless-bridge 11，AskUserQuestion）：确认卡同停靠位同外形（Sheet 底 + confirm-panel-top），⚠ 标题「<agent 名> 在问你」（agent 显示名，agent-adapters 02）；每题 = header 用 Tag 小签（多选加 11sp tertiary「可多选」）+ 问题（13sp text-primary）+ 选项行（`glass-pill` 材质、`confirm-choice` 圆角全宽，单选 ○/● 多选 ☐/☑，label 13.5sp semibold + 说明 11.5sp secondary；选中 = 记号与 label 转 tint）+ 自由文本框（`glass-pill` 材质、`confirm-choice` 圆角，占位「或者直接输入…」）；选项与文字互斥；分页一次一题（2026-11-24 真机验收用户拍板），多题时标题行右端「‹ 1/2 ›」翻页（12sp secondary 页码，箭头两端置灰，按压裁进 `confirm-choice`）；单题超 `question-scroll-max` 内滚；底部全宽键（`glass-pill` 全圆胶囊）非末题 =「下一题」（本题答了 tint 才可点），末题 =「提交」（每题都答了 tint 才可点，否则 tertiary）；作答失败提示同 confirm-panel。omp 的提问（agent-adapters 09）落在同一张卡上、只有一题：问题下面可带一段说明（`context`，omp 让模型写进表单的决策依据，12sp text-secondary、行距 18sp，段落之间空行；没有不出）；没有选项的题是填空（只有文本框，占位「输入你的回答」）；填空只收英文、数字、空格与 ` - = [ ] ; ' , . / \`（omp 的原生框只接得了这些键），别的字服务端拒掉，原因照服务端的话显示在作答失败提示里（见 confirm-panel 的「作答失败提示」，同 `answer_*` 前缀的几种结局）"
  scan-frame: "扫码取景框（扫码页私有）：居中 260dp 方形区域 + text-primary 色四角描边（臂长 14%·3dp），框下 `error-card` 横条；相机权限被拒 = `error-card` + 「手动输入」"
  widget: "Android 桌面小部件（RemoteViews，xml 镜像 token）。**结构 = 固定顶栏 + 可滚动行列表**（ListView + `WidgetListService` 数据源；2026-12-03 用户拍板「改为滚动」，替掉按格子高度裁定行数与「未展示」计数行——起因是 2×1 只画得出前 2 行、其余会话连提示都没有）：4×2 与 2×1 同一份布局，格子多高都滑得到全部会话，底部露出半行即「可滑」的提示；行距 = 列表 divider 6dp（ListView 不认 item 的 layout_margin）；列表底内距 6dp 且 clipToPadding=false（滑到底时末行距底边 6dp，滑动中从底边裁）；根布局 clipToOutline（滑到边缘的行按容器 16dp 圆角裁）；刷新 = 文字键（text-secondary，按压 = 全圆裁形涟漪 `widget_text_button`）。行卡 = RowCard（行题 text-primary、行副标题 text-secondary），点行 = 点击模板（必须 FLAG_MUTABLE，行上的 fill-in 补终端名）直达会话；顶栏数据时刻、空态文案一律 text-secondary（顶栏报快照的绝对时刻：在线「更新 20:58」、跨天带日期「更新 12-02 23:50」——不用相对年龄「刚刚 / N 分钟前」：RemoteViews 不会自己重绘，相对年龄只在重绘那一刻成立，会一直挂着「刚刚」；2026-12-03 用户反馈「widget 一直显示老数据」后改掉）。**连不上 = 清空报错、不留旧数据**（2026-12-03 用户拍板：Tailscale 被杀时小部件应该为空、应该报错；旧的「离线保数据、只标离线」作废）：刷新 Worker 拉取失败、或 app 前台连不上超过 8 秒（宽限，免得打开 app 时闪一下错误）→ 行列表清空，正文「连不上 Mac · 点「刷新」重试」，顶栏红点「离线 · 上次 HH:mm」（上次成功的时刻；从没成功过只写「离线」）；离线快照的行恒空（`markWidgetOffline` 单点写入，`displayedRows` 只认在线快照）——承载正文的位置不用 text-tertiary（黑底上对比度仅约 3:1；android-widget 06 票真机反馈「黑底黑字看不清」）；容器底 = `glass.veil`（90% 黑 + 16dp 圆角，行卡浮其上）——顶栏 / 空态直接落在容器上，容器太透会被浅色壁纸冲淡（原为黑 45%，白壁纸上 text-secondary 对比度仅约 1.2:1；2026-12-03 用户反馈「透明背景看不清文字」后提到 90%，白壁纸上约 6.3:1，StatusWidgetTest 钉住 ≥ 4.5:1）"
  floating-glyph: "玻璃浮动钮（Common.kt `FloatingGlassButton`，moshi-parity 02）：压在内容之上的**次级**圆形按钮——悬浮玻璃材质（glass.veil 底 + glass.stroke 描边，同悬浮 Tab 栏 / 「加载更早」胶囊），spacing.floating-glyph 36dp 全圆，里面一枚 spacing.floating-glyph-icon 18dp secondary 色图形；主按钮仍走 `fab`（浅底黑字，总规矩 4）。触达分层同 `fab`：外层最小交互尺寸（48dp）的触达层自己 clickable，内层视觉圆画按压反馈、裁进圆（总规矩 7）；调用方 padding 量的是视觉圆。现只有会话页「跳到底部」钮在用（HerdrIcons.JumpToBottom = AndroidX Rounded.VerticalAlignBottom）"
  jump-to-bottom: "会话页「跳到底部」钮（moshi-parity 02，对标 Moshi 的 jump-to-bottom control）：列表不贴着末尾时（`TailFollower.atLatest` 为假）在消息区右下浮出一颗 `floating-glyph`（视觉圆距右缘 jump-bottom-end 16、距底 jump-bottom-inset 10，压在列表渐隐之上、不占排版）；点一下瞬移回末项尾部并恢复跟底（`TailFollower.returnToTail`，无动画），之后新内容照常贴底；贴底时不出。无障碍读法「跳到底部」"
  activity-pill: "活动 pill（ui/chat/ActivitySheet.kt `ActivityPill`，moshi-parity 07，对标 Moshi 右上角的 activity pill）：会话页头部标题右边（chat-header 的 `trailing` 槽）一颗玻璃胶囊（`glass-pill` 全圆，内距 10×5）——机器人图形 14dp secondary + 在跑的数（12sp semibold primary）；这条会话有在跑的事（`Agent.tools` > 0，子代理与后台命令）才出，空闲会话头部不放。点开 `activity-sheet`"
  activity-sheet: "「在跑的事」面板（ui/chat/ActivitySheet.kt `ActivitySheet`，moshi-parity 07）：承载与外形用 `app-sheet`，标题「在跑的事」14sp semibold。先列直接子会话——每行子会话类型图标（agent = 机器人 / 普通程序 = 终端，14dp tertiary）+ 名（13sp primary，单行省略）+ 四态状态标记（compact），整行可点、按压裁进 `rounded.child-row`，点了打开那条会话并收起面板（agent 进会话页、普通程序进只读终端画面，同列表卡片的分法）；bridge 报的在跑的数扣掉还在回复的子会话还有剩时，末行「另有 N 个后台命令在跑」（终端图标 + 13sp secondary；命令本身协议里没有逐条，只给计数）。内容是纯函数 `chat/SessionActivity.kt`（`activityFor`），带测试"
  inline-diff: "行下的内联改动（ui/chat/WorkRows.kt `InlineDiff`，moshi-parity 06，对标 Moshi Patch 卡展开的红绿块）：改动类工具的行（`showsInlineDiff`：Edit / Write / apply-patch 等且已落盘）点一下在行下展开、再点收起（无动画；箭头读「展开 / 收起」而不是「查看详情」）。展开时按调用号取一次详情（`ToolDetailProjected`），只画改动段（`inlineDiffSections`：kind = Diff 的段，按先后）——等宽 md-caption 刻度 secondary 色，代码块底（md-card）+ 发丝边框（md-border）+ md-code-frame 圆角裁形、内距 10，限高 tool-group-max 内滚（只在溢出侧有 12 的边缘渐隐）；逐行着色同工具详情页（加 md-success、删 md-danger、`@@` tint）；缩进同思考块正文（thinking-indent）。取的时候同一个框里摆几行骨架（`skeleton`）；拿不到是 `error-card` 的横条（带「重试」，不自动重试）；详情里没有改动段时只剩末行。末行「完整详情 ›」（13sp tint，可点、按压裁 6dp）开整屏 `tool-detail`"
  collapsible-group-header: "可折叠分组的标题行（ui/InboxScreen.kt `CollapsibleGroupHeader`，moshi-parity 05，照 Moshi 的 WORKING / DONE / ARCHIVED 段头）：分组小标题的刻度与缩进（SectionHeader 同款：11.5sp tertiary、左缩进 34、上距 18 下距 8），行末条数（11.5sp tertiary）+ 6 间距 + 展开箭头（16dp tertiary，收起 ExpandMore / 展开 ExpandLess）；整行可点，按压裁进 `rounded.child-row`；无动画，展开收起瞬切。收起时这一组不放卡片。现在只有「已归档」一组是可折叠的（`SessionCardGroup.collapsible`），默认全收起、页面存活期内记着展开过哪些（`rememberExpandedGroups`，旋转不丢）"
  long-press-copy: "长按复制（ui/chat/WorkRows.kt `Modifier.longPressCopy`，moshi-parity 03，对标 Moshi Chat View 的长按消息）：按住 AI 正文或用户气泡的文字，把原文（markdown 不转义；用户气泡各段文字按空行接起来）复制进剪贴板，Toast「已复制」（同工具行）。只认长按——不占点击、不画按压底、不进「可点」语义；按住期间一动超过触容差就被列表滚动接手（算取消），提前抬起也算取消。**挂在 markdown 的段落 / 标题 / 列表项文字自己身上**（`MarkdownContent` 的 `longPressCopyText`），不挂外层：带链接的段落里 Text 自带的链接点按处理会先把整段的按下消费掉，所以识别器不要求「按下未被消费」；**按在链接上不复制**（用排好的版面查按下位置落在哪个字、在不在链接范围里，链接归 Text 自己处理）。「展开全文」行、工具行、重试这些可点件不在段落里，各管各的。一次性探针核过六种情形（纯正文 / 含链接段落的链接外 / 链接上 / 点一下链接 / 展开全文行 / 气泡正文），按规矩不加库测试"
---

# herdr chat DESIGN.md

视觉与交互的**单点规范**。当前只有 Android 跟随本表，桌面小部件也照它（2026-11-28 拍板：`ios/`
维持最小闭环、不跟新功能）。
改 token = 改本表 + `Theme.kt`（或 iOS 对应）同一个 commit。

## 总规矩（照 pulse 惯例，2026-11-20 用户连续反馈后立）

1. **新 UI 一律优先组装 §Components 标准件**（Common.kt + RowCard.kt）；
   标准件覆盖不了的形态，**先补本表再造，不私开同义新件**。
2. **卡片底色统一 `surface-row`**——不用底色区分强调；强调只靠分组位置 + 状态点。唯一例外：嵌在面板 / 抽屉里、压在正文上的报错卡与空白卡横条用 `surface-emphasis`（它们底下的面已经接近 `surface-row`，同色看不出边界）。
3. **不用分割线**——分组靠留白 + SectionHeader。
4. **tint 只做点缀**（勾/spinner/链接），不大面积铺；主按钮一律浅底黑字，次级按钮与选项一律玻璃胶囊（`glass-pill`，2026-12-02 用户拍板）。
5. 状态色只用在 ≤8dp 的小点与圆环、用量进度条（`UsageBar`：账户用量小条、用量页的窗口条、会话页输入框下面的上下文条，同一套分档；会话卡的上下文用量自 moshi-parity 04 起画成同分档的 `context-ring`，不走 UsageBar）、用量页额度用完的警告行与用完窗口的百分比（err，session-info 03）、会话页状态行里用到 80% 起的额度（err，`composer-status`）、会话信息抽屉里「跳过所有确认」的权限模式值（err，session-info 02）、报错卡的警告图标（err，`error-card`）、以及胶囊 Inbox 格的「需要你」计数角标（`tab-badge`）上。会话页消息件有几处例外，
   照 T3 Code：失败的工具用 `md-danger`（图标 40% 透明度 + 11dp 的 ✕）、「已复制」用 `md-success`
   文字；工具调用详情（`tool-detail`，2026-12-03）里失败段的小标题用 `md-danger`，改动段加的行用 `md-success`、删的行用 `md-danger`、
   `@@` 行头用 tint——它们是 `md-*` token，不是列表状态色。`tools-badge-*` 是浅橘专用色，也不占状态色。
6. **身份色**（identity-palette）只用于 space 头像底与会话卡第二行行首的身份点（`identity-dot`，moshi-parity 04 起）——区分实体用的稳定色
   （同名同色，hash 取色），不是状态色；头像配白字。
7. **交互态裁形**（2026-11-21 用户拍板）：按压/选中的反馈必须裁进组件圆角——
   可点组件 `clip(shape)` 先于 `background`/`clickable`（或直接用 `Surface(onClick=…)` /
   标准件，自带裁形）；直角反馈盖在圆角卡上 = 违规。全 app 按压反馈由 `HerdrTheme` 统一用
   无噪点、无扩散动画的 `press-overlay` 替代 M3 默认波纹（去 Android 12+ 系统 sparkle 雪花纹，
   同步对齐无动画纪律）。
8. **加载两种，报错有报错卡，空白有空白卡**（2027-01-02 用户定；前一天定的「能用骨架屏的地方尽量用骨架屏」并在这条里）：
   - **加载 = 骨架屏或浮动提示，没有第三种**。内容还没到 → 骨架屏（`skeleton`），照真内容的样子占位，不留空白；内容已经在屏上、只是在补或更新 →
     浮动提示（`loading-toast`），内容不动；还没有内容、又要等好几秒得说清在等什么（新建的会话等 Claude Code 启动）→ 骨架屏上再浮一颗提示。不再有整页转圈。
   - **报错 = 报错卡（`error-card`）**，摆在内容本来该在的地方：出了什么事 + 原因或怎么办 + 能重来就给「重试」。整区出错用大卡；面板、抽屉、内联位置与压在正文上的用横条。
   - **空白 = 空白卡（`empty-card`）**：这里没有什么 + 怎么才会有。确实没有才用它——没连上、没取到是报错，不能说成「暂无」。

   骨架不能一直闪：等不到就换成报错卡（列表连接中最多 10 秒，全 app 共用一只表 `chat/ListWait.kt`，换页不重新计时）。
   这三样说的是一块内容的状态。一个动作的状态跟着动作走：进行中按钮自己变（「正在关…」「提交中…」、键里转圈）；没成就标在那一件上
   （没发出去的气泡、图片框里的碎图），没有地方可标的用 `AppToast`（「没能置顶」「没能新建」）。

## 风格依据

Grok（xAI app）的简洁语法：纯黑底、大间距、16-22 圆角、AI 输出无气泡容器
（secondary 色纯文本流区分 AI，不用小标）、仅用户消息有容器。定稿原型：
`prototype/hifi-grok.html`（含落地对照表）；竞品参考：`prototype/refs-gallery.html`
（R7 needs-you 分组、R9 扫码配对等结论）。

**会话页消息样式照抄 T3 Code 手机端**（2026-11-28 用户拍板：markdown 各组件、工具调用
展示、颜色与字号刻度以 `t3code/apps/mobile` 为准，先只做 Android）。两边主色系几乎一致
（纯黑底、近白前景），底色沿用本表；T3 的卡片 / 边框 / 链接 / 弱化色单列为 `md-*` token。
这一条覆盖上文「AI 输出用 secondary 色区分」——会话页 AI 正文改用 primary 色 16sp。

## Components

- **RowCard**（`ui/RowCard.kt`）：行卡壳 = surface-row 底 + 16 圆角 + 36dp 头像 +
  统一内外距。空间行消费（`S.rowCard`；设置页「断开连接」2026-12-02 起改 `glass-pill`）；`dim=true` 置灰（空空间）。
  **加新列表行先想它。**按压反馈裁形已修（总规矩 7 存量清理，ui-press-state 01 票）。
- **SessionCard**（`ui/SessionCard.kt`）：会话列表行（Inbox / 空间详情 / pad 左列共用，
  session-card-v2），同 `S.rowCard` + `C.Surf` 卡壳，内含左中右三栏（每行单行省略）、左侧上下文环（`ContextRing`，moshi-parity 04 起换掉空间头像）、
  第二行行首身份点、右侧四态状态标记
  （未读 = 完成且 `turn > seen`，以 8dp 绿色实心点表达，头像白点与状态短字已移除；不另设组、同组内未读在前）、
  浅橘圆形 tools 角标、圆角竖折子会话区。原底部 3dp 上下文用量进度条已撤。
- **ContextRing**（`ui/SessionCard.kt`）：会话卡左侧的上下文环，见 frontmatter `context-ring`。
- **FloatingGlassButton**（`ui/Common.kt`）：玻璃浮动钮（次级），见 frontmatter `floating-glyph`；会话页「跳到底部」在用（`jump-to-bottom`）。
- **ActivityPill / ActivitySheet**（`ui/chat/ActivitySheet.kt`，moshi-parity 07）：会话页头部的活动 pill 与「在跑的事」面板，见 frontmatter `activity-pill` / `activity-sheet`；内容 = 纯函数 `chat/SessionActivity.kt`。
- **SessionInfoSheet**（`ui/chat/SessionInfoSheet.kt`，session-info 02）：会话信息抽屉，见 frontmatter `session-info-sheet`；头部可点见 `chat-header`。
- **UsageChip / UsageScreen**（`ui/InboxScreen.kt` / `ui/UsageScreen.kt`，session-info 03）：账户用量小条与用量页，见 frontmatter `usage-chip` / `usage-page`。
- **UsageBar**（`ui/UsageBar.kt`）：用量进度条标准件——`context-bar-track` 底轨 + 按比例填充、按用量分档上色。用量小条、用量页、会话页输入框下面（`composer-status`）三处共用（会话卡上原是第四处，moshi-parity 04 起换成 `ContextRing`），尺寸与是否全圆由调用处的 Modifier 给；不再私写「轨道 + 填充」两层 Box。同文件 `rememberTickingNow`：按时刻算的显示（剩余时间、已重置）用的本地钟；Inbox 的归档 10 分钟线也跟着这只钟走。
  显示规则（认得哪些窗口、重置已过按 0%、剩余时间与用完警告的写法）是纯函数 `chat/AccountUsageModel.kt`，带测试；分档配色与上下文进度条共用 `usageToneFor` / `ContextTone.color()`。
- **SearchEntry / SearchField**（`ui/SearchScreen.kt`，parity-1-discover 04）：搜索框两形态，见 frontmatter `search-box`。
  搜索页 = 返回钮 + 输入框 + 两组结果（SectionHeader「会话」= SessionCard，Inbox 同序摊平不带组标题；「空间」= SpaceRow），
  两组都空时 `empty-card`「没有匹配的会话或空间」。过滤是纯函数 `chat/SessionSearch.kt`。
- **TopSlotHost / TopBanner**（`ui/TopBanner.kt`，parity-1-discover 05）：根布局顶部全局插槽与横幅，见 frontmatter `top-banner`。
  触发 / 抑制 / 替换是纯函数与小状态机 `chat/Banner.kt`（`bannerFor` / `BannerGate` / `TopSlot`），带测试。
- **SpaceAvatar**（`ui/Common.kt`）：36dp 空间头像（身份色底 + 首字），会话卡与横幅共用；认得出的 agent 种类叠 AgentBadge（agent-adapters 02，横幅不叠）。
- **AgentBadge**（`ui/Common.kt`）：agent 小角标，见 frontmatter `agent-badge`。
- **HarnessLogo**（`ui/Common.kt`）：harness 品牌图形（品牌色原样、不带底），见 frontmatter `harness-logo`；会话页经 chat-header 的
  `harness` 槽放在标题块最左边、跟标题同一行。**ComposerStatusLine**（`ui/chat/ComposerStatusLine.kt`，见 frontmatter
  `composer-status`）是输入框下面的状态行，内容 = 纯函数 `chat/SessionStatus.kt` 与 `usageBriefsFor`。
- **adapter-notice**（`chat/AdapterNotice.kt` + ChatScreen 消息区居中占位）：会话页看不到内容时的报错卡，见 frontmatter `adapter-notice`；「版本旧」不走它，走 `AppToast` 进入时提示一次（`outdatedModsNotice`）。
- **SpaceRow**（`ui/SpacesScreen.kt`）：空间行，Spaces 页与搜索页共用，见 frontmatter `space-row`。
- **ScreenHeader / SectionHeader / DotLabel / Tag / IconBadge / SegmentedChoice / ToggleSwitch**（`ui/Common.kt`）：
  见 frontmatter。SectionHeader 间距单点 18dp（历史三处 20/16/24 不一致已收编）；
  SegmentedChoice = 单选分段钮（frontmatter `segmented-choice`，2026-12-02）。
  同文件 **Fab**（浮动操作按钮）与 **GhostField**（文本输入框）见 frontmatter `fab` / `text-field`（new-space-and-session 03）。
  （SourceBadge 已随 zcode 支持移除，2026-11-23。）
- **会话页消息件**（`ui/chat/` 与 `ui/markdown/`，出现第二个调用方再抽）：
  MarkdownContent + MdCodeFrame（见 frontmatter `markdown` / `md-code-frame`）、
  ToolLogGroup / ToolLogRow（`tool-log`；跨消息合并逻辑 = `chat/displayBlocks`，呈现规则
  与可见性过滤 = `chat/ToolPresentation.kt`，均为纯函数带测试）、ThinkingBlock
  （`thinking-block`）、NoticeRow（`notice-row`，`ui/chat/NoticeRow.kt`）、BlockMetaLine（`block-meta`，`ui/chat/BlockMeta.kt`）、UserBubble（见「会话页」）、ComposerBar（一体化输入容器，chatv2
  01 行为 + 容器形）、ConfirmPanel（blocked 时盖住 Composer，chatv2 04 票）、ConnState。
- **ToolDetailPage**（`ui/chat/ToolDetailPage.kt`，tool-detail）：工具调用详情页，见 frontmatter `tool-detail`；入口是 `tool-log` 的行。
- **UserRail**（`ui/chat/UserRail.kt`）：会话页左缘指示条，见 frontmatter `user-rail`。
- **SkeletonArea / SkeletonBar / SkeletonText / SkeletonCodeLines**（`ui/Skeleton.kt`）：骨架屏标准件，见 frontmatter `skeleton` 与总规矩 8；同文件 `SessionListSkeleton` / `SpaceListSkeleton` 是两种列表的骨架。
- **ChatSkeleton**（`ui/chat/ChatSkeleton.kt`）：第一次打开会话的骨架屏，见 frontmatter `chat-skeleton`。
- **ErrorCard / EmptyCard / CardArea / LoadingToast**（`ui/StatusCard.kt`）：报错卡、空白卡、整区居中的容器、浮动加载提示，见 frontmatter `error-card` / `empty-card` / `loading-toast` 与总规矩 8。
- **AppSheet / SheetFrame**（`ui/AppSheet.kt`）：底部抽屉，见 frontmatter `app-sheet`；底部抽屉都用它。
- **ModelSwitchSheet**（`ui/chat/ModelSwitchSheet.kt`，model-effort-picker 03 / 04）：切换模型与 effort 的弹窗，见 frontmatter `model-switch-sheet`；其中 `EffortSlider` 见 `effort-slider`。
- **SessionActionSheet**（`ui/SessionActionSheet.kt`）：长按会话卡片的面板，见 frontmatter `session-action-sheet`。
- **RadioMark**（`ui/Common.kt`）：单选记号，见 frontmatter `radio-mark`。
- **TextAction**（`ui/Common.kt`）：可点的一句次要文字，见 frontmatter `text-action`。
- **PrimaryButton**（`ui/Common.kt`）：整宽主按钮，见 frontmatter `primary-button`。
- **FolderPicker**（`ui/FolderPicker.kt`，folder-picker）：选 Mac 上的文件夹，见 frontmatter `folder-picker`；入口在新建会话面板。
- **CreateSessionSheet**（`ui/CreateSessionSheet.kt`，new-space-and-session 03）：新建会话面板，见 frontmatter `create-session-sheet`；入口是列表页的 **Fab**。

## 组件组织（对照 Now in Android 官方范式，2026-11-21 引入）

官方样例 Now in Android 的 designsystem 分 `theme / component / icon` 三包，上一层
core:ui 放跨 feature 组合件。映射到本仓（单 module）：

1. **三层归位**：token（`ui/theme/Theme.kt`）→ 标准件（Common.kt / RowCard.kt）→
   组合件（屏私有，如 ToolLogGroup/ConfirmPanel）。新件先归层再动手。
2. **包装而非重绘**：新标准件优先包装 M3 官方组件（如 `Surface(onClick=…)` 自带
   裁形与无障碍语义），保持官方 API 习惯面；官方没有的形态才用 Foundation 自绘，
   自绘必须 `clip(shape)` 先于 `clickable`（总规矩 7）。存量自绘件补裁形即可，不重写。
3. **图标集中**（= NIA 的 NiaIcons）：`ui/HerdrIcons.kt` 收口全部图标，组合代码里
   不散落 glyph 字符串；存量文字图标（✋/⋯）在下次动到所在屏时迁移。图标全在
   `ui/IconVectors.kt`（33 枚，从 AndroidX 图标库转写来的路径数据，与库里原来那一枚逐节点相同；2026-12-20 立，moshi-parity 02 加了第 32 枚 VerticalAlignBottom，folder-picker 加了第 33 枚 Folder）。
   **不引任何 Material 图标库**：全量库 material-icons-extended 有 10660 枚、约 24 MB 代码，
   material3 本身也不带图标库；要加图标就往 `IconVectors.kt` 里搬那一枚。
4. **标准件带 Preview + 截图回归**（2026-11-21 起升级）：每个标准件配 `@Preview` 变体
   （dim / identity 色 / 长文本），Roborazzi 把 Preview 自动变截图测试——基线入仓
   `app/src/test/resources/roborazzi/`，`testDebugUnitTest` 默认 verify（改坏即红）；
   重录 = 删对应 png 后跑 `recordRoborazziDebug`。（取代此前「以 Preview + 真机代之」表述）
5. **拆 module 的触发条件**：标准件被第二个 app/模块消费（widget、未来桌面端）时
   才抽独立 Gradle module（= NIA 的 core:designsystem）——现在不拆。

## 交互模式

- **IA（定稿 B）**：底部三 Tab Inbox / Spaces / 设置；首启未配置 → 引导页；
  Inbox 顶部没有筛选 chips 行（看板分类 2026-12-01 整体删除，「全部 / 置顶」与列表里的置顶分组重复）。
- **Inbox 分组序**：需要你（blocked/error，blocked 在前）→ 置顶 → 回复中 → 空闲 → 完成 → 已归档。
  前五组全部直显；置顶条目不重复进状态组。**「已归档」（moshi-parity 05，照 Moshi 的 decay）**：完成的会话
  完成至今超过 10 分钟且已读就沉进去（没看过的完成留在「完成」等你看；stateSince 取不到的不归档；规则是纯函数
  `chat/Grouping.kt` 的 `isArchived`，带测试），组内最近完成的在前；这一组默认收起、标题行带条数与箭头
  （`collapsible-group-header`），点开才放卡片。归档只是列表里的收起，不关会话、不改标签。桌面小部件
  （`widget/WidgetState.kt` 的 `widgetRows`）按同一分组序摊平、不带组标题，所以已归档的会话在小部件里
  排在最后而不是消失——小部件没有折叠态，排在末尾就是它的「收起」。
- **会话页**（消息样式对齐 T3 Code 手机端）：AI = 无气泡、全文宽文字流，primary 色
  16sp；块级流（working 末条为进行中的纯文本，两段式渲染）；**打字光标**见 `components.streaming-cursor`
  （mods-live-channel 07 加回：2026-11-28 撤掉旧光标是因为它单独占一行、不贴文字末尾，消失时机只能挂会话状态；
  现在亮灭与落点照投影层给的光标，贴在最后一个字后面）。用户消息 = 靠右
  气泡（md-user-bubble 底、20 圆角、最大宽 85%），文字按 markdown 渲染（保留换行），总高达到 352dp 才
  折叠（露 176dp、底部渐隐 +「展开全文」行；展开后下面是「收起」）。工具调用 = 工作日志（`components.tool-log`）；
  思考 = 思考块；工具调用按「工具调用」设置过滤。
  **每块的时间**（message-time，2026-12-19 用户要「每条信息都应该有时间展示」）：会话页每一块下方靠右一行微标注，
  写这一块的时间，每轮最后一块后面再跟 turn 耗时签（`components.block-meta`）。时间取自 Mac 会话记录里这一条的
  时间戳（协议早就带了，此前只用来算耗时）；正在生成中的块没有时间，落盘后出现。
  **加载更早**（2026-12-02 用户反馈改自动）：
  滑到顶部附近（距顶 ≤ 2 块）自动拉取更早一页（`HistoryProjected`，带最上面那条的编号），加载中固定在消息区顶部居中悬浮一颗遮蔽胶囊
  「正在加载历史消息…」（`loading-toast`；出来了至少留 0.8 秒——一页常常一眨眼就回来，闪一下看不清；不占列表槽位、不挤压消息、
  压在滚动正文之上仍清晰可读）；更早的消息从上面补进来后视口严格停在原消息原位不动（既不跳顶、
  也不被 `FollowListTail` 拉回底部；按 key 追踪原位，翻页从整份投影里往前取、没有跨页合并，`ui/chat/HistoryPager.kt`），
  用户自行继续往上滑看更早历史。
  **重开不丢画面**（2027-01-01 用户反馈：锁屏回来老是转圈、看到一半的位置没了）：同一条会话重开——锁屏 / 切后台
  回来、断线重连、从列表再点进来——消息一直留在屏上，不清屏、不转圈；新内容到了按编号接上（翻出来的更早消息也留着）。
  离开时停在底部的跟到最新，其余原地不动；从列表点进来的落在最新一条。超过 1 秒还没更新成，消息区顶部悬浮
  「更新中…」胶囊（外形同「加载更早」），没更新成换成 `error-card` 横条「没更新成」（带「重试」）。整区的加载态只剩第一次打开（骨架屏，`components.chat-skeleton`；点进去的第一帧就是它，不先闪上一条会话或「空会话」，`ui/ChatSnapshot.kt`）；
  会话内容全换了（`/clear`），或离开期间新增超过 200 条、接不上了，才重新落到末尾。
  **头部单行**：返回 + 标题（单行省略）。
  **进入即落在最新一条**（2026-11-28 真机反馈：不要从顶部动画滚下来）：列表初值就是
  末块，不经过滚动调用；滚到底时末块完整露出在渐隐之上（`spacing.chat-list-bottom`）。
  已完成的末块比屏幕高时停在该块开头——列表初值的固有行为，不是拍板结果，待定。
  **跳到底部**（moshi-parity 02，对标 Moshi）：往上翻离开末尾后消息区右下浮出一颗玻璃浮动钮（`jump-to-bottom`），
  点一下瞬移回末尾并恢复跟底；贴底时不出。**长按复制**（moshi-parity 03）：按住 AI 正文 / 用户气泡复制原文
  （`long-press-copy`）。**活动 pill**（moshi-parity 07）：头部标题右边有在跑的事时出一颗（`activity-pill`）。
  **进行中的正文**（mods-live-channel 03，2026-11-30）：Mods 实时上报、还没写进会话文件的那一段，
  接在列表末尾，与正文同字体同色，走同一条流式分段渲染（已闭合块 Markdown、末块纯文本）；还没出字
  的块不占位，空闲时没有空的进行中区域。末项是进行中的块时落在它的**尾部**（新片段从底下长出来），
  内容每变一次列表就瞬移到底部预留之上（无位移动画）；用户往上翻后不再拉回，松手时末项底下藏着的
  不超过 `spacing.follow-slack`、或自己翻回底部才继续跟；自己发消息、重发时回到末尾
  （`ui/chat/TailFollow.kt`）。落盘取代、回复结束都不挪动正文。
  **进行中的思考**（mods-live-channel 05，2026-12-01）：进行中的块用落盘后那条正式消息的同一个
  组件画——思考 = `thinking-block` 的进行中态（一开块就占位：思考正文为空时只有带微光的「思考中」一行，
  本机 Opus 5.5 / Sonnet 5.5 都是这样；有正文时先露至多 4 行思路），落盘后收成「已思考」。
  **你说的话的占位**（message-model 05）：占位由 bridge 的投影层出、多设备一致，手机只在发送
  请求返回前临时显示自己那句（这期间投影层同文的「发送中」占位先到时不出第二条，一个本地占位挡一句）。发送中 = 普通用户气泡；回复中途说的、Claude 还没接收的 = `user-bubble-waiting`（调灰 +
  「等待中」）。占位一律挂在列表最末尾——Claude 正在写的正文与单独一行的光标之后；被接收（插入 / 转成下一轮）后从末尾
  消失、正式气泡出现在它真正的位置；在 Mac 上撤回的立刻消失。
  **工具卡片**（mods-live-channel 06，2026-12-01）：工具一开始执行就出卡（`tool-log` 的行：真正的工具名定图标，
  标签是与历史同一套规则的一句话说明），按「跨消息合成一簇」与同一次回复里已落盘的工具并成一组；进行中的卡
  即「在跑」（不看会话状态），单张时整行带微光、成组时组头显示它；落盘后换成正式的那张（同一行、同一组），结果
  回填（失败 = ✕；Code Mode 下成功的调用预览为空——点那一行看完整详情，`tool-detail`）。模型调的 REPL / Poll 外壳不出卡。
  **说完了与被打断**（mods-live-channel 07，2026-12-02）：回复进行中末尾有打字光标（`components.streaming-cursor`），
  投影层报说完了就停。被打断时已经显示的半截（正文、思考、工具卡）留在原处，直到下一轮开始（你的下一句、新的回复）
  才撤；其间迟到落盘的正式消息原位换掉它（打断后的工具卡约 1 秒后换成「失败」的正式卡）。留下的思考显示「已思考」。
- **字体大小**（设置页，2026-12-02）：一行——左 label「字体大小」，右 `segmented-choice` 四档（小 0.875× / 标准 1.0× / 大 1.15× / 特大 1.35×）；
  用户同日否掉逐行打勾的单选（「选择应该是 toggle button」）。并排放不下时（窄屏 + 大字号，含系统字号放大）改成
  label 在上、分段钮靠右在下（`SettingsScreen` 私有的 `LabelControlRow`），不挤坏控件；已知边界：360dp 宽 + 系统 2.0× + 特大时
  分段钮本身比整行还宽。下面一张 `surface-row` 圆角预览卡以 `md-body` 正文刻度实时预览；
  切档即刻在顶层 `HerdrTheme` 全局生效（见 typography `font-scale`）、写 `bridgePrefs` 持久化。
- **工具调用**（设置页，对齐 T3 Code 的 ToolCallVisibility，默认「全部」）：
  一行，同「字体大小」——左 label「工具调用」，右 `segmented-choice` 四档，下面灰字只说明选中的那一档
  （2027-01-01 用户问「为什么工具调用没有用切换组件」，逐行打勾撤掉、档名缩短）。分段钮比「字体大小」那条宽一点：360dp 宽的屏上标准字号就会换成上下两排，再叠系统 1.3× + 特大时最后一档会被截断。
  全部 / 精简（逐条隐藏，只留进行中与失败的）/ 隐藏（只藏工具调用，思考
  保留）/ 仅回答（每一轮只留该轮最后一次工具调用之后的 AI 文本，用户消息照常）。
  审批、提问、失败提示是独立面板，始终显示。
- **保持屏幕常亮**（设置页「屏幕」分组，moshi-parity 01，对标 Moshi 的 Keep Screen On）：一行滑动开关
  （`toggle-switch`，同用量页「提醒」行），缺省关。开着时配对后的整棵树挂 `keepScreenOn`——列表页与
  会话页都不熄屏，手机支在键盘边当状态板用；引导 / 扫码期间不挂，离开 app 或切后台照常。写 `bridgePrefs` 持久化。
- **设置页整页可滚**：内容超过一屏，整页可滚、页尾留 `glass.list-clearance`（同列表页）。
- **输入栏占位符**：idle =「发一句话 · 输入 / 选命令」——手打 `/` 搜索命令的提示（`+` 开面板 browse 全量，见「输入栏范式」）
  （2026-11-28 真机反馈：输入栏上方的引导胶囊撤掉）；其余态见「已工作计时占位符」。
- **输入栏范式**（2026-11-21 真机反馈三轮拍板，grokbot 对齐；chatv2 01 行为 + 容器形
  2026-11-22 结合落地；2026-12-02 补齐 blur 与 `+` 命令入口，同日按用户反馈改定）：**一体化容器**——+ / 输入 / 发送嵌在同一个 24 圆角 glass-pill
  容器内（不是三个独立按键）。三个元素**单行时垂直居中**：两侧按键与输入框同高（38dp，`+` 不再额外撑 48dp 触达——触达由 `clickable`
  向外扩展，不占布局），行底对齐；多行生长时两侧按键贴底（= 贴着输入框的最后一行）。发送键三态见下。
  **左侧 `+` 开 / 关命令面板，只切面板、草稿一个字都不动**（用户 2026-12-02 定「往输入框里加 `/` 很蠢」——面板开关是独立状态，
  不靠往草稿写字符来表达）：点 `+` = **输入框先进入聚焦态（键盘弹出）**再开 / 关面板（2026-12-03 用户定「点击 + 应该 composer focus 状态」）。
  `+` 开的面板列全量、**不拿草稿当过滤词**（草稿是写给 Claude 的话），不跟草稿联动；
  **面板只在输入框聚焦时开着——输入框一失焦就关**（2026-12-03 用户定「composer blur 这个浮动窗口也关闭」）：`+` 开的那次随失焦收掉、
  不自己回来；手打 `/` 的草稿还在，重新聚焦就再出现。面板开着时 `+` 图标转 **primary 色**（不用 tint——2026-12-03 用户定「`+` 不要蓝色」），
  关着时 secondary。想搜索 skill 就手打 `/`（那是用户自己输入的，照旧按草稿过滤、闭合后退场）。面板里点选 =
  命令拼在草稿最前面、用户已写的字跟在后面。两来源行为一致。
  **命令面板是同一个胶囊的上半截**（用户 2026-12-02 定「面板必须和 Composer 等宽，不能像两个毫无关系的组件」）：
  面板开着时容器向上长出面板——面板在上、输入行在下，中间一条 1dp 发丝线（与描边同色 `glass.pill-stroke`），
  整体仍是一个 `input-field` 圆角 + `glass-pill` 材质的胶囊，左右边距不变（16dp）；面板内距与输入行同款 5dp，
  面板行与 + / 输入 / 发送 那一行左右同宽。面板关着时就是单行胶囊，外形不变。
  确认卡 / 选择题卡不在此列——它们是盖住 Composer 的另一种交互，仍是 Sheet 底停靠卡。
  **输入框外面做任何操作都失焦**（用户 2026-12-02 定「像 html 一样」）：手指在输入框以外**一按下**就清除输入框焦点并收起软键盘
  ——点、滑、长按都一样，不看抬起、不看移动距离（`ui/Common.kt` 的 `blurOnPress` 标准件；挂顶栏、消息区、底部面板，
  pad 双栏再挂整个左栏——左栏搜索页显示时关掉，它有自己的输入框）。标准件不消费事件，子元素的点击、长按复制与列表滚动照常。
  发送（含失败重试）后同样失焦；发送失败照常走「占位 Failed + 重试」路。
- **等待状态统一**（2026-12-02）：全 app 只留两套清晰语义——① **会话内处理等待**：**优先光标**（用户 2026-12-02 定）——
  打字光标（`components.streaming-cursor`）是「Claude 在回复」的主表达，光标在画时**不叠**任何等待行；光标够不着的空档才用
  复用 `tool-log` / `thinking-block` 同款微光工作行（`WaitingReplyRow`「等待回复…」）兜底，挂在列表末尾，一旦实际内容
  （思考 / 工具 / 进行中正文）出现自然让位。判定（`chat/showWaitingReply`）：以投影层给的「在回复」
  （`replying`）为准——一轮结束 / 被打断后即使会话状态还是 working 也不再挂，不看会话状态；发送在途（Sending）与你说的话的
  占位不看它、立刻显示（刚点发送那一两秒投影层还没报在回复）；有挂起确认卡、末条发送失败时不显示。用户气泡不再单独显静态
  「发送中…」，只在失败时标红重试；确认卡作答后进入「提交中…」禁用态（微光）防弱网连点。
  ② **页面 / 面板加载态** = 骨架屏（总规矩 8，`components.skeleton`；第一次打开会话 = `components.chat-skeleton`）；新建会话等启动时骨架上再浮一颗 `loading-toast`。
- **发送键三态**（chatv2 01 票，2026-11-22 拍板）：`idle=发送 / working+空草稿=停止
  （点击=打断）/ working+有草稿=发送（语义=排队，两端 harness 自带，协议零改动）`；
  草稿 per-terminal 持久化（进程重启存活）；回复中途发的那句是等待中占位（`user-bubble-waiting`），
  不另带排队小标。
- **已工作计时占位符**（chatv2 01 票）：working 期间输入框占位符 =「已工作 Xs · 继续
  输入将排队」（计时入占位符不加独立行，2026-11-22 grill 拍板；blocked 让位等待确认
  文案）；idle 即隐；断连重连不归零——服务端 stateSince=状态迁移时刻（锚），手机只做
  now-锚渲染，锚缺失（旧 bridge）退化为纯排队提示不显计时。
- **看板分类已删**（2026-11-21 先撤手机手设；2026-12-01 用户定整套删除）：协议 `Agent.index`
  reserved，Inbox 筛选 chips 与 AgentRow 的分类小签一并移除；Herdr 本身没有这个概念。
- **确认（blocked）**：blocked 以服务端挂起的确认（prompt）为准，不看 agent.state
  （stateless-bridge 10）。**确认卡盖住 Composer**（2026-11-24 真机验收用户拍板，推翻 chatv2 04 票
  「停靠 Composer 上方、输入栏常驻」）：挂起期间底部只有确认卡（`confirm-panel-top: 26dp` 顶圆角，
  工具权限见 `confirm-panel` 行、选择题见 `question-panel` 行），输入栏与停止键都不显示；草稿
  per-terminal 持久化，卡撤后原样回来。交互态裁形照总规矩 7；作答后卡片等服务端 resolved 才撤
  （任一端先答，其余设备随之撤卡）。
- **Spaces**：一列全部空间（含 0 agent，置灰沉底）；点进空间内列表（复用 Inbox
  分组 + tab 号序）。
- **`/` 命令面板**（2026-12-03 切 Mods）：草稿以 `/` 开头（无空格段）或点 `+` → 候选列开在输入坞同一个胶囊的上半截
  （见「输入栏范式」：与 Composer 等宽同材质，不是独立 Sheet；blocked 让位确认卡）。清单直接来自 Claude Code Mods
  `$.command.list()`（`CommandsService.List` 按终端读取），保留 Claude 原生顺序全量列出不截断；每行左端一枚来源图标徽（`icon-badge`）、
  右端一枚来源胶囊小签（`tag` 的胶囊形态）
  （`builtin`→`内置`、`plugin`→`插件`、`user`→`技能`、`mcp`→`MCP`）；过滤 = 前缀>子串；**点选 = 补全名字不提交**
  （参数补完手动发）；失败 = `error-card` 横条、没有命令 = `empty-card` 横条，都可点重试。**清单按会话上报**（命令随会话而异），所以空态提示必须点名「这条会话」：
  「这条会话还没上报命令清单：在它的终端里敲 /reload-plugins，几秒后点刷新」（2026-12-03 实锤——写成「需装 Mods」会让用户去拨 Mods 开关、
  在别的会话里重载）。
- **快捷 chips 行（收藏胶囊）已删**（2026-12-03 用户拍板删除）：不再在输入栏上方显示收藏胶囊行，面板条目不再长按收藏。

## 交互纪律

- **无动画**（2026-11-20 用户拍板）：页面/Tab/列表变化一律瞬切瞬变，不加任何转场与位移动画；HorizontalPager 仅作状态保持容器（userScrollEnabled=false）。
  豁免只有两处：会话内「在处理」的动效——打字光标 1 秒一闪（`components.streaming-cursor`）、等待态文字微光（工作日志进行中行、「等待回复…」与确认卡「提交中…」，一道亮带扫过文字，照 T3 Code；骨架屏上是同节奏、淡得多的一道，`components.skeleton`）及 `loading-toast` 与提交键里的转圈；
  以及点指示条跳到某句话时的最后一段滑动（`components.user-rail`，2026-12-26；系统关了动画就直接到）。其余照旧。

## Do's and Don'ts

- ✅ 空间/终端数等弱信息用 secondary 小字；❌ 不给它们彩色
- ✅ 未知/无值安静留空；❌ 不写「未知 / —」占位
- ✅ 主按钮浅底黑字；❌ 蓝底大按钮（tint 沉淀给系统层）
- ✅ 次级按钮 / 选项用玻璃胶囊 `glass-pill`；❌ 再新开 Surf2 实心按钮（2026-12-02；报错卡 / 空白卡的横条是卡不是按钮，键只是右端那个 tint 字）
- ❌ 不加分割线、不给强调组换底色（2026-11-20 两次拍板否决）
- ✅ 按压/涟漪被圆角裁住（clip 先于 clickable / 用标准件）；❌ 直角反馈盖圆角卡（2026-11-21）

## 已知偏差（重构时收编，不新增）

- BridgeClient.State→色 的 when 映射在 InboxScreen 与 SettingsScreen 各一份（2026-11-21 review 发现，重构时收 Common.kt）
- rounded 内联值待逐票迁入 `S`（已收：row-card 16dp、avatar 12dp、child-row 6dp、confirm-panel-top 26dp（ConfirmPanel / 选择题卡；命令面板 2026-12-02 起并入输入坞，改走 input-field）、confirm-choice 14dp 与 tag 7dp（stateless-bridge 11）；CTA 16dp 等仍内联——新代码不新增内联，存量动到时迁入）
- ConnState 可改为 DotLabel 变体（颜色映射不同，暂保留）
- 自写 markdown 渲染器（`ui/markdown`）的已知缺口：不支持任务列表勾选框与数学公式；
  图片只显示 alt 文字；内联 HTML 剥标签、HTML 块原样显示；语法高亮是单遍线性扫描的
  近似（按语言只切换注释符，只认五类 token），不是语言感知的解析；AI 消息的软换行渲染成
  空格（照 T3）——中文段落里的单换行不会另起一行，行尾两个空格才是硬换行；用户消息保留换行
- 与 T3 Code 的两处刻意的差：字体仍是系统字体（T3 用 DM Sans）；表格单元格按 T3 用
  正文字号 16sp，窄屏偏挤
- iOS 端（07 票）接入 **token 层**：ios/HerdrChat/App/Theme.swift（颜色/圆角/
  状态点映射，纯黑底 Grok 风）；**排版刻度（sp→pt 映射）与组件细节（row-card
  骨架、描边小签全参数、气泡收角）留 UI 完整票**——07 是协议迁移最小闭环，
  token 之外的不完整遵循以本条豁免，完整对齐立票后删本行
