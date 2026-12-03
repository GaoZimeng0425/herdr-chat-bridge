package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 没装 Mods 的会话（mods-live-channel 10）：只有历史，列表底部一行不显眼的提示告诉用户为什么、怎么开启；
 * 发送与打断照常。只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenNoModsHintTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val hint = NO_MODS_HINT

    private fun screen(count: Int, modsConnected: Boolean?, state: String = "idle") = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "会话", state = state)),
        openTerminal = "t1",
        messages = (1..count).map { i ->
            UiMessage(id = "m$i", role = if (i % 2 == 0) "assistant" else "user", ts = "", parts = listOf(Part.Text("第 $i 条消息")))
        },
        modsConnected = modsConnected,
    )

    private class Calls {
        val sent = mutableListOf<String>()
        var interrupts = 0
    }

    private fun show(snapshot: Snapshot, draft: String = ""): Calls {
        val calls = Calls()
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot,
                    draft = draft,
                    onDraftChange = {},
                    onBack = {},
                    onSend = { calls.sent += it },
                    onRetry = {},
                    onReopen = {},
                    onInterrupt = { calls.interrupts += 1 },
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onLoadEarlier = {},
                    loadSessionInfo = null,
                    loadImage = null,
                )
            }
        }
        compose.waitForIdle()
        return calls
    }

    @Test
    fun `没装 Mods 的会话在列表末尾显示提示行`() {
        show(screen(4, modsConnected = false))

        compose.onNodeWithText(hint).assertIsDisplayed()
        val last = compose.onNodeWithTag(blockTestTag("m4:0")).fetchSemanticsNode().boundsInRoot
        val line = compose.onNodeWithText(hint).fetchSemanticsNode().boundsInRoot
        assertTrue("提示行要排在最后一条消息之后", line.top >= last.bottom)
    }

    @Test
    fun `Mods 在上报或状态未知时不显示提示行`() {
        show(screen(4, modsConnected = true))
        compose.onNodeWithText(hint).assertDoesNotExist()
    }

    @Test
    fun `快照还没到时不显示提示行`() {
        show(screen(4, modsConnected = null))
        compose.onNodeWithText(hint).assertDoesNotExist()
    }

    @Test
    fun `空会话没装 Mods 也显示提示行`() {
        show(screen(0, modsConnected = false))

        compose.onNodeWithText("空会话 · 从手机发第一句").assertIsDisplayed()
        compose.onNodeWithText(hint).assertIsDisplayed()
    }

    @Test
    fun `没装 Mods 时发送照常`() {
        val calls = show(screen(4, modsConnected = false), draft = "你好")

        compose.onNodeWithContentDescription("发送").performClick()

        assertEquals(listOf("你好"), calls.sent)
    }

    @Test
    fun `没装 Mods 时打断照常`() {
        val calls = show(screen(4, modsConnected = false, state = "working"))

        compose.onNodeWithContentDescription("停止").performClick()

        assertEquals(1, calls.interrupts)
    }
}
