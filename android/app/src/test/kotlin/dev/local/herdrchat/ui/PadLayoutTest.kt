package dev.local.herdrchat.ui

import org.junit.Assert.assertEquals
import org.junit.Test

/** pad 断点策略（android-pad 01 票）：唯一断点 840dp（window-core Expanded 窗宽下界）——
 *  839→手机、840→双栏、600（Medium）→手机；非 Expanded 一律按 compact 假 info 算
 *  directive（跳过 scaffold 默认的 Medium 半宽双栏，spec 拍板「600 就跟手机一样」）。 */
@OptIn(androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi::class)
class PadLayoutTest {

    // —— 断点策略：边界全覆盖 ——

    @Test fun `839 及以下手机`() {
        assertEquals(PadLayoutMode.Phone, padLayoutMode(minWidthDp = 839))
        assertEquals(PadLayoutMode.Phone, padLayoutMode(minWidthDp = 600))
        assertEquals(PadLayoutMode.Phone, padLayoutMode(minWidthDp = 360))
        assertEquals(PadLayoutMode.Phone, padLayoutMode(minWidthDp = 0))
    }

    @Test fun `840 及以上双栏`() {
        assertEquals(PadLayoutMode.TwoPane, padLayoutMode(minWidthDp = 840))
        assertEquals(PadLayoutMode.TwoPane, padLayoutMode(minWidthDp = 1280))
        assertEquals(PadLayoutMode.TwoPane, padLayoutMode(minWidthDp = 2000))
    }

    // —— directive 选择器：策略 → PaneScaffoldDirective ——

    @Test fun `Expanded 窗宽用真实 info 算出双栏`() {
        val directive = paneScaffoldDirectiveFor(padWindowInfo(1280f, 832f))
        assertEquals(2, directive.maxHorizontalPartitions)
    }

    @Test fun `竖屏 Expanded 旋转无关仍双栏`() {
        // spec Testing Decisions：断点只看窗宽，高度（旋转）无关
        assertEquals(PadLayoutMode.TwoPane, padLayoutMode(minWidthDp = 840))
        assertEquals(2, paneScaffoldDirectiveFor(padWindowInfo(840f, 1280f)).maxHorizontalPartitions)
    }

    @Test fun `Medium 窗宽强制 compact 假 info 单栏`() {
        // 实证（adaptive 1.2.0）：raw Medium(600dp) 本就单栏——票面「Medium 半宽双栏」
        // 是旧版/未覆写 directive 的行为；选择器保留 compact 强制=把语义钉在自己手里，
        // 不随库版本阈值漂移
        val rawMedium = androidx.compose.material3.adaptive.layout
            .calculatePaneScaffoldDirective(padWindowInfo(600f, 832f))
        assertEquals(1, rawMedium.maxHorizontalPartitions)
        // 我们的策略：600 跟手机一样，单栏 push detail
        val directive = paneScaffoldDirectiveFor(padWindowInfo(600f, 832f))
        assertEquals(1, directive.maxHorizontalPartitions)
    }

    @Test fun `compact 窗宽单栏`() {
        val directive = paneScaffoldDirectiveFor(padWindowInfo(360f, 800f))
        assertEquals(1, directive.maxHorizontalPartitions)
    }
}
