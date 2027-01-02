package dev.local.herdrchat.ui

import android.content.ClipboardManager
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.chat.TOOL_DETAIL_CHUNK_TAG
import dev.local.herdrchat.ui.chat.TOOL_DETAIL_FAILED
import dev.local.herdrchat.ui.chat.TOOL_DETAIL_LOADING_TAG
import dev.local.herdrchat.ui.chat.TOOL_DETAIL_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 会话页里的工具调用详情（tool-detail）：点已落盘的工具行 → 按调用号向 bridge 取 → 整屏分段显示；进行中的卡点不开；
 * 长按行仍复制摘要与预览；拿不到可点按重试；复制整份；返回收起、再开重取；长输出按块显示。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ChatScreenToolDetailTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private val bash = Part.Tool(toolUseId = "call-1", name = "Bash", summary = "跑一遍单测", result = ToolResult(ok = true))

    private val running = LiveBlock("b1", LiveBlockKind.TOOL, "", toolName = "Bash", summary = "正在跑单测")

    private val detail = ToolDetail(
        name = "Bash",
        ok = true,
        sections = listOf(
            ToolDetailSection(ToolDetailSection.Kind.Text, "命令", "npm test"),
            ToolDetailSection(ToolDetailSection.Kind.Text, "输出", "593 tests\n全部通过"),
        ),
    )

    private fun show(
        tools: List<Part.Tool> = listOf(bash),
        liveBlocks: List<LiveBlock> = emptyList(),
        load: suspend (terminal: String, toolUseId: String) -> ToolDetail,
    ) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = Snapshot(
                        agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
                        openTerminal = "t1",
                        messages = tools.map { UiMessage(id = "a-${it.toolUseId}", role = "assistant", ts = "", parts = listOf(it)) },
                        liveBlocks = liveBlocks,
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
                    loadToolDetail = load,
                    // 「返回」只留给详情页的返回箭头（会话页头部的不画）
                    showBack = false,
                )
            }
        }
        compose.waitForIdle()
    }

    private fun openDetail() {
        compose.onNodeWithText("跑一遍单测").performClick()
        compose.waitForIdle()
    }

    private fun detailNodes() = compose.onAllNodesWithTag(TOOL_DETAIL_TAG).fetchSemanticsNodes()

    private fun clipboard(): String? {
        val manager = RuntimeEnvironment.getApplication().getSystemService(ClipboardManager::class.java)
        return manager.primaryClip?.getItemAt(0)?.coerceToText(null)?.toString()
    }

    /** 此刻组合在列表里的正文块各自的文字。 */
    private fun chunkTexts(): List<String> =
        compose.onAllNodesWithTag(TOOL_DETAIL_CHUNK_TAG).fetchSemanticsNodes().map { node ->
            node.config.getOrNull(SemanticsProperties.Text)?.joinToString("") { it.text } ?: ""
        }

    @Test
    fun `点已落盘的工具行 按调用号取详情 取到前加载中 取到后分段显示`() {
        val gate = CompletableDeferred<ToolDetail>()
        val asked = mutableListOf<Pair<String, String>>()
        show(load = { terminal, id ->
            asked += terminal to id
            gate.await()
        })

        openDetail()
        assertEquals(listOf("t1" to "call-1"), asked)
        compose.onNodeWithTag(TOOL_DETAIL_LOADING_TAG).assertIsDisplayed()

        gate.complete(detail)
        compose.waitForIdle()
        compose.onNodeWithText("命令").assertIsDisplayed()
        compose.onNodeWithText("npm test").assertIsDisplayed()
        compose.onNodeWithText("输出").assertIsDisplayed()
        compose.onNodeWithText("593 tests\n全部通过").assertIsDisplayed()
        compose.onNodeWithText("Bash · 成功").assertIsDisplayed()
    }

    @Test
    fun `进行中的工具卡点不开 不取`() {
        val asked = mutableListOf<String>()
        show(
            tools = emptyList(),
            liveBlocks = listOf(running),
            load = { _, id ->
                asked += id
                detail
            },
        )

        compose.onNodeWithText("正在跑单测").performClick()
        compose.waitForIdle()
        assertEquals(emptyList<String>(), asked)
        assertTrue(detailNodes().isEmpty())
    }

    @Test
    fun `长按工具行仍然复制摘要与预览 不打开详情`() {
        show(
            tools = listOf(bash.copy(result = ToolResult(ok = true, preview = "BUILD SUCCESSFUL"))),
            load = { _, _ -> detail },
        )

        compose.onNodeWithText("跑一遍单测").performTouchInput { longClick() }
        compose.waitForIdle()
        compose.onNodeWithText("已复制").assertIsDisplayed()
        assertEquals("跑一遍单测\nBUILD SUCCESSFUL", clipboard())
        assertTrue(detailNodes().isEmpty())
    }

    @Test
    fun `拿不到详情时提示可重试 点按重取`() {
        var calls = 0
        show(load = { _, _ ->
            calls++
            if (calls == 1) error("tool_unavailable: 还没写进会话文件") else detail
        })

        openDetail()
        compose.onNodeWithText(TOOL_DETAIL_FAILED).assertIsDisplayed()

        compose.onNodeWithText("重试").performClick()
        compose.waitForIdle()
        assertEquals(2, calls)
        compose.onNodeWithText("npm test").assertIsDisplayed()
    }

    @Test
    fun `详情里什么都没有 说清楚不留白`() {
        show(load = { _, _ -> detail.copy(sections = emptyList()) })
        openDetail()
        compose.onNodeWithText("这次调用没有内容").assertIsDisplayed()
    }

    @Test
    fun `内联改动拿不到是报错卡 点重试再取`() {
        var calls = 0
        val edit = Part.Tool(toolUseId = "call-2", name = "Edit", summary = "改一行", result = ToolResult(ok = true))
        show(tools = listOf(edit), load = { _, _ ->
            calls++
            if (calls == 1) error("连不上") else detail.copy(sections = listOf(ToolDetailSection(ToolDetailSection.Kind.Diff, "改动", "+新的一行")))
        })
        compose.onNodeWithText("改一行").performClick()
        compose.waitForIdle()
        compose.onNodeWithText(TOOL_DETAIL_FAILED).assertIsDisplayed()
        compose.onNodeWithText("重试").performClick()
        compose.waitForIdle()
        assertEquals(2, calls)
        compose.onNodeWithText("+新的一行").assertIsDisplayed()
    }

    @Test
    fun `复制钮把整份详情放进剪贴板`() {
        show(load = { _, _ -> detail })
        openDetail()
        compose.onNodeWithContentDescription("复制").performClick()
        compose.waitForIdle()

        compose.onNodeWithText("已复制").assertIsDisplayed()
        assertEquals("命令\nnpm test\n\n输出\n593 tests\n全部通过", clipboard())
    }

    @Test
    fun `返回箭头收起详情 再点开重取`() {
        var calls = 0
        show(load = { _, _ ->
            calls++
            detail
        })
        openDetail()
        compose.onNodeWithText("npm test").assertIsDisplayed()

        compose.onNodeWithContentDescription("返回").performClick()
        compose.waitForIdle()
        assertTrue(detailNodes().isEmpty())

        openDetail()
        compose.onNodeWithText("npm test").assertIsDisplayed()
        assertEquals(2, calls)
    }

    @Test
    fun `长输出按块显示 每块不超过两千字 一块装不下整段`() {
        val longOutput = (1..900).joinToString("\n") { "line $it: ok" }
        val big = detail.copy(sections = listOf(ToolDetailSection(ToolDetailSection.Kind.Text, "输出", longOutput)))
        show(load = { _, _ -> big })
        openDetail()

        compose.onNodeWithText("输出").assertIsDisplayed()
        val shown = chunkTexts()
        assertTrue(shown.isNotEmpty())
        assertTrue("每块不超过 2000 字，实际 ${shown[0].length}", shown[0].length <= 2000)
        assertTrue(shown[0].startsWith("line 1: ok"))
        assertFalse("一块装不下整段", shown[0].contains("line 900: ok"))
    }
}
