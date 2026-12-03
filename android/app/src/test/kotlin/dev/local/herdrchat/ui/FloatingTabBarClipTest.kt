package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import android.graphics.Color as AndroidColor

/**
 * 悬浮玻璃胶囊 Tab 栏在 API 31+ 开启 Haze 模糊时，背景必须裁进 CircleShape 胶囊内：
 * 外接矩形的四个角（圆弧外侧）应保持背后画面原色，不得露出矩形黑/模糊底。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h240dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class FloatingTabBarClipTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    @Test
    fun `开启 Haze 时胶囊外接矩形四角保持背景色 不露矩形底`() {
        val backdrop = Color(0xFF00FF00)
        val expectedBackdropArgb = AndroidColor.argb(255, 0, 255, 0)
        compose.setContent {
            HerdrTheme {
                val hazeState = rememberHazeState()
                Box(Modifier.fillMaxSize()) {
                    Box(Modifier.fillMaxSize().background(backdrop).hazeSource(hazeState))
                    FloatingTabBar(
                        tabs = listOf(
                            TabSpec("Inbox", HerdrIcons.Inbox),
                            TabSpec("Spaces", HerdrIcons.Spaces),
                            TabSpec("设置", HerdrIcons.Settings),
                        ),
                        selected = 0,
                        onSelect = {},
                        hazeState = hazeState,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .testTag("floating_tab_bar"),
                    )
                }
            }
        }
        compose.waitForIdle()

        val bitmap = compose.renderWindow()
        val rect = compose.nodeRect("floating_tab_bar")
        // 胶囊左右端为半径 = height/2 的半圆，外接矩形四个顶点向内 2px 仍在圆弧外
        val leftX = (rect.left + 2f).toInt()
        val rightX = (rect.right - 2f).toInt()
        val topY = (rect.top + 2f).toInt()
        val bottomY = (rect.bottom - 2f).toInt()

        assertEquals("左上角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(leftX, topY))
        assertEquals("右上角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(rightX, topY))
        assertEquals("左下角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(leftX, bottomY))
        assertEquals("右下角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(rightX, bottomY))
        // 胶囊顶边中点在胶囊圆弧内，应被玻璃底遮蔽，不再是纯背景色
        assertNotEquals("胶囊内部应有玻璃遮蔽底", expectedBackdropArgb, bitmap.pixelAt(rect, 0.5f, 0.1f))
    }

    @Test
    fun `带 trailing 设置钮的三按钮形态开启 Haze 时同样裁成胶囊`() {
        val backdrop = Color(0xFF00FF00)
        val expectedBackdropArgb = AndroidColor.argb(255, 0, 255, 0)
        compose.setContent {
            HerdrTheme {
                val hazeState = rememberHazeState()
                Box(Modifier.fillMaxSize()) {
                    Box(Modifier.fillMaxSize().background(backdrop).hazeSource(hazeState))
                    FloatingTabBar(
                        tabs = listOf(
                            TabSpec("Inbox", HerdrIcons.Inbox),
                            TabSpec("Spaces", HerdrIcons.Spaces),
                        ),
                        selected = 0,
                        onSelect = {},
                        hazeState = hazeState,
                        trailing = {
                            Box(
                                Modifier
                                    .minimumInteractiveComponentSize()
                                    .clip(CircleShape),
                                contentAlignment = Alignment.Center,
                            ) {
                                Icon(
                                    HerdrIcons.Settings,
                                    contentDescription = "设置",
                                    modifier = Modifier.size(19.dp),
                                )
                            }
                        },
                        modifier = Modifier
                            .align(Alignment.Center)
                            .testTag("pad_tab_bar"),
                    )
                }
            }
        }
        compose.waitForIdle()

        val bitmap = compose.renderWindow()
        val rect = compose.nodeRect("pad_tab_bar")
        val leftX = (rect.left + 2f).toInt()
        val rightX = (rect.right - 2f).toInt()
        val topY = (rect.top + 2f).toInt()
        val bottomY = (rect.bottom - 2f).toInt()

        assertEquals("左上角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(leftX, topY))
        assertEquals("右上角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(rightX, topY))
        assertEquals("左下角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(leftX, bottomY))
        assertEquals("右下角圆弧外不应被矩形底盖住", expectedBackdropArgb, bitmap.getPixel(rightX, bottomY))
        assertNotEquals("胶囊内部应有玻璃遮蔽底", expectedBackdropArgb, bitmap.pixelAt(rect, 0.5f, 0.1f))
    }
}
