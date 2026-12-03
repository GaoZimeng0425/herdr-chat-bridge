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
import dev.local.herdrchat.net.LiveEvent.BlockKind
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
 * 打字光标在会话页上（mods-live-channel 07，用户定「贴正文末尾」）：回复进行中、末项是 AI 正文时有一个光标，
 * 末项是你的话时单独一个，末项是工具卡时没有；一轮结束（replying = false）光标没了，被打断留下的半截还在。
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

    private fun show(
        messages: List<UiMessage>,
        live: List<LiveBlock>,
        replying: Boolean,
        projectedCursor: ProjectedCursor? = null,
    ) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = Snapshot(
                        agents = listOf(Agent(terminal = "t1", title = "会话", state = "working")),
                        openTerminal = "t1",
                        messages = messages,
                        liveBlocks = live,
                        replying = replying,
                        projectedCursor = projectedCursor,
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
                    loadSessionInfo = null,
                    loadImage = null,
                )
            }
        }
    }

    private fun cursors() = compose.onAllNodesWithTag(STREAMING_CURSOR_TAG, useUnmergedTree = true)

    @Test
    fun `回复进行中 末项是进行中的正文 有一个光标`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", BlockKind.TEXT, "正在说")), replying = true)
        cursors().assertCountEquals(1)
    }

    @Test
    fun `一轮结束 光标没了 被打断留下的半截还在`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", BlockKind.TEXT, "说到一半")), replying = false)
        cursors().assertCountEquals(0)
        compose.onNodeWithText("说到一半").assertIsDisplayed()
    }

    @Test
    fun `末项是刚落盘的 AI 正文 光标跟着它`() {
        show(listOf(user("u1", "问"), assistant("a1", "已经落盘的一段")), emptyList(), replying = true)
        cursors().assertCountEquals(1)
    }

    @Test
    fun `Claude 还没出字 末项是你的话 单独一个光标`() {
        show(listOf(assistant("a0", "上一轮")), listOf(LiveBlock("b1", BlockKind.USER_INPUT, "新的一句")), replying = true)
        cursors().assertCountEquals(1)
    }

    @Test
    fun `末项是工具卡 不画光标`() {
        show(
            listOf(user("u1", "问"), assistant("a1", "先看看")),
            listOf(LiveBlock("b1", BlockKind.TOOL, "", toolName = "Bash", summary = "ls")),
            replying = true,
        )
        cursors().assertCountEquals(0)
    }

    @Test
    fun `一轮结束后留下的思考不再是思考中`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", BlockKind.THINKING, "想到一半")), replying = false)
        compose.onNodeWithText("已思考").assertIsDisplayed()
        compose.onAllNodesWithText("思考中").assertCountEquals(0)
    }

    @Test
    fun `末块是没闭合的代码块 光标另起一行 仍只有一个`() {
        show(listOf(user("u1", "问")), listOf(LiveBlock("b1", BlockKind.TEXT, "看：\n\n```kotlin\nval a = 1")), replying = true)
        cursors().assertCountEquals(1)
    }

    @Test
    fun `新消息模型下光标服从服务端锚定 不再由手机自行推断`() {
        // 末项明明是进行中的正文且 replying=true，但服务端说不画（anchor=None），手机不画
        show(
            listOf(user("u1", "问")),
            listOf(LiveBlock("b1", BlockKind.TEXT, "正在说")),
            replying = true,
            projectedCursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.None),
        )
        cursors().assertCountEquals(0)
    }

    @Test
    fun `新消息模型下服务端锚定到已落盘条目时画一个光标`() {
        show(
            listOf(user("u1", "问"), assistant("a1", "已落盘的一段")),
            emptyList(),
            replying = true,
            projectedCursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.Entry("a1")),
        )
        cursors().assertCountEquals(1)
    }
}
