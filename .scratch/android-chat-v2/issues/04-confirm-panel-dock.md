# 04: ConfirmPanel 停靠式改造——从替换输入栏到停靠其上方

**What to build:** blocked 时 ConfirmPanel 从「互斥替换整个输入栏」（ChatScreen.kt:169-171
else 分支）改为「停靠在输入栏上方的内联卡」，输入栏保留可见。依据：

- ZCode 注释明确该形态的理由——权限卡**必须与输入框共享 bottom dock**，渲染在外层会挤占
  下半屏（SessionPane.tsx:6534-6551）；权限卡预览复用工具卡渲染器，「和聊天区工具卡长得
  一样，只多选项」（PermissionDialog.tsx:862-875）。
- iOS 现状已是叠加式（ChatScreen.swift:105-110 bottomBar VStack 叠在输入栏上方）——
  Android 对齐 iOS，消除两端范式分叉的一支。
- 手机收益：blocked 时仍能打字备好下一条（配合 01 票排队语义），上下文不丢、通知感强。

实施要点：

- ChatScreen 底部区改 `Column { ConfirmPanel(可选)；输入栏(始终) }`；ConfirmPanel 沿用
  Sheet 底 26dp 顶圆角卡形态与选项按钮，交互态裁形照总规矩 7。
- blocked 时输入框**可编辑不可发**（2026-11-22 grill 拍板：占位符「等待确认中…」但仍可打字
  备好下一条草稿、确认完即发——衔接 01 票排话语义），发送键禁发，停止键分支保留（仍可打断）。
- 选项按钮从纯 Text 横排改 FlowRow 自适应换行（选项多时不再挤爆；iOS 已是 LazyVGrid
  自适应，对齐语义）。
- **DESIGN.md 修订**：交互模式表 135-143 行「blocked 时覆盖 Composer」条目改为「blocked
  时停靠 Composer 上方、输入栏保留禁发」，`confirm-panel-top: 26dp` token 不变，同 commit。

**Blocked by:** 无（可与 01 并行开发；**合并顺序 01 先、04 后**——同碰 ChatScreen 底部区域，
串行合并避免冲突）

**Status:** done（2026-11-22，merge c48cbc8；两轴评审 CHANGES_NEEDED→返修后过 @6498fac。
机器项全绿；blocked 真机形态留用户眼验）

- [x] blocked 真机：权限卡停靠输入栏上方、输入栏可见可打字、发送禁发停止可用；确认后卡
  消失输入栏恢复（结构 `Column{ConfirmPanel(可选)；ComposerBar(常驻)}`；blocked=
  Stop 键可打断+占位符「等待确认中…」+可编辑不可发（发送分支不可达）；**真机眼验留用户**，
  Roborazzi DockedConfirmPreview 已录已眼验：6 选项两行+草稿+停止键）
- [x] 选项 ≥5 个时 FlowRow 正确换行不溢出（Roborazzi verify）（FlowRow 3+3 两行换行；
  chip 按内容宽 padding + clip 先于 background 裁形（返修）；verify 过）
- [x] DESIGN.md 交互模式表条目更新与本实现同 commit；DESIGN.md 已知偏差清单里「确认面板」
  相关行同步（「确认（blocked）」条目改停靠式 + 旧形态注明废弃；token 行
  confirm-panel-top: 26dp 不变、token 表 confirm-panel 描述同步；偏差清单 grep 核过无
  确认面板相关行；组件行「覆盖 Composer」漏改由 Standards 返修补上——三处一致）
- [x] iOS 侧形态对照截图入档（两端同语义佐证）（**代码位对照入档**：
  ios/HerdrChat/Features/ChatScreen.swift:104-110 bottomBar =
  VStack{PromptCard(可选)；输入栏}，与 Android Column 同构；本机无 iOS 模拟器
  runtime（AGENTS.md 硬规则），**真机截图留用户 Xcode 连机补**——Spec 评审 P2
  返修时显式拍板此处置）

Further Notes（评审记入，后续票处理）：
- composerButton/composerPlaceholder 布尔参数簇（Standards P3 判断题）——两函数
  各 5 参，收敛为状态类型（Data Clumps/Primitive Obsession 雏形），下次动 Composer
  语义时顺带。
- blocked+failed 让位关系已定（blocked>failed，重试入口在消息列表 Failed 占位），
  05+ 票若引入更多占位符态，一并收进状态类型。

评审记录：Standards 轴 CHANGES_NEEDED（P2 DESIGN.md:104 漏改 + P3 chip clip 顺序/
测试分支序/参数簇）；Spec 轴 CHANGES_NEEDED（P2 iOS 截图未注明处置 + P3 头注释旧
描述/blocked-failed 组合误导/测试组合）。除参数簇留 Further Notes 外全部返修 @6498fac。
