package dev.local.herdrchat.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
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
import org.robolectric.shadows.ShadowDialog

/** 底部抽屉的手势（DESIGN.md `app-sheet`）。 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE) // 默认的模拟算不了图层变换，触摸会穿过抽屉落到遮罩上
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class AppSheetGestureTest {
    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private var dismissed = 0

    /** 标题和按钮夹着一个列表；[height] 默认顶到状态栏，最容易出岔子。 */
    private fun show(height: Float = 1f, dismissible: Boolean = true, listHeight: Dp = 1100.dp) {
        compose.setContent {
            AppSheet(onDismiss = { dismissed++ }, height = height, dismissible = dismissible) {
                val scroll = rememberScrollState()
                SheetFrame(
                    list = scroll,
                    header = { Box(Modifier.testTag("title").fillMaxWidth().height(40.dp)) },
                    footer = { Box(Modifier.testTag("button").fillMaxWidth().height(48.dp)) },
                ) {
                    Column(Modifier.testTag("list").fillMaxSize().verticalScroll(scroll)) {
                        Box(Modifier.testTag("row").fillMaxWidth().height(listHeight))
                    }
                }
            }
        }
        compose.waitForIdle()
        showStatusBar(100)
    }

    private fun showStatusBar(height: Int) {
        val view = (compose.onNodeWithTag("title").fetchSemanticsNode().root as ViewRootForTest).view
        val insets = WindowInsetsCompat.Builder().setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, height, 0, 0)).build()
        compose.runOnUiThread { ViewCompat.dispatchApplyWindowInsets(view.rootView, insets) }
        compose.waitForIdle()
    }

    private fun tops() = listOf("title", "button").map { compose.onNodeWithTag(it).fetchSemanticsNode().positionInRoot.y }

    private fun rowTop() = compose.onNodeWithTag("row").fetchSemanticsNode().positionInRoot.y

    /** 按住 [tag] 往下拖 [dy]，不松手。 */
    private fun hold(tag: String, dy: Float) {
        compose.onNodeWithTag(tag).performTouchInput {
            down(center)
            // 步长故意不匀：每步一样长时，手指相对抽屉的位置不变，Compose 会当成没动、隔一下丢一下
            (1..10).forEach { moveBy(Offset(0f, dy * it / 55)) }
        }
        compose.waitForIdle()
    }

    private fun release(tag: String) {
        compose.onNodeWithTag(tag).performTouchInput { up() }
        compose.waitForIdle()
    }

    /** 拖住 [tag]：标题、列表、按钮走的一样远，松手就关。 */
    private fun assertMovesAsOnePiece(tag: String) {
        val before = tops() + rowTop()
        hold(tag, 300f)
        val moved = (tops() + rowTop()).zip(before) { now, was -> now - was }
        assertTrue("跟着手走了", moved.first() > 200f)
        assertEquals(List(3) { moved.first() }, moved)
        release(tag)
        assertEquals(1, dismissed)
    }

    @Test
    fun `拖标题 整块一起走`() {
        show()
        assertMovesAsOnePiece("title")
    }

    @Test
    fun `拖底部按钮 整块一起走`() {
        show()
        assertMovesAsOnePiece("button")
    }

    @Test
    fun `滚列表 标题和按钮不动 滚到顶再往下拉也不带动抽屉`() {
        show(listHeight = 750.dp)
        val before = tops()
        val row = rowTop()
        hold("list", -300f)
        release("list")
        assertTrue("列表滚了", rowTop() < row)
        assertEquals(before, tops())
        hold("list", 900f)
        assertEquals("列表回到顶", row, rowTop())
        assertEquals(before, tops())
        release("list")
        assertEquals(0, dismissed)
    }

    @Test
    fun `内容不够滚 拖中间也是拖抽屉`() {
        show(listHeight = 50.dp)
        assertMovesAsOnePiece("list")
    }

    @Test
    fun `高度由参数定 与内容多少无关`() {
        show(height = 0.5f, listHeight = 50.dp)
        val (title, button) = tops()
        // 屏高 1600px，状态栏 100px：抽屉约占剩下的一半
        assertTrue("标题在 $title", title in 800f..900f)
        assertTrue("按钮在 $button", button > 1400f)
    }

    @Test
    fun `不让关的时候 拖下去会弹回来 返回键也关不掉`() {
        show(dismissible = false)
        val before = tops()
        hold("title", 600f)
        release("title")
        assertEquals(before, tops())
        compose.runOnUiThread { ShadowDialog.getLatestDialog().onBackPressed() }
        compose.waitForIdle()
        assertEquals(0, dismissed)
    }
}
