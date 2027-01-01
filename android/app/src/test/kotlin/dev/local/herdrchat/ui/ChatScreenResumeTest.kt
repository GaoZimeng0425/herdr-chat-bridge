package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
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

/** 锁屏回来、断线重连、再点进同一条会话：消息留在屏上、看到哪还在哪。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenResumeTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private var retries = 0

    private fun user(n: Int) = UiMessage(id = "m$n", role = "user", ts = "", parts = listOf(Part.Text("第 $n 条消息")))

    private fun tall(n: Int) = UiMessage(
        id = "m$n",
        role = "assistant",
        ts = "",
        parts = listOf(Part.Text("长回复 $n 开头\n\n" + (1..60).joinToString("\n\n") { "长回复 $n 第 $it 段" })),
    )

    private fun screen(messages: List<UiMessage>) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
        openTerminal = "t1",
        messages = messages,
        listVersion = 1,
    )

    private fun show(initial: Snapshot): MutableState<Snapshot> {
        val state = mutableStateOf(initial)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = state.value,
                    draft = "",
                    onDraftChange = {},
                    onBack = {},
                    onSend = {},
                    onRetry = {},
                    onReopen = { retries++ },
                    onInterrupt = {},
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onLoadEarlier = {},
                    loadSessionInfo = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
        compose.waitForIdle()
        return state
    }

    /** 重开：先标「还没回来」，再到一份新整串。 */
    private fun MutableState<Snapshot>.reopenWith(messages: List<UiMessage>) {
        value = value.copy(refreshing = true)
        compose.waitForIdle()
        value = value.copy(messages = messages, refreshing = false, listVersion = value.listVersion + 1)
        compose.waitForIdle()
    }

    private fun top(key: String) = compose.onNodeWithTag(blockTestTag(key)).fetchSemanticsNode().positionInRoot.y

    @Test
    fun `看到一半锁屏 回来有新消息 位置纹丝不动`() {
        val messages = (1..40).map(::user)
        val state = show(screen(messages))
        compose.onNode(hasScrollAction()).performTouchInput { swipeDown() }
        compose.waitForIdle()
        val anchor = messages.first {
            runCatching { compose.onNodeWithText("第 ${it.id.drop(1)} 条消息").assertIsDisplayed() }.isSuccess
        }.id
        val before = top(anchor)

        state.reopenWith(messages + (41..60).map(::user))

        assertEquals(before, top(anchor), 1f)
    }

    @Test
    fun `停在长回复开头没滚过 回来有新消息 也不被拉走`() {
        val messages = (1..5).map(::user) + tall(6)
        val state = show(screen(messages))
        val before = top("m6:0")

        state.reopenWith(messages + (7..30).map(::user))

        assertEquals(before, top("m6:0"), 1f)
    }

    @Test
    fun `停在底部锁屏 回来跟到最新`() {
        val messages = (1..40).map(::user)
        val state = show(screen(messages))

        state.reopenWith(messages + (41..60).map(::user))

        compose.onNodeWithText("第 60 条消息").assertIsDisplayed()
    }

    @Test
    fun `再点进同一条会话 先看到上次的内容 新回复到了落在它开头`() {
        val messages = (1..5).map(::user) + tall(6)
        val state = show(screen(messages).copy(refreshing = true))
        compose.onNodeWithText("长回复 6 开头").assertIsDisplayed()

        state.value = state.value.copy(messages = messages + user(7) + tall(8), refreshing = false, listVersion = 2)
        compose.waitForIdle()

        compose.onNodeWithText("长回复 8 开头").assertIsDisplayed()
    }

    @Test
    fun `内容全换了 重新落到末尾`() {
        val state = show(screen((1..40).map(::user)))
        repeat(3) { compose.onNode(hasScrollAction()).performTouchInput { swipeDown() } }
        compose.waitForIdle()

        state.value = state.value.copy(messages = (101..160).map(::user), listVersion = 2, listGeneration = 1)
        compose.waitForIdle()

        compose.onNodeWithText("第 160 条消息").assertIsDisplayed()
    }

    @Test
    fun `一秒内回来不出提示 久了才说在更新 没更新成可点重试 消息一直在`() {
        compose.mainClock.autoAdvance = false
        val state = show(screen((1..40).map(::user)))
        state.value = state.value.copy(refreshing = true)
        pump(500)
        compose.onNodeWithText("更新中…").assertDoesNotExist()
        pump(800)
        compose.onNodeWithText("更新中…").assertIsDisplayed()
        compose.onNodeWithText("第 40 条消息").assertIsDisplayed()

        state.value = state.value.copy(refreshFailed = true)
        pump(100)
        compose.onNodeWithText("没更新成 · 点按重试").performClick()
        pump(100)
        assertTrue(retries == 1)
        compose.onNodeWithText("第 40 条消息").assertIsDisplayed()
    }

    private fun pump(ms: Long) {
        repeat((ms / 16).toInt()) {
            compose.mainClock.advanceTimeByFrame()
            compose.waitForIdle()
        }
    }
}
