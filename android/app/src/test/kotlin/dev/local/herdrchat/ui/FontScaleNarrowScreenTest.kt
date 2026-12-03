package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.ui.theme.HerdrTheme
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
 * 窄屏（360dp）+ 系统字体放大（1.3×）再叠 app 内档位：一行放不下时 label 在上、分段钮在下，
 * 四档文字都不能被裁。系统字号在宿主 Activity 起来之前设好（外层 rule）。
 * 已知边界：360dp 上系统 2.0× + 特大时分段钮本身比整行还宽（约 390dp > 300dp），这里不覆盖。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "w360dp-h640dp-xhdpi")
class FontScaleNarrowScreenTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(object : ExternalResource() {
            override fun before() = RuntimeEnvironment.setFontScale(1.3f)
        })
        .around(hostActivityRule())
        .around(compose)

    @Test
    fun `系统字号 1 3 倍再叠特大档 仍上下排且四档文字都不溢出`() {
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
        compose.onNodeWithText("字体大小").performScrollTo()

        val label = compose.boundsOf("字体大小")
        val last = compose.boundsOf("特大")
        assertTrue("分段钮应在 label 下一行: $label $last", last.top >= label.bottom)
        compose.assertTextsFitOnScreen("字体大小", *FontScale.entries.map { it.label }.toTypedArray())
    }
}
