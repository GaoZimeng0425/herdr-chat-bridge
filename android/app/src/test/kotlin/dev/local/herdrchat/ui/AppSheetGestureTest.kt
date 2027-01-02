package dev.local.herdrchat.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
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

    private fun show(dismissible: Boolean = true) {
        compose.setContent {
            AppSheet(onDismiss = { dismissed++ }, dismissible = dismissible) {
                Box(Modifier.testTag("title").fillMaxWidth().height(20.dp))
                Column(Modifier.testTag("list").weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    Box(Modifier.fillMaxWidth().height(1100.dp))
                }
                Box(Modifier.testTag("button").fillMaxWidth().height(48.dp))
            }
        }
        compose.waitForIdle()
    }

    /** 顶上有状态栏的手机：抽屉很高时正好顶到它。 */
    private fun showStatusBar(height: Int) {
        val view = (compose.onNodeWithTag("title").fetchSemanticsNode().root as ViewRootForTest).view
        val insets = WindowInsetsCompat.Builder().setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, height, 0, 0)).build()
        compose.runOnUiThread { ViewCompat.dispatchApplyWindowInsets(view.rootView, insets) }
        compose.waitForIdle()
    }

    private fun top(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().positionInRoot.y

    private fun drag(from: Float, to: Float, ms: Long) {
        compose.onNodeWithTag("list").performTouchInput { swipe(center.copy(y = height * from), center.copy(y = height * to), ms) }
        compose.waitForIdle()
    }

    @Test
    fun `往下拖 标题和底部按钮一起走`() {
        show()
        val withoutBar = top("title")
        showStatusBar(100)
        assertEquals("抽屉让出状态栏", withoutBar + 100f, top("title"))
        val (title, button) = top("title") to top("button")
        compose.onNodeWithTag("list").performTouchInput {
            down(center)
            repeat(6) { moveBy(Offset(0f, 20f)) }
        }
        compose.waitForIdle()
        assertTrue("抽屉跟着手走了", top("button") > button)
        assertEquals(top("button") - button, top("title") - title)
    }

    @Test
    fun `列表已在顶部 再往下拉 面板跟着手走并关掉`() {
        show()
        drag(0.2f, 0.8f, 400)
        assertEquals(1, dismissed)
    }

    @Test
    fun `不让关的时候 下拉后面板回到原位`() {
        show(dismissible = false)
        drag(0.2f, 0.8f, 400)
        assertEquals(0, dismissed)
        compose.onNodeWithTag("button").assertIsDisplayed()
        compose.runOnUiThread { ShadowDialog.getLatestDialog().onBackPressed() }
        compose.waitForIdle()
        assertEquals(0, dismissed)
    }
}
