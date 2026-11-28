# 04: 2×1 紧凑尺寸小部件

Status: done（2026-11-28 合并 main，merge 49921af；两轴评审两轮已过；真机眼验留用户）

**What to build:** 桌面小部件在 4×2 之外再加一个 **2×1** 尺寸（用户 2026-11-28 拍板；
2026-11-21 否掉的是 4×1，不冲突）。桌面选择器里是独立条目「Herdr 状态（小）」，
与 4×2 同构（方案 A「同构 Inbox」）：顶栏（在线点 + 数据年龄 + 刷新）+ 行卡（Inbox 序：
需要你 → 置顶 → 回复中 → 空闲 → 完成）+ 折叠计数行（「未展示 · 需要你 N · 回复中 N · 其他 N」）。
点行直达、点刷新、空态三态文案全部同源。

1. **第二个 provider**：`CompactStatusWidgetReceiver`（继承现有 receiver，行为零新增）+
   `res/xml/widget_info_compact.xml`（2×1，竖向可缩放同 4×2）+ manifest 注册。
2. **行预算跟格子高度走**（实施中由「按尺寸写死行数」改掉，见下方实施记录）：两种尺寸共用一份布局；
   `WidgetSize`（receiver + launcher 没报高度时的默认行预算：4×2 = 4、2×1 = 1）单点登记尺寸；
   `WidgetRenderer` 真实 inflate 量高，裁定「出几行 + 计数行留不留」，**行数优先**：从满预算往下取
   装得下的最多行数；同一行数下计数行留得住就留；连一行都放不下也只出一行（不带计数）。不截断。
   launcher 报的是高度范围（下限≈横屏格子、上限≈竖屏格子）→ 横竖屏各渲染一份
   （`RemoteViews(横屏, 竖屏)`），由 launcher 按当前方向取用，两边都不截断也不浪费。
   launcher 报了新尺寸（`onAppWidgetOptionsChanged`）即重排；同一高度范围重复回报去重。
   共用布局的年龄/计数行加 `ellipsize=end`：2×1 窄幅下不再被「刷新」硬裁；4×2 正常宽度下触发不到。
3. **周期任务存亡看全部尺寸**：`onDisabled` 原来无条件撤周期——两种尺寸共存时删掉一种会误停
   另一种的 15min 兜底；改为「两种都不在桌面才撤」。

**Blocked by:** 无

**Done when**

- [x] `testDebugUnitTest` 绿（`StatusWidgetTest` 20 条）：2×1 尺寸未知时默认只出最急一行、其余折叠进计数；
      按高度增/减行且不截断（降行保计数 / 多一行胜过计数 / 一行加计数都放不下只出一行 /
      连一行都放不下也只出一行，各有用例）；横竖屏各按各的高度、只报上限时按上限裁定；
      推送对每种在桌尺寸各更新一份、按各实例高度定预算；高度范围变了即重排、原样重复回报不重复重排；
      只删一种尺寸不撤周期、全删才撤；2×1 已注册为小部件 receiver
- [x] `spotlessCheck` + `assembleDebug` 绿（全仓 196 条单测含截图守门全绿；`--rerun-tasks` 强制真实执行）
- [ ] 真机：小部件列表出现「Herdr 状态（小）」且是 2×1；摆放后按格子高度出行数（手机一格约一行、
      pad 大格多行）、离线保数据、点行直达、点刷新；**4×2 在你手机上装得下四行仍是四行**，
      装不下则减行不截断（原来是第四行被裁）；**旋转到横屏再转回来，两个方向都不截断**
      （这是只有 Robolectric 证据的新行为）；与 4×2 共存时删掉其一，另一种照常刷新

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

**评审后的两处实质改动**

- **横竖屏各一份。** 首版只按高度下限裁定，而下限≈横屏格子：竖屏（主用方向）会按横屏的矮格子出更少
  行（手机 4×2 竖屏放得下 3 行却只出 2 行）。改为 `RemoteViews(横屏那份, 竖屏那份)`。
- **兜底收进 `WidgetRenderer.push`。** push 现在会真实 inflate/量高，可能抛异常；原来只有 receiver 兜了，
  `AppViewModel` 的前台协程没兜，一旦抛就带崩 app。现在读快照失败 / 渲染失败都在 push 里留痕不抛。
- 其余：去重键改为完整的高度范围 + 字体缩放（`onDeleted` 清表）；`installedWidgets` 直接带 ids 不再查两遍；
  预算候选拉平、`fits` 直接收 `Budget`。

**修掉的原有隐患（红测试实证）**

