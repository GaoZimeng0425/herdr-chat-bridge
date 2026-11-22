# 05: 悬浮玻璃胶囊 Tab 栏 + 全列表渐隐统一

**What to build:** 2026-11-22 用户真机反馈拍板（原话：「tab 切换需要改，现在有点丑，改成胶囊
形状，不贴底部和左右，有些 liquid glass 效果，列表可以从底下穿过，就好像胶囊悬浮在
list 上一样，list 底部要留出空隙，不能滑到底被胶囊盖住点不到，1280 宽屏也使用相同
的胶囊」）：

1. **主 Tab 栏改悬浮胶囊**：NavigationBar（贴底贴左右）→ 底部居中悬浮胶囊——不贴底
   （距底 14dp）、不贴左右；liquid glass 拟态（半透明黑 veil + 1dp 白描边 + 顶部高光，
   纯黑底上真 blur 不可见故先拟态，不满意再引 Haze 库做真 backdrop blur）；选中项沿用
   chip 语言（浅底黑字胶囊）；列表内容可从胶囊下方穿行（胶囊悬浮于列表之上）。
2. **列表底部留隙**：三个主列表（Inbox/Spaces/SpaceInner）contentPadding bottom 加大
   到胶囊高度+底距+余量（≈84dp）——滑到底最后一项可完整滚出胶囊区域、可点。
3. **聊天消息列表也挂渐隐**：ChatScreen 消息 LazyColumn 挂 fadingEdges（03 票曾判
   「不挂」，用户明确推翻——最新在底也要淡出融入输入区；顶部对着头部标题行）。
4. **1280 双栏同款**：pad 02 票左栏底部 [Inbox|Spaces]+⚙ 胶囊行改用同款 floating-tab-bar
   标准件（本票只在 02 票面补记，不在本票实施）。

**DESIGN.md 同步（先补表再造）**：components.floating-tab-bar + token（glass-veil /
glass-stroke / tab-bar-bottom / list-bottom-clearance）同 commit。

**Blocked by:** 无（压 pad 03 渐隐标准件已并）

**Status:** done（2026-11-22，merge 2b33770；两轴评审 CHANGES_NEEDED→返修后过 @0bea03e。
已装真机，**视觉刻度（veil/高度/底距）待用户反馈微调**——全部是 token）

- [x] 主 Tab 页：悬浮胶囊 Tab（glass 拟态、选中 chip 语言、图标+文字）、列表穿行其下
  （FloatingTabBar 标准件；返修补 Role.Tab 无障碍 + Icon cd=null 防双读）
- [x] 三主列表 bottom clearance（最后一项不被胶囊遮住、可点）（16→88dp =
  glass.list-clearance）
- [x] 聊天消息列表 fadingEdges（top 对头部、bottom 对输入栏/停靠卡）（推翻 03 票
  「不挂」判断——用户拍板，ChatScreen 注释+DESIGN.md 双注记）
- [x] DESIGN.md 组件+token 同 commit；Roborazzi 基线（胶囊+穿行效果）录制 verify 绿
  （glass token 段 + floating-tab-bar 行 + Theme.kt GlassVeil/GlassStroke 同 commit；
  FloatingTabBarPreview 基线已眼验：穿行/选中态/半透明全对；veil 69% 实值注记 +
  顶部高光省略理由——黑底上近不可见）
- [x] 装机给用户调视觉（glass 强度/胶囊高度/边距均为 token 可调）；既有单测全绿
  （131 tests 绿；已装 1bef2518）
- [x] pad 02 票面补「1280 左栏胶囊=同款标准件」（main f3a834a 先行落）
