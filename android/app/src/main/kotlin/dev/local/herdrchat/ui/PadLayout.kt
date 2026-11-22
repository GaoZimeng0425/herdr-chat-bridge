package dev.local.herdrchat.ui

import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.Posture
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.layout.PaneScaffoldDirective
import androidx.compose.material3.adaptive.layout.calculatePaneScaffoldDirective
import androidx.window.core.ExperimentalWindowCoreApi
import androidx.window.core.layout.WindowSizeClass

/**
 * pad 断点策略（android-pad 01 票，纯函数无 UI——消费者是 02 票双栏 shell）：
 * 唯一断点 840dp（window-core Expanded 窗宽下界）——839 及以下手机、840 起双栏。
 * Medium（600-839）刻意按手机算（spec 拍板「600 就跟手机一样」）：directive 用
 * compact 假 info 计算，把语义钉在自己手里不随库版本阈值漂移（实证：adaptive
 * 1.2.0 的 raw Medium 本就单栏，「半宽双栏」是旧版/未覆写 directive 的行为）。
 * adaptive 1.2 API 与公开文档差异大（WindowSizeClass 来自 androidx.window.core、
 * compute 是实验 API）——别按 1.3 文档改。
 */

/** 形态：Phone=单栏底栏（点会话 push detail）；TwoPane=双栏常显。 */
enum class PadLayoutMode { Phone, TwoPane }

/** 唯一断点：Expanded 窗宽下界（不散落字面量）。 */
@OptIn(ExperimentalWindowCoreApi::class)
private val TWO_PANE_MIN_DP = WindowSizeClass.Companion.WIDTH_DP_EXPANDED_LOWER_BOUND

/** 窗宽 → 形态（唯一断点 840dp）。 */
fun padLayoutMode(minWidthDp: Int): PadLayoutMode =
    if (minWidthDp >= TWO_PANE_MIN_DP) PadLayoutMode.TwoPane else PadLayoutMode.Phone

/** 假 WindowAdaptiveInfo 构造：测试/预览与 compact 兜底共用（spike/pad-proto 同款）。 */
@OptIn(ExperimentalWindowCoreApi::class)
fun padWindowInfo(widthDp: Float, heightDp: Float): WindowAdaptiveInfo = WindowAdaptiveInfo(
    windowSizeClass = WindowSizeClass.compute(widthDp, heightDp),
    windowPosture = Posture(),
)

/** compact 假 info：非 Expanded 宽度一律按手机窗算 directive。 */
@OptIn(ExperimentalWindowCoreApi::class)
private val COMPACT_INFO = padWindowInfo(360f, 800f)

/** 策略 → PaneScaffoldDirective：双栏态用真实 info；手机态用 compact 假 info。 */
@OptIn(ExperimentalMaterial3AdaptiveApi::class)
fun paneScaffoldDirectiveFor(info: WindowAdaptiveInfo): PaneScaffoldDirective =
    calculatePaneScaffoldDirective(
        if (padLayoutMode(info.windowSizeClass.minWidthDp) == PadLayoutMode.TwoPane) info else COMPACT_INFO,
    )
