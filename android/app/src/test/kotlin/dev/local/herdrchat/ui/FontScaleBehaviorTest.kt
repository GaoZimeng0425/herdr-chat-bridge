package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.Ty
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.abs

/**
 * 字体大小调整的行为测试：
 * - HerdrTheme 按 FontScale 缩放 LocalDensity.fontScale（叠乘系统字号），正文实际渲染高度随档位单调变化；
 * - 设置页列出四档选项 + 预览文案，点击切换回调正确且预览文字实际尺寸即时变化；
 * - 小屏 + 特大字号下设置页可纵向滚动到底部「关于」，不被截断。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w400dp-h640dp-xhdpi")
class FontScaleBehaviorTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    @Test
    fun `HerdrTheme 叠乘系统 fontScale 并驱动 16sp 正文实际高度单调递增`() {
        var current by mutableStateOf(FontScale.Small)
        var capturedFontScale = 0f
        var capturedDensity = 0f

        compose.setContent {
            val base = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(base.density, fontScale = 1.25f)) {
                HerdrTheme(fontScale = current) {
                    capturedFontScale = LocalDensity.current.fontScale
                    capturedDensity = LocalDensity.current.density
                    Text(
                        "正文缩放样本",
                        fontSize = Ty.bodySize,
                        lineHeight = Ty.bodyLine,
                        modifier = Modifier.testTag("sample"),
                    )
                }
            }
        }

        val heights = mutableMapOf<FontScale, Float>()
        for (entry in FontScale.entries) {
            current = entry
            compose.waitForIdle()
            assertEquals(1.25f * entry.scale, capturedFontScale, 1e-4f)
            assertEquals(2f, capturedDensity, 1e-4f)
            heights[entry] = compose.onNodeWithTag("sample").fetchSemanticsNode().boundsInRoot.height
        }

        assertTrue("小 < 标准: $heights", heights.getValue(FontScale.Small) < heights.getValue(FontScale.Standard))
        assertTrue("标准 < 大: $heights", heights.getValue(FontScale.Standard) < heights.getValue(FontScale.Large))
        assertTrue("大 < 特大: $heights", heights.getValue(FontScale.Large) < heights.getValue(FontScale.ExtraLarge))
    }

    @Test
    fun `设置页点击字体档位触发回调并实时改变预览文字高度`() {
        var selected by mutableStateOf(FontScale.Standard)
        val picked = mutableListOf<FontScale>()

        compose.setContent {
            HerdrTheme(fontScale = selected) {
                SettingsScreen(
                    snapshot = padPreviewSnapshot(),
                    onConnect = { _, _ -> },
                    onDisconnect = {},
                    onScanPair = {},
                    fontScale = selected,
                    onFontScaleChange = { next ->
                        picked += next
                        selected = next
                    },
                )
            }
        }
        compose.waitForIdle()

        compose.onNodeWithTag(FONT_SCALE_PREVIEW_TAG).performScrollTo().assertIsDisplayed()
        val standardHeight = compose.onNodeWithTag(FONT_SCALE_PREVIEW_TAG).fetchSemanticsNode().boundsInRoot.height
        compose.onNodeWithText(FontScale.Standard.label).assertIsSelected()

        compose.onNodeWithText(FontScale.ExtraLarge.label).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(listOf(FontScale.ExtraLarge), picked)
        compose.onNodeWithText(FontScale.ExtraLarge.label).assertIsSelected()
        val xlHeight = compose.onNodeWithTag(FONT_SCALE_PREVIEW_TAG).fetchSemanticsNode().boundsInRoot.height
        assertTrue("切到特大后预览高度应变大: standard=$standardHeight xl=$xlHeight", xlHeight > standardHeight)

        compose.onNodeWithText(FontScale.Small.label).performScrollTo().performClick()
        compose.waitForIdle()
        assertEquals(listOf(FontScale.ExtraLarge, FontScale.Small), picked)
        compose.onNodeWithText(FontScale.Small.label).assertIsSelected()
        val smallHeight = compose.onNodeWithTag(FONT_SCALE_PREVIEW_TAG).fetchSemanticsNode().boundsInRoot.height
        assertTrue("切到小后预览高度应变小: small=$smallHeight standard=$standardHeight", smallHeight < standardHeight)
    }

    @Test
    fun `特大字号下设置页可滚动到底部关于信息`() {
        compose.setContent {
            HerdrTheme(fontScale = FontScale.ExtraLarge) {
                SettingsScreen(
                    snapshot = padPreviewSnapshot(),
                    onConnect = { _, _ -> },
                    onDisconnect = {},
                    onScanPair = {},
                    fontScale = FontScale.ExtraLarge,
                )
            }
        }
        compose.waitForIdle()

        compose.onNodeWithText("herdr chat · 协议 bridge.v1（gRPC）")
            .performScrollTo()
            .assertIsDisplayed()
    }

    @Test
    @Config(qualifiers = "w360dp-h640dp-xhdpi")
    fun `窄屏标准档 label 与分段钮并排且垂直居中 文字都不溢出`() {
        showSettings(FontScale.Standard)
        compose.onNodeWithText("字体大小").performScrollTo()

        val label = compose.boundsOf("字体大小")
        val first = compose.boundsOf("小")
        assertTrue("分段钮应在 label 右边: $label $first", first.left >= label.right)
        assertTrue("应垂直居中: $label $first", abs(label.center.y - first.center.y) < 2f)
        compose.assertTextsFitOnScreen("字体大小", *FontScale.entries.map { it.label }.toTypedArray())
    }

    @Test
    @Config(qualifiers = "w360dp-h640dp-xhdpi")
    fun `窄屏特大档一行放不下 label 在上分段钮在下 文字都不溢出`() {
        showSettings(FontScale.ExtraLarge)
        compose.onNodeWithText("字体大小").performScrollTo()

        val label = compose.boundsOf("字体大小")
        val last = compose.boundsOf("特大")
        assertTrue("分段钮应在 label 下一行: $label $last", last.top >= label.bottom)
        compose.assertTextsFitOnScreen("字体大小", *FontScale.entries.map { it.label }.toTypedArray())
    }

    private fun showSettings(scale: FontScale) {
        compose.setContent {
            HerdrTheme(fontScale = scale) {
                SettingsScreen(
                    snapshot = padPreviewSnapshot(),
                    onConnect = { _, _ -> },
                    onDisconnect = {},
                    onScanPair = {},
                    fontScale = scale,
                )
            }
        }
        compose.waitForIdle()
    }
}
