package dev.local.herdrchat.ui

import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 点进会话的第一帧：打开会话的调用还没跑，快照里仍是上一条会话（或一条都没有），不能把它画出来。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class SnapshotForChatTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val previous = Snapshot(
        connState = BridgeState.Ready,
        agents = listOf(Agent(terminal = "t1", title = "上一条"), Agent(terminal = "t2", title = "这一条")),
        openTerminal = "t1",
        messages = listOf(UiMessage(id = "m1", role = "user", ts = "", parts = listOf(Part.Text("上一条会话的话")))),
        prompt = Prompt(terminal = "t1", requestId = "r1", content = PromptContent.Permission("Bash", "ls")),
        promptError = "没答上",
        openFailed = true,
        openError = "上一条的错误",
        refreshing = true,
        moreHistory = true,
        draft = "上一条的草稿",
    )

    private fun show(snapshot: Snapshot) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot,
                    draft = snapshot.draft,
                    onDraftChange = {},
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
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun `快照还是上一条会话 第一帧就是骨架屏 标题已是这一条`() {
        show(previous.forChat("t2"))
        compose.onNodeWithContentDescription("会话加载中…").assertExists()
        compose.onNodeWithText("这一条").assertExists()
        compose.onNodeWithText("上一条会话的话").assertDoesNotExist()
    }

    @Test
    fun `一条都没开过 第一帧是骨架屏 不是空会话`() {
        show(previous.copy(openTerminal = null, messages = emptyList(), openFailed = false).forChat("t2"))
        compose.onNodeWithContentDescription("会话加载中…").assertExists()
        compose.onNodeWithText("空会话").assertDoesNotExist()
    }

    @Test
    fun `上一条会话的确认卡 报错 草稿都不带过来 会话表照旧`() {
        val shown = previous.forChat("t2")
        assertEquals("t2", shown.openTerminal)
        assertTrue(shown.loading)
        assertFalse(shown.openFailed)
        assertFalse(shown.refreshing)
        assertFalse(shown.moreHistory)
        assertNull(shown.prompt)
        assertNull(shown.promptError)
        assertNull(shown.openError)
        assertEquals("", shown.draft)
        assertEquals(previous.agents, shown.agents)
    }

    @Test
    fun `同一条会话再点进来 画面原样留着`() {
        assertSame(previous, previous.forChat("t1"))
    }

    @Test
    fun `上次没打开成的会话再点进来 第一帧是骨架屏 不先闪加载失败`() {
        show(previous.forChat("t1", entering = true))
        compose.onNodeWithContentDescription("会话加载中…").assertExists()
        compose.onNodeWithText("会话加载失败").assertDoesNotExist()
    }

    @Test
    fun `加载过的会话再点进来 第一帧仍是原来的画面`() {
        val loaded = previous.copy(openFailed = false, openError = null)
        assertSame(loaded, loaded.forChat("t1", entering = true))
    }

    @Test
    fun `刚新建的会话 第一帧就说正在启动`() {
        show(previous.copy(startingTerminal = "t2").forChat("t2"))
        compose.onNodeWithText("正在启动 Claude Code…").assertExists()
    }
}
