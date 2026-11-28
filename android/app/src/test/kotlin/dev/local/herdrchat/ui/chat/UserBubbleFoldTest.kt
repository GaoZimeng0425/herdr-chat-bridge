package dev.local.herdrchat.ui.chat

import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.junit.runners.model.Statement
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows
import org.robolectric.annotation.Config

/** 用户消息折叠（探针 + 行为测试）：长消息默认折叠、「展开」行可见可点。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class UserBubbleFoldTest {
    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(
            TestRule { base, _ ->
                object : Statement() {
                    override fun evaluate() {
                        val app = RuntimeEnvironment.getApplication()
                        val host = ComponentName(app, ComponentActivity::class.java)
                        val pm = Shadows.shadowOf(app.packageManager)
                        pm.addActivityIfNotPresent(host)
                        pm.addIntentFilterForActivity(host, IntentFilter(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) })
                        base.evaluate()
                    }
                }
            },
        )
        .around(compose)

    @Test
    fun `长消息默认折叠且可展开收起`() {
        val long = (1..30).joinToString("\n\n") { "第 $it 段：这是一条很长的用户消息，用来展示折叠。" }
        compose.setContent {
            HerdrTheme {
                Column(Modifier.fillMaxWidth()) {
                    UserBubble(UiMessage(id = "l", role = "user", ts = "", parts = listOf(Part.Text(long))), showQueued = false, onRetry = {})
                }
            }
        }
        compose.waitForIdle()
        val showMore = compose.onNodeWithText("展开全文").fetchSemanticsNode().boundsInRoot
        compose.onNodeWithText("展开全文").assertIsDisplayed()
        // 折叠线之下不该再有正文：每一段要么被整个裁掉，要么底边不越过「展开」行的顶边
        val paragraphs = compose.onAllNodes(hasText("第 ", substring = true)).fetchSemanticsNodes()
        assertEquals(30, paragraphs.size)
        paragraphs.forEach { node ->
            val bounds = node.boundsInRoot
            assertTrue("正文越过了折叠线：$bounds", bounds.height == 0f || bounds.bottom <= showMore.top + 1f)
        }
        // 最后一段在折叠时看不见，点「展开」后才露出来
        compose.onNodeWithText("第 30 段", substring = true).assertIsNotDisplayed()
        compose.onNodeWithText("展开全文").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("第 30 段", substring = true).assertIsDisplayed()
        compose.onNodeWithText("展开全文").assertIsNotDisplayed()
        // 展开后够高的消息下面是「收起」，点一下回到折叠态
        compose.onNodeWithText("收起").assertIsDisplayed()
        compose.onNodeWithText("收起").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("第 30 段", substring = true).assertIsNotDisplayed()
        compose.onNodeWithText("展开全文").assertIsDisplayed()
    }
}
