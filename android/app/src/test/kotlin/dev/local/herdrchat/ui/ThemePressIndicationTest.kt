package dev.local.herdrchat.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.activity.ComponentActivity
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.markdown.MdCodeFrame
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.FlatPressIndication
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 主题按压反馈与复制提示行为：
 * - HerdrTheme 覆写 LocalIndication 为无噪点纯色按压底，并禁用 M3 内置波纹（彻底去除 Android 12+ 雪花纹）；
 * - 按下时区域内渲染为均匀纯色、松手/取消后恢复底色，多指重叠按压只在最后一次松手解除；
 * - 代码块复制连点十次走 AppToast，前九次全被取消，不串行排队。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [33], qualifiers = "w400dp-h640dp-xhdpi")
class ThemePressIndicationTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    @Before
    fun setUp() {
        AppToast.reset()
    }

    @After
    fun tearDown() {
        AppToast.reset()
    }

    @OptIn(ExperimentalMaterial3Api::class)
    @Test
    fun `HerdrTheme 用纯色按压反馈覆写默认波纹并关闭 M3 Ripple`() {
        var capturedIndication: Any? = null
        var capturedRipple: Any? = "sentinel"
        compose.setContent {
            HerdrTheme {
                capturedIndication = LocalIndication.current
                capturedRipple = LocalRippleConfiguration.current
            }
        }
        compose.waitForIdle()

        assertSame(FlatPressIndication, capturedIndication)
        assertNull(capturedRipple)
    }

    @Test
    fun `按下画均匀纯色叠层无噪点 松手和取消恢复原底色 重叠按压待最后松手才恢复`() {
        val interactions = MutableInteractionSource()
        compose.setContent {
            HerdrTheme {
                Box(
                    Modifier
                        .size(24.dp)
                        .background(C.Bg)
                        .indication(interactions, LocalIndication.current)
                        .testTag("press-target"),
                )
            }
        }
        compose.waitForIdle()

        // 未按下：全为纯黑 C.Bg
        assertUniformColor(C.Bg.toArgb())

        // 按下：所有采样像素统一变亮为同一个均匀纯色（绝无 sparkle 噪点起伏）
        val press1 = PressInteraction.Press(Offset(5f, 5f))
        runBlocking { interactions.emit(press1) }
        compose.waitForIdle()
        val pressedArgb = sampleCenterArgb()
        assertNotEquals("按下后应叠上按压底色", C.Bg.toArgb(), pressedArgb)
        assertUniformColor(pressedArgb)

        // 重叠第二次按压 + 释放第一次：仍保持按下态
        val press2 = PressInteraction.Press(Offset(10f, 10f))
        runBlocking {
            interactions.emit(press2)
            interactions.emit(PressInteraction.Release(press1))
        }
        compose.waitForIdle()
        assertUniformColor(pressedArgb)

        // 释放第二次：恢复纯黑
        runBlocking { interactions.emit(PressInteraction.Release(press2)) }
        compose.waitForIdle()
        assertUniformColor(C.Bg.toArgb())

        // 再次按下后被取消（如手指滑出）：也恢复纯黑
        val press3 = PressInteraction.Press(Offset(5f, 5f))
        runBlocking { interactions.emit(press3) }
        compose.waitForIdle()
        assertUniformColor(pressedArgb)
        runBlocking { interactions.emit(PressInteraction.Cancel(press3)) }
        compose.waitForIdle()
        assertUniformColor(C.Bg.toArgb())
    }

    @Test
    fun `代码块复制连点十次只保留最新一条提示 不串行排队`() {
        var shown = 0
        var cancelled = 0
        val handles = mutableListOf<Pair<Boolean, Boolean>>() // (shown, cancelled)
        AppToast.factory = { _, _, _ ->
            val idx = handles.size
            handles += false to false
            object : AppToast.Handle {
                override fun show() {
                    shown++
                    handles[idx] = true to handles[idx].second
                }

                override fun cancel() {
                    cancelled++
                    handles[idx] = handles[idx].first to true
                }
            }
        }

        compose.setContent {
            HerdrTheme {
                MdCodeFrame(code = "println(1)", language = "kotlin")
            }
        }
        compose.waitForIdle()

        val copyBtn = compose.onNodeWithContentDescription("复制代码")
        repeat(10) { copyBtn.performClick() }
        compose.waitForIdle()

        assertEquals(10, shown)
        assertEquals(9, cancelled)
        assertTrue(handles.dropLast(1).all { it.first && it.second })
        assertTrue(handles.last().first)
        assertFalse(handles.last().second)
    }

    private fun renderTarget(): Pair<Bitmap, androidx.compose.ui.geometry.Rect> {
        val bounds = compose.onNodeWithTag("press-target").fetchSemanticsNode().boundsInWindow
        var bitmap: Bitmap? = null
        compose.runOnUiThread {
            val root = compose.activity.window.decorView
            bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also {
                root.draw(Canvas(it))
            }
        }
        return checkNotNull(bitmap) to bounds
    }

    private fun sampleCenterArgb(): Int {
        val (bitmap, bounds) = renderTarget()
        val cx = ((bounds.left + bounds.right) / 2f).toInt()
        val cy = ((bounds.top + bounds.bottom) / 2f).toInt()
        return bitmap.getPixel(cx, cy)
    }

    private fun assertUniformColor(expectedArgb: Int) {
        val (bitmap, bounds) = renderTarget()
        val left = bounds.left.toInt() + 2
        val top = bounds.top.toInt() + 2
        val width = (bounds.right - bounds.left).toInt() - 4
        val height = (bounds.bottom - bounds.top).toInt() - 4
        assertTrue("目标区域尺寸应大于采样留边", width > 4 && height > 4)
        // 内部 5×5 网格采样确认均匀纯色、无噪点
        for (ix in 0..4) {
            for (iy in 0..4) {
                val x = left + width * ix / 4
                val y = top + height * iy / 4
                assertEquals(
                    "像素 ($x,$y) 应均匀一致无噪点",
                    Integer.toHexString(expectedArgb),
                    Integer.toHexString(bitmap.getPixel(x, y)),
                )
            }
        }
    }
}
