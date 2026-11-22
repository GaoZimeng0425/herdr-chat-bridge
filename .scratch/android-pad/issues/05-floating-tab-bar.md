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

**Status:** ready-for-agent

- [ ] 主 Tab 页：悬浮胶囊 Tab（glass 拟态、选中 chip 语言、图标+文字）、列表穿行其下
- [ ] 三主列表 bottom clearance（最后一项不被胶囊遮住、可点）
- [ ] 聊天消息列表 fadingEdges（top 对头部、bottom 对输入栏/停靠卡）
- [ ] DESIGN.md 组件+token 同 commit；Roborazzi 基线（胶囊+穿行效果）录制 verify 绿
- [ ] 装机给用户调视觉（glass 强度/胶囊高度/边距均为 token 可调）；既有单测全绿
- [ ] pad 02 票面补「1280 左栏胶囊=同款标准件」
