# herdr chat · logo concepts

四个互斥方向的 app logo 概念,共享一套纪律(token 全部来自 `DESIGN.md` / `Theme.kt`):
纯黑底 `#000000` · 扁平几何、无渐变无拟物 · **浅色结构体 `#F4F4F5`(反用主按钮「浅底黑字」的标志语言)+ 一颗 tint 点 `#7AB6FF`**。
状态色(#4ADE80/#FBBF24/#F87171)刻意不入标——状态语义留在 app 内的 ≤7dp 小点,进 logo 会稀释。
白底反色版规则统一:`#F4F4F5 ↔ #000000` 对调,tint 不变。

所有 SVG 按 **108×108 adaptive icon 网格**绘制,主体收在中央 **r=33 安全圆**(直径 66)内,
虚线可视化见 `preview.html`。每个概念附 `concepts/mono/` 单层 path 剪影——mac 菜单栏
template icon(fill 换 currentColor)与 Android 13 themed icon 直接可用。

对比一览(512 主图 / 48 launcher / 24 menu bar,黑底 + 白底反色双行):**`preview.html`**(SVG 全内联,双击即看)。

---

## A · bubble-bridge — `concepts/a-bubble-bridge.svg`

- **意象**:app 里唯一有容器的是用户气泡(22 圆角、右下 7dp 收角)。把这只浅底气泡的负形
  挖成一座桥拱:拱下通道 = 手机↔Mac 的连接,梁上一颗 tint 点 = 消息/agent 正在过桥。
  「对话」与「桥」用一个形说完,负形是记忆点。
- **adaptive 分层**:前景 = 1 条 evenodd path(气泡+桥拱)+ 1 颗 tint 点,主体最远角点
  32.25 < 33;背景层 = 纯 `#000000` 单色铺满(浅色 launcher 反铺 `#F4F4F5`、前景转黑)。
- **mono**:气泡+桥拱本就一条 path(单色变体省略 tint 点);24px 读作「带拱门的圆角块」,
  方向感不丢,菜单栏 template 与 themed icon 均成立。

## B · h-monogram — `concepts/b-h-monogram.svg`

- **意象**:H 的正视图就是吊桥——两座塔(竖舱)+ 一条桥面;桥面断开放两颗圆点,中间
  tint 点 = 信号正从一端渡到另一端。字母标是唯一被允许的文字形,且天然藏住「连接」意象。
- **adaptive 分层**:前景 = 双塔+双圆点一条 path + tint 点;全胶囊圆角,角点回缩后最远
  30.7;背景纯黑铺满。横梁圆点与塔做了 1 单位实体搭接——纯切点连接在 24px 会散架。
- **mono**:同一条 path(断口保留、tint 点省略),24px 下断口自然并拢读作纯 H;
  菜单栏与 themed icon 都稳。

## C · herd — `concepts/c-herd.svg`

- **意象**:herder = 牧人,但克制处理、不做吉祥物:两根圆柱是围栏闸门,点群成行穿过——
  中间 tint 点正过闸,两侧点是被引导的队列。「群点被引导成秩序」正是 Herdr 看板的价值。
- **adaptive 分层**:前景 = 双柱+两侧点一条 path + 中央 tint 点(与柱同宽 d10,形状家族
  一致);主体最远点 32.0;背景纯黑铺满。刻意不引入状态色:牧群不配色,秩序感靠结构。
- **mono**:双柱+三点并集一条 path,「点穿门」的行列节奏在 24px 仍可辨;template/themed
  直接用。注意别解读成均衡器滑杆——点是行进队列,不是旋钮(README 此处即防误读说明)。

## D · signal-dots — `concepts/d-signal-dots.svg`

- **意象**:把 app 自己的状态点语言放大成主体:一颗 tint 亮点(与 streaming cursor 同族色
  =「远处的 agent 活着」)拖出锥形轨迹,自左下向右上飞行——心跳、在途、信号到达。
- **adaptive 分层**:前景 = 彗星(点+尾)两条子路径 nonzero 并集,最远点 30.1;背景纯黑
  铺满。tint 面积 ≈ 画布 3%,守「tint 只点缀」纪律。
- **mono**:点+尾一条 path 成「逗号」剪影,24px 仍有方向感。四概念中唯一纯对角线构图,
  与 A–C 的正交结构拉开区分度。

---

## 工艺合规速查

- 安全区:主体最远点 A 32.25 / B 30.7 / C 32.0 / D 30.1,全部 < 33 ✓
- 最小特征 ≥ 2/108:A 梁带 8 · B 塔宽 9 · C 柱宽 10、点 r5 · D 尾中段 ≥ 4.8 ✓
- mono 剪影一层 path:A evenodd · B/C 子路径并集 · D nonzero 并集 ✓(`concepts/mono/`)
- 无渐变、无描边细线主体、无 emoji、无插画;无文字主体(H 为唯一例外)✓
- 小尺寸:48px / 24px 轮廓辨认已在 `preview.html` 与 qlmanage 双档目检通过 ✓
