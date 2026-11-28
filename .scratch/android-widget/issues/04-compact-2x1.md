# 04: 2×1 紧凑尺寸小部件

Status: in-progress（2026-11-28，feature/widget-compact）

**What to build:** 桌面小部件在 4×2 之外再加一个 **2×1** 尺寸（用户 2026-11-28 拍板；
2026-11-21 否掉的是 4×1，不冲突）。桌面选择器里是独立条目「Herdr 状态（小）」，
与 4×2 同构（方案 A「同构 Inbox」）：顶栏（在线点 + 数据年龄 + 刷新）+ **最急一行**
（Inbox 序第一条：需要你 → 置顶 → 回复中 → 空闲 → 完成）+ 折叠计数行
（「未展示 · 需要你 N · 回复中 N · 其他 N」）。点行直达、点刷新、空态三态文案全部同源。

1. **第二个 provider**：`CompactStatusWidgetReceiver`（继承现有 receiver，行为零新增）+
   `res/xml/widget_info_compact.xml`（2×1、不可缩放）+ manifest 注册。
2. **渲染按尺寸参数化**：`WidgetSize`（receiver + 布局 + 行预算）单点登记尺寸；
   `WidgetRenderer` 同一套 bind 按预算截行，`push` 对桌面上摆着的每种尺寸都更新。
3. **周期任务存亡看全部尺寸**：`onDisabled` 原来无条件撤周期——两种尺寸共存时
   删掉一种会误停另一种的 15min 兜底；改为「两种都不在桌面才撤」。

**Blocked by:** 无

**Done when**

- [ ] `testDebugUnitTest` 绿：2×1 只出首行、其余折叠进计数；4×2 四行行为不变；
      数据推送同时更新两种尺寸；只删一种不撤周期、全删才撤
- [ ] `spotlessCheck` + `assembleDebug` 绿
- [ ] 真机：小部件列表出现「Herdr 状态（小）」且是 2×1；摆放后在线出首行 + 计数、
      离线保数据、点行直达、点刷新；与 4×2 共存时删掉其一，另一种照常刷新

**Out of scope**

- 2×1 内按高度自适应多行 / 可缩放（先固定一档，要再说）。
- 选择器预览图（`previewLayout`）——与 4×2 保持同一待遇，不单独做。
