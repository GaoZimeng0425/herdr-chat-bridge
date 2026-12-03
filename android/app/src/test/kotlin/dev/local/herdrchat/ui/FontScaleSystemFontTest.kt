package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 系统字体放大（1.5×）叠上 app 内四档：Android 14+ 的系统换算对大字号是非线性的（越大放大得越少）。
 * 每一档都必须是「系统换算结果 × 本档倍率」——这样四档对任何字号都严格单调，缩放比例也不随字号漂移。
 * 跑在 API 35 上才有非线性换算；系统字号在宿主 Activity 起来之前设好（外层 rule）。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w411dp-h891dp-xhdpi")
class FontScaleSystemFontTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(object : ExternalResource() {
            override fun before() = RuntimeEnvironment.setFontScale(1.5f)
        })
        .around(hostActivityRule())
        .around(compose)

    @Test
    fun `系统字体 1 5 倍时四档仍严格单调 且每档是系统换算结果乘倍率`() {
        var current by mutableStateOf(FontScale.Standard)
        var converted: List<Dp> = emptyList()

        compose.setContent {
            HerdrTheme(fontScale = current) {
                val density = LocalDensity.current
                converted = SAMPLES_SP.map { with(density) { it.sp.toDp() } }
                Text("样本", fontSize = 21.sp, modifier = Modifier.testTag("sample"))
            }
        }

        val byTier = linkedMapOf<FontScale, List<Dp>>()
        for (tier in FontScale.entries) {
            current = tier
            compose.waitForIdle()
            byTier[tier] = converted
        }

        val standard = byTier.getValue(FontScale.Standard)
        // 前提：这台「设备」的系统换算确实是非线性的（线性下 21sp 会是 31.5dp）
        assertTrue("前提不成立：系统换算是线性的（21sp=${standard[3]}）", standard[3].value < 31.5f - 1e-3f)

        for ((i, sp) in SAMPLES_SP.withIndex()) {
            val dps = FontScale.entries.map { byTier.getValue(it)[i].value }
            for (k in 0 until dps.lastIndex) {
                assertTrue("${sp}sp 各档应严格递增: $dps", dps[k] < dps[k + 1])
            }
            for (tier in FontScale.entries) {
                assertEquals("${sp}sp ${tier.name}", standard[i].value * tier.scale, byTier.getValue(tier)[i].value, 1e-3f)
            }
        }
        // 正文真的跟着变高
        val heights = FontScale.entries.map { tier ->
            current = tier
            compose.waitForIdle()
            compose.onNodeWithTag("sample").fetchSemanticsNode().boundsInRoot.height
        }
        for (k in 0 until heights.lastIndex) assertTrue("$heights", heights[k] < heights[k + 1])
    }

    private companion object {
        val SAMPLES_SP = listOf(11f, 14.5f, 16f, 21f, 23f)
    }
}
