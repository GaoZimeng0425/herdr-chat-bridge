# 01: 依赖接入 + 断点策略纯函数

**What to build:** 为双栏形态铺路：material3 adaptive 依赖进 version catalog（版本锁死并写明前置）；把「窗口宽度 → 双栏/手机」的断点策略和「策略 → scaffold directive」的选择器做成纯函数并配单测。本票不接任何 UI（消费者是 02），交付物 = 依赖解析通过 + 策略单测绿。

**Blocked by:** None（可立即开工）

**Status:** done（2026-11-22，merge 8031bb6；两轴 APPROVED @455d1c3，P3 小修 @44da66b）

- [x] version catalog 落 `adaptive` + `adaptive-navigation`，锁 **1.2.0**；条目注释写明：1.3+ 需要 compileSdk 37 + AGP 9.1（升 AGP 是独立前置票，本 feature 不做）（[versions] ref 惯例）
- [x] 断点策略纯函数（如 `padLayoutMode`）：唯一断点 840dp——839→手机、840→双栏、600→手机（边界全覆盖）；断点值引用 window-core 常量（Expanded 下界），不散落字面量（`WIDTH_DP_EXPANDED_LOWER_BOUND`；paneScaffoldDirectiveFor 复用 padLayoutMode 单点判断）
- [x] directive 选择器：双栏态用真实 WindowAdaptiveInfo 算 directive；手机态**用 compact 假 info 算**（跳过 scaffold 默认的 Medium 半宽双栏——spec 拍板「600 就跟手机一样」）（**实证修正**：adaptive 1.2.0 raw Medium 本就单栏（测试注释钉住），「半宽双栏」是旧版/未覆写行为；compact 强制保留=语义自持不随库版本阈值漂移——spec 措辞待回写）
- [x] GroupingTest 式单测（纯函数先例），全绿（PadLayoutTest 6 例：边界全覆盖 + Expanded 双栏 + Medium/compact 单栏 + 竖屏 840×1280 旋转无关）
- [x] 不新增任何 UI/预览；既有测试全绿（PadLayout.kt 无 @Composable；spotless + 全量绿）

> 原型（spike/pad-proto）验证过的决策形状：
> ```kotlin
> val twoPane = info.windowSizeClass.minWidthDp >= 840
> calculatePaneScaffoldDirective(if (twoPane) info else compactInfo)
> ```
> 注意 adaptive 1.2 API 与公开文档差异大（`WindowSizeClass` 来自 androidx.window.core、`currentWindowAdaptiveInfo()` 无参 @Composable）——细节见 spec Further Notes 与记忆 android-adaptive-versions，**别按 1.3 文档写**。
