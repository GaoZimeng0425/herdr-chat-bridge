package dev.local.herdrchat.ui

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 顶栏与输入区浮在消息列表上（frosted-chat）：列表铺满整页、按两条栏的实测高度留白；
 * 输入区变高时停在末尾的列表继续贴底。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenFrostTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private val draft = mutableStateOf("")

    private fun show() {
        val messages = (1..30).map { i ->
            UiMessage(id = "m$i", role = "user", ts = "", parts = listOf(Part.Text("第 $i 条消息")))
        }
        val snapshot = Snapshot(
            agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
            openTerminal = "t1",
            messages = messages,
        )
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot,
                    draft = draft.value,
                    onDraftChange = { draft.value = it },
                    onBack = {},
                    onSend = {},
                    onRetry = {},
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onLoadEarlier = {},
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
        compose.waitForIdle()
    }

    private fun bounds(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot

    private fun assertLastAboveDock() {
        val last = bounds(blockTestTag("m30"))
        val dock = bounds(COMPOSER_DOCK_TAG)
        assertTrue("末条 ${last.bottom} 要在输入框 ${dock.top} 之上", last.bottom <= dock.top)
        assertTrue("末条要紧挨着输入框，不能悬在半空", dock.top - last.bottom < 120f)
    }

    @Test
    fun `消息列表铺到顶栏与输入框底下`() {
        show()

        val list = compose.onNode(hasScrollAction()).fetchSemanticsNode().boundsInRoot
        assertTrue("列表顶要到页面顶", list.top == 0f)
        assertTrue("列表底要越过输入框", list.bottom >= bounds(COMPOSER_DOCK_TAG).bottom)
        assertLastAboveDock()
    }

    @Test
    fun `输入框长高时停在末尾的列表继续贴底`() {
        show()

        draft.value = (1..8).joinToString("\n") { "第 $it 行草稿" }
        compose.waitForIdle()
        assertLastAboveDock()

        draft.value = ""
        compose.waitForIdle()
        assertLastAboveDock()
    }
}
