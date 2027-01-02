package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.ui.chat.STREAMING_CURSOR_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 打字光标在会话页上（mods-live-channel 07，用户定「贴正文末尾」；message-model 04 起落点照投影层的锚定）：锚定在正文
 * 时贴着它有一个光标，单独一行时一个，不给锚定时没有；一轮结束（replying = false）光标没了，被打断留下的半截还在。
 * 只看语义树里光标节点的个数（它是行内占位里的组件，要看未合并的树）。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenCursorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private fun user(id: String, text: String) = UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(text)))

    private fun assistant(id: String, text: String) =
        UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Text(text)))

    private fun show(messages: List<UiMessage>, live: List<LiveBlock>, cursor: ProjectedCursor) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = Snapshot(
                        agents = listOf(Agent(terminal = "t1", title = "会话", state = "working")),
                        openTerminal = "t1",
                        messages = messages,
                        liveBlocks = live,
                        projectedCursor = cursor,
                    ),
                    draft = "",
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
    }

    private fun cursors() = compose.onAllNodesWithTag(STREAMING_CURSOR_TAG, useUnmergedTree = true)

    private fun replyingAt(anchor: ProjectedCursor.Anchor) = ProjectedCursor(replying = true, anchor = anchor)

    @Test
    fun `锚定在进行中的正文 有一个光标`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.TEXT, "正在说")), replyingAt(ProjectedCursor.Anchor.LiveBlock("b1")))
        cursors().assertCountEquals(1)
    }

    @Test
    fun `一轮结束 光标没了 被打断留下的半截还在`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.TEXT, "说到一半")), ProjectedCursor())
        cursors().assertCountEquals(0)
        compose.onNodeWithText("说到一半").assertIsDisplayed()
    }

    @Test
    fun `锚定在已落盘的 AI 正文 光标跟着它`() {
        show(listOf(user("u1", "问"), assistant("a1", "已经落盘的一段")), emptyList(), replyingAt(ProjectedCursor.Anchor.Entry("a1")))
        cursors().assertCountEquals(1)
    }

    @Test
    fun `Claude 还没出字 单独一个光标`() {
        show(listOf(assistant("a0", "上一轮"), user("u1", "新的一句")), emptyList(), replyingAt(ProjectedCursor.Anchor.Standalone))
        cursors().assertCountEquals(1)
    }

    @Test
    fun `末项是工具卡 投影层不给锚定 不画光标`() {
        show(
            listOf(user("u1", "问"), assistant("a1", "先看看")),
            listOf(LiveBlock("b1", LiveBlockKind.TOOL, "", toolName = "Bash", summary = "ls")),
            replyingAt(ProjectedCursor.Anchor.None),
        )
        cursors().assertCountEquals(0)
    }

    @Test
    fun `服务端说不画 末项是进行中的正文也不自行推断`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.TEXT, "正在说")), replyingAt(ProjectedCursor.Anchor.None))
        cursors().assertCountEquals(0)
    }

    @Test
    fun `一轮结束后留下的思考不再是思考中`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.THINKING, "想到一半")), ProjectedCursor())
        compose.onNodeWithText("已思考").assertIsDisplayed()
        compose.onAllNodesWithText("思考中").assertCountEquals(0)
    }

    @Test
    fun `末块是没闭合的代码块 光标另起一行 仍只有一个`() {
        show(
            listOf(user("u1", "问")),
            listOf(LiveBlock("b1", LiveBlockKind.TEXT, "看：\n\n```kotlin\nval a = 1")),
            replyingAt(ProjectedCursor.Anchor.LiveBlock("b1")),
        )
        cursors().assertCountEquals(1)
    }
}
