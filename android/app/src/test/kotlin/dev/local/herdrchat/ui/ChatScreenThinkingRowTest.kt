package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 打字光标撤掉之后（2027-01-02 用户定）：会话页上的「在回复」反馈——正文在长就是反馈，别处是一行「思考中」，
 * 同一时刻最多一行（思考块、工具卡自带微光时不叠）。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenThinkingRowTest {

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
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
    }

    private fun thinkingRows() = compose.onAllNodesWithText("思考中")

    private fun replyingAt(anchor: ProjectedCursor.Anchor) = ProjectedCursor(replying = true, anchor = anchor)

    @Test
    fun `进行中的正文在长 不出思考中`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.TEXT, "正在说")), replyingAt(ProjectedCursor.Anchor.LiveBlock("b1")))
        thinkingRows().assertCountEquals(0)
        compose.onNodeWithText("正在说").assertIsDisplayed()
    }

    @Test
    fun `进行中的正文还没有字 出思考中`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.TEXT, "")), replyingAt(ProjectedCursor.Anchor.LiveBlock("b1")))
        thinkingRows().assertCountEquals(1)
    }

    @Test
    fun `锚定在已落盘的 AI 正文 不出思考中`() {
        show(listOf(user("u1", "问"), assistant("a1", "已经落盘的一段")), emptyList(), replyingAt(ProjectedCursor.Anchor.Entry("a1")))
        thinkingRows().assertCountEquals(0)
    }

    @Test
    fun `Claude 还没出字 一行思考中`() {
        show(listOf(assistant("a0", "上一轮"), user("u1", "新的一句")), emptyList(), replyingAt(ProjectedCursor.Anchor.Standalone))
        thinkingRows().assertCountEquals(1)
    }

    @Test
    fun `思考块进行中 只有它自己那一行`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.THINKING, "想着")), replyingAt(ProjectedCursor.Anchor.Standalone))
        thinkingRows().assertCountEquals(1)
    }

    @Test
    fun `末项是进行中的工具卡 不叠思考中`() {
        show(
            listOf(user("u1", "问"), assistant("a1", "先看看")),
            listOf(LiveBlock("b1", LiveBlockKind.TOOL, "", toolName = "Bash", summary = "ls")),
            replyingAt(ProjectedCursor.Anchor.None),
        )
        thinkingRows().assertCountEquals(0)
    }

    @Test
    fun `一轮结束后留下的思考不再是思考中`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", LiveBlockKind.THINKING, "想到一半")), ProjectedCursor())
        compose.onNodeWithText("已思考").assertIsDisplayed()
        thinkingRows().assertCountEquals(0)
    }
}
