package dev.local.herdrchat.ui

import androidx.compose.foundation.clickable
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
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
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
    private var clicked = 0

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
                        Box(Modifier.testTag("row").fillMaxWidth().height(listHeight).clickable { clicked++ })
                    }
                }
            }
        }
        compose.waitForIdle()
        showStatusBar(100)
    }

    private fun showStatusBar(height: Int, keyboard: Int = 0) {
        val view = (compose.onNodeWithTag("title").fetchSemanticsNode().root as ViewRootForTest).view
        val insets = WindowInsetsCompat.Builder().setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, height, 0, 0))
            .setInsets(WindowInsetsCompat.Type.ime(), Insets.of(0, 0, 0, keyboard)).build()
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
        // 屏高 1600px，让出状态栏 100px，剩下的一半是 750px；把手占 52px
        assertEquals(1600f - 750f + 52f, title)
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

    /** 从 [tag] 接着拖：每步 [step]。 */
    private fun keepDragging(tag: String, step: Float, times: Int) {
        compose.onNodeWithTag(tag).performTouchInput { (1..times).forEach { moveBy(Offset(0f, step + it)) } }
        compose.waitForIdle()
    }

    @Test
    fun `下滑再往上推 松手回到原位`() {
        show()
        val before = tops()
        hold("title", 700f)
        keepDragging("title", -40f, times = 5)
        release("title")
        assertEquals(before, tops())
        assertEquals(0, dismissed)
    }

    @Test
    fun `拖下去停住再松手 没过一半就弹回来 过了一半才关`() {
        show()
        val before = tops()
        hold("title", 600f)
        rest("title")
        release("title")
        assertEquals(before, tops())
        assertEquals(0, dismissed)
        hold("title", 1000f)
        rest("title")
        release("title")
        assertEquals(1, dismissed)
    }

    /** 手指停住一会儿：松手时没有速度。 */
    private fun rest(tag: String) {
        compose.onNodeWithTag(tag).performTouchInput { repeat(10) { moveBy(Offset(0f, if (it % 2 == 0) 0.5f else -0.5f), delayMillis = 50) } }
    }

    @Test
    fun `列表甩到头 马上点里面的东西也有反应`() {
        show(listHeight = 750.dp)
        compose.mainClock.autoAdvance = false
        compose.onNodeWithTag("list").performTouchInput { swipe(center, center + Offset(0f, -400f), durationMillis = 60) }
        compose.mainClock.advanceTimeBy(200)
        compose.onNodeWithTag("list").performTouchInput { click(center) }
        compose.mainClock.advanceTimeBy(500)
        compose.mainClock.autoAdvance = true
        assertEquals(1, clicked)
    }

    @Test
    fun `返回键能关`() {
        show()
        compose.runOnUiThread { ShadowDialog.getLatestDialog().onBackPressed() }
        compose.waitForIdle()
        assertEquals(1, dismissed)
    }

    @Test
    fun `键盘弹出 按钮停在键盘上面 放不下才变矮`() {
        show(height = 0.5f)
        val (title, button) = tops()
        showStatusBar(100, keyboard = 600)
        assertEquals("整块上移一个键盘的高度", listOf(title - 600f, button - 600f), tops())
        showStatusBar(100, keyboard = 1000)
        assertEquals("最高到状态栏下沿", 100f + 52f, tops().first())
        assertEquals(button - 1000f, tops().last())
    }

    @Test
    fun `还在升起时碰一下 松手接着升起 不会关`() {
        compose.mainClock.autoAdvance = false
        show()
        // 关着自动走时，show 里只排到了刚量完尺寸
        compose.mainClock.advanceTimeBy(150)
        compose.onNodeWithTag("title").performTouchInput { click(center) }
        compose.mainClock.advanceTimeBy(1000)
        compose.mainClock.autoAdvance = true
        compose.waitForIdle()
        assertEquals(0, dismissed)
        assertEquals("升到顶", 100f + 52f, tops().first())
    }
}