- `onDisabled` 无条件撤周期：桌面还有 4×2 时删掉 2×1，周期刷新被判 `CANCELLED`（期望仍 `ENQUEUED`）。
- `onUpdate` 里 `goAsync()` 的返回值按平台契约是 `@Nullable`，原来直接 `.finish()`；改空安全。

**Robolectric 测试要点（后续写 widget 测试直接用）**

- 行预算靠量高，字体度量必须是真的：`@GraphicsMode(NATIVE)` + `qualifiers = "w411dp-h915dp-xxhdpi"`。
  默认模式下每行恒定 41px，量出来的高度没有参考价值。NATIVE 字体下自然高度：顶栏+内距 29dp、每行 65dp、
  计数行 22dp。
- `shadow.createWidget` 会走真实生命周期（`onEnabled` → Worker），WorkManager 要先
  `WorkManagerTestInitHelper.initializeTestWorkManager`（test-only 依赖 `androidx.work:work-testing`）。
- `AppWidgetManager.updateAppWidgetOptions` 在 Robolectric 里同真机：先存尺寸再派发
  `onAppWidgetOptionsChanged`（回调里的重排是异步的）；别再手动调回调，否则一次变两次、两个重排抢先后。
- 同一布局的更新是原地 `reapply`：视图实例不变，没显式设置的文字保留旧值——断言要看可见性/当次设置的文案。
- 横竖屏两份里拿横屏那份：`RemoteViews.getLandscape()` 是隐藏 API，应用侧拿不到；用
  `RuntimeEnvironment.setQualifiers("w915dp-h411dp-land-xxhdpi")` 切到横屏再 `apply`（限定符顺序：方向在密度前）。
- PackageManager 能确认「receiver 在 manifest 里且带 `APPWIDGET_UPDATE` 过滤器」（Robolectric 把
  receiver 放在 `ResolveInfo.activityInfo`），但不解析 receiver 的 meta-data →「meta-data → 2×1 描述文件」
  只能真机 `dumpsys appwidget` 核对。
- 快照 DataStore 是进程级单例，测试间会互相漏；每个测试开头 `widgetStore.edit { it.clear() }`。
- 读 gradle 测试 XML 报告前先删旧报告——否则编译失败时会读到上一轮的陈旧报告（本次踩过）。
- 「不会发生」类断言要靠变异验证站住：去重守卫那条首版断言了原地 reapply 不会清的旧文字，
  去掉守卫照样绿，改成断言可见性才真红。

## 评审记录（2026-11-28，两轮）

**首轮**（`dd7dc23`）：两轴独立评审（Standards / Spec 各一个只读子代理）均 `APPROVED_WITH_COMMENTS`，
无硬违规、无缺失项。意见全部落实在 `82709d8`：见上「评审后的两处实质改动」与「其余」；另有规则措辞
改为与代码一致的「行数优先」（原文「减到一行才撤计数」不准确）、「连一行都放不下」用例补 `row0`
可见断言、`onDisabled` 用例把「触发时该 provider 的 ids 已空」的前提写明并断言。

**增量复审**（`82709d8`）：同一批评审员逐条核对——
- Standards：首轮 7 条全部判定已解决；新提两条 P2——读快照的兜底会吞协程取消、launcher 只报上限时
  把已知高度丢掉。
- Spec：三条处置全部已解决；对照更新后的规格无缺失、无蔓延；独立查证 Launcher3 `WidgetSizes.java`
  确认「下限≈横屏格子、上限≈竖屏格子」属实；新提一条 P2——真机清单补「旋转后两个方向都不截断」。
- 四条全部落实（`761aec8` + 本工单）：取消照常外传；只报上限按上限裁定（有用例，变异验证过）；
  真机清单补旋转；本节按实际结论回填。

## 真机核对（Pad，2026-11-28 17:25，只装包不碰屏幕——当时前台是别的 app）

- `dumpsys appwidget`：两个 provider 都在且 `zombie=false`。`CompactStatusWidgetReceiver` =
  `min=(28161x10241)`（即 110×40dp）、`resizeMode=2`（竖向）、`initialLayout=#7f0b0029`（与 4×2 同一份）；
  既有 4×2 实例（id=133）仍绑在原 provider 上。APK 内 `widget_info_compact.xml` 经 aapt2 核对：
  `targetCellWidth=2 / targetCellHeight=1`。
- 装包后 launcher 对既有 4×2 实例收到并应用了新版 RemoteViews（`LauncherAppWidgetHostViewState … applied
  RemoteViews reason=normal`），无崩溃、无「重排失败」日志。
- **挖出一个既有 bug**：同一次装包触发的 `RefreshWorker` 抛「multiple DataStores active for the same
  file: bridge.preferences_pb」——与 04 无关，自立 [05 票](05-worker-datastore-collision.md)。
- 留用户眼验：见上「Done when」第三条。
