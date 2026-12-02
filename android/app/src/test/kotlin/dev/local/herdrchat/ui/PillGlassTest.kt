package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 玻璃胶囊控件材质（DESIGN.md glass.pill）：落在纯黑底上的胶囊 = 半透明提亮底 + 沿边一圈发丝描边，
 * 四角留在底色里（裁形）；按压反馈提亮胶囊体、裁进圆角，描边盖在反馈之上。
 * 期望色按规格手算（白 8% / 16% 叠在纯黑上），不照实现抄。xhdpi = 2px/dp。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w400dp-h640dp-xhdpi")
class PillGlassTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    @Test
    fun `胶囊体是半透明提亮底 沿边一圈发丝描边 四角留在底色里`() {
        showPill()

        val bitmap = compose.renderWindow()
        val pill = compose.nodeRect(TAG)
        // 白 8% 叠纯黑 = 0x14；描边白 16% 再叠上去 = 0x14 + 0.16 × (0xFF − 0x14) ≈ 0x3A
        assertColor(0xFF141414.toInt(), bitmap.pixelAt(pill, fx = 0.5f, fy = 0.5f)) // 中心 = 底
        assertColor(0xFF141414.toInt(), bitmap.pixelAt(pill, fx = 0.5f, fy = 0.25f)) // 描边以内 = 底
        assertColor(0xFF3A3A3A.toInt(), bitmap.pixelAt(pill, fx = 0.5f, fy = 0f)) // 上边中点 = 描边
        assertColor(0xFF000000.toInt(), bitmap.pixelAt(pill, fx = 0f, fy = 0f)) // 左上角 = 底色
        assertColor(0xFF000000.toInt(), bitmap.pixelAt(pill, fx = 1f, fy = 1f)) // 右下角 = 底色
    }

    @Test
    fun `按压反馈提亮胶囊体 裁进圆角 描边盖在反馈之上`() {
        val interactions = MutableInteractionSource()
        showPill(interactions)
        val press = PressInteraction.Press(Offset(10f, 10f))

        runBlocking { interactions.emit(press) }
        compose.waitForIdle()

        val bitmap = compose.renderWindow()
        val pill = compose.nodeRect(TAG)
        // 白 8% 底 + 白 8% 按压 = 0x14 + 0.08 × (0xFF − 0x14) ≈ 0x26；描边在最上面：0x26 + 0.16 × (0xFF − 0x26) ≈ 0x49
        assertColor(0xFF262626.toInt(), bitmap.pixelAt(pill, fx = 0.5f, fy = 0.5f))
        assertColor(0xFF494949.toInt(), bitmap.pixelAt(pill, fx = 0.5f, fy = 0f))
        assertColor(0xFF000000.toInt(), bitmap.pixelAt(pill, fx = 0f, fy = 0f))

        runBlocking { interactions.emit(PressInteraction.Release(press)) }
        compose.waitForIdle()
        val released = compose.renderWindow()
        assertColor(0xFF141414.toInt(), released.pixelAt(pill, fx = 0.5f, fy = 0.5f))
    }

    private fun showPill(interactions: MutableInteractionSource? = null) {
        compose.setContent {
            HerdrTheme {
                Box(Modifier.fillMaxSize().background(C.Bg)) {
                    Box(
                        Modifier
                            .size(200.dp, 48.dp)
                            .testTag(TAG)
                            .pillGlass()
                            .then(
                                if (interactions != null) {
                                    Modifier.clickable(interactionSource = interactions, onClick = {})
                                } else {
                                    Modifier
                                },
                            ),
                    )
                }
            }
        }
        compose.waitForIdle()
    }

    /** 各通道容差 1（半透明叠加的取整误差）。 */
    private fun assertColor(expected: Int, actual: Int) {
        for (shift in intArrayOf(0, 8, 16, 24)) {
            val e = (expected shr shift) and 0xFF
            val a = (actual shr shift) and 0xFF
            assertTrue("期望 ${Integer.toHexString(expected)} 实得 ${Integer.toHexString(actual)}", Math.abs(e - a) <= 1)
        }
    }

    private companion object {
        const val TAG = "pill"
    }
}
