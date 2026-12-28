package dev.local.herdrchat.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 浮动「+」的触达层：视觉圆（spacing.fab 40dp）外面还有一圈透明层，补足 48dp。
 * 普通 clickable 自带的 48dp 兜底只在那个位置没有别的东西被直接点中时才生效，而按钮底下通常是滚动的列表行——
 * 所以触达层要真占布局位：底下垫着可点的一层时，视觉圆外、触达层内仍归按钮；出了触达层归底下那层。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h640dp-xhdpi")
class FabTouchTargetTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private var opened = 0
    private var backdropTaps = 0

    private fun show() {
        compose.setContent {
            HerdrTheme {
                Box(Modifier.fillMaxSize()) {
                    // 穿行在按钮底下的列表行（整屏可点）
                    Box(Modifier.fillMaxSize().clickable { backdropTaps++ })
                    CreateSessionEntry(
                        ui = CreateSheetUi(),
                        spaces = emptyList(),
                        onOpen = { opened++ },
                        onDismiss = {},
                        onCreate = {},
                    )
                }
            }
        }
        compose.waitForIdle()
    }

    /** 「新建会话」的语义节点 = 48dp 触达层；视觉圆离它四边各 4dp。 */
    private fun fab() = compose.onNodeWithContentDescription("新建会话")

    @Test
    fun `底下垫着可点的一层 视觉圆之外 触达层之内 点得到`() {
        show()
        // 触达层左缘往里 1dp = 视觉圆外 3dp
        fab().performTouchInput { click(Offset(1.dp.toPx(), center.y)) }
        compose.waitForIdle()
        assertEquals(1, opened)
        assertEquals(0, backdropTaps)
    }

    @Test
    fun `出了触达层 归底下那一层`() {
        show()
        // 触达层左缘往外 1dp
        fab().performTouchInput { click(Offset(-1.dp.toPx(), center.y)) }
        compose.waitForIdle()
        assertEquals(0, opened)
        assertEquals(1, backdropTaps)
    }
}
