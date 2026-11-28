# 04: 2×1 紧凑尺寸小部件

Status: code-done（2026-11-28，feature/widget-compact @ dd7dc23；真机眼验留用户）

**What to build:** 桌面小部件在 4×2 之外再加一个 **2×1** 尺寸（用户 2026-11-28 拍板；
2026-11-21 否掉的是 4×1，不冲突）。桌面选择器里是独立条目「Herdr 状态（小）」，
与 4×2 同构（方案 A「同构 Inbox」）：顶栏（在线点 + 数据年龄 + 刷新）+ 行卡（Inbox 序：
需要你 → 置顶 → 回复中 → 空闲 → 完成）+ 折叠计数行（「未展示 · 需要你 N · 回复中 N · 其他 N」）。
点行直达、点刷新、空态三态文案全部同源。

1. **第二个 provider**：`CompactStatusWidgetReceiver`（继承现有 receiver，行为零新增）+
   `res/xml/widget_info_compact.xml`（2×1，竖向可缩放同 4×2）+ manifest 注册。
2. **行预算跟格子高度走**（实施中由「按尺寸写死行数」改掉，见下方实施记录）：两种尺寸共用一份布局；
   `WidgetSize`（receiver + launcher 没报高度时的默认行预算：4×2 = 4、2×1 = 1）单点登记尺寸；
   `WidgetRenderer` 真实 inflate 量高，裁定「出几行 + 计数行留不留」——装得下几行出几行；装不下按
   「减行保计数 → 多一行胜过计数 → 减到一行还不够才撤计数 → 连一行都放不下也只出一行」让位，不截断。
   launcher 报了新尺寸（`onAppWidgetOptionsChanged`）即重排，同一高度重复回报去重。
3. **周期任务存亡看全部尺寸**：`onDisabled` 原来无条件撤周期——两种尺寸共存时删掉一种会误停
   另一种的 15min 兜底；改为「两种都不在桌面才撤」。

**Blocked by:** 无

**Done when**

- [x] `testDebugUnitTest` 绿（`StatusWidgetTest` 17 条）：2×1 尺寸未知时默认只出最急一行、其余折叠进计数；
      按高度增/减行且不截断（四条让位规则各有用例）；推送对每种在桌尺寸各更新一份、按各实例高度定预算；
      尺寸变化即重排、同高度不重复重排；只删一种尺寸不撤周期、全删才撤；2×1 已注册为小部件 receiver
- [x] `spotlessCheck` + `assembleDebug` 绿（全仓 193 条单测含截图守门全绿）
- [ ] 真机：小部件列表出现「Herdr 状态（小）」且是 2×1；摆放后按格子高度出行数（手机一格约一行、
      pad 大格多行）、离线保数据、点行直达、点刷新；与 4×2 共存时删掉其一，另一种照常刷新

**Out of scope**

- 格子里行数少于装得下的行数时，内容贴顶、余白在底（与 4×2 现状一致；要居中另议）。
- 选择器预览图（`previewLayout`）——与 4×2 保持同一待遇，不单独做。
- 极端组合（格子 < 94dp 且系统字号放大）下单行卡片底边仍会被裁——「至少出一行」的兜底，不再压缩行高。

## 实施记录（2026-11-28）

**方案变更：固定行预算 → 按格子高度定。** 出图量高后发现固定「一行 + 计数行」两头不讨好：
自然高度 ≈ 116dp（CJK 字体度量），手机一格约 110dp → 计数行被圆角底边裁掉，系统字号 130% 时整行消失；
pad 大格（约 400×230dp）→ 卡片贴顶、四成留白。同一个根因还解释了 4×2 的旧现象：230dp 高的格子里
第四行被截一半。所以改成 launcher 报多高就按多高裁定行预算，两种尺寸共用同一套规则和布局
（原计划单写的 2×1 布局文件撤掉不提交）；「2×1 不可缩放」的理由随之不成立，改竖向可缩放。

**修掉的原有隐患（红测试实证）**

- `onDisabled` 无条件撤周期：桌面还有 4×2 时删掉 2×1，周期刷新被判 `CANCELLED`（期望仍 `ENQUEUED`）。
- `onUpdate` 里 `goAsync()` 的返回值按平台契约是 `@Nullable`，原来直接 `.finish()`；改空安全，
  并给被 `runCatching` 吞掉的重排失败补了日志（排查时它藏过一次真实失败原因）。

**Robolectric 测试要点（后续写 widget 测试直接用）**

- 行预算靠量高，字体度量必须是真的：`@GraphicsMode(NATIVE)` + `qualifiers = "w411dp-h915dp-xxhdpi"`。
  默认模式下每行恒定 41px，量出来的高度没有参考价值。NATIVE 字体下自然高度：顶栏+内距 29dp、每行 65dp、
  计数行 22dp。
- `shadow.createWidget` 会走真实生命周期（`onEnabled` → Worker），WorkManager 要先
  `WorkManagerTestInitHelper.initializeTestWorkManager`（test-only 依赖 `androidx.work:work-testing`）。
- `AppWidgetManager.updateAppWidgetOptions` 在 Robolectric 里同真机：先存尺寸再派发
  `onAppWidgetOptionsChanged`（回调里的重排是异步的）；别再手动调回调，否则一次变两次、两个重排抢先后。
- 同一布局的更新是原地 `reapply`：视图实例不变，没显式设置的文字保留旧值——断言要看可见性/当次设置的文案。
- PackageManager 能确认「receiver 在 manifest 里且带 `APPWIDGET_UPDATE` 过滤器」（Robolectric 把
  receiver 放在 `ResolveInfo.activityInfo`），但不解析 receiver 的 meta-data →「meta-data → 2×1 描述文件」
  只能真机 `dumpsys appwidget` 核对。
- 快照 DataStore 是进程级单例，测试间会互相漏；每个测试开头 `widgetStore.edit { it.clear() }`。
- 读 gradle 测试 XML 报告前先删旧报告——否则编译失败时会读到上一轮的陈旧报告（本次踩过）。

**真机（Pad，2026-11-28）**：见下方「真机核对」。
