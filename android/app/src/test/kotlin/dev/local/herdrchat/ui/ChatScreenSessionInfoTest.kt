package dev.local.herdrchat.ui

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performSemanticsAction
import androidx.test.espresso.Espresso
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionInfo
import dev.local.herdrchat.ui.chat.CHAT_HEADER_TAG
import dev.local.herdrchat.ui.chat.SESSION_INFO_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 会话信息抽屉（session-info 02）：点头部弹出、bridge 那几项接上、开着时会话有动静再取、取失败不出错误态。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class ChatScreenSessionInfoTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private val agent = Agent(
        terminal = "t1",
        title = "会话",
        state = "working",
        turn = 3,
        model = "opus-5-5",
        effort = "medium",
        branch = "main",
    )

    private val snapshot = mutableStateOf(Snapshot(agents = listOf(agent), openTerminal = "t1"))

    private fun show(load: suspend (String) -> SessionInfo) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot.value,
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
                    loadSessionInfo = load,
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
    }

    @Test
    fun tappingHeaderOpensSheetWithAgentAndBridgeRows() {
        val asked = mutableListOf<String>()
        show { terminal ->
            asked += terminal
            SessionInfo(permissionMode = "bypassPermissions", skills = listOf("tdd", "grilling"))
        }
        compose.onNodeWithText("会话信息").assertDoesNotExistSafely()
        compose.onNodeWithTag(CHAT_HEADER_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithText("会话信息").assertExists()
        compose.onNodeWithText("opus-5-5 · medium").assertExists()
        compose.onNodeWithText("跳过所有确认").assertExists()
        compose.onNodeWithText("tdd · grilling").assertExists()
        assertEquals(listOf("t1"), asked)
    }

    @Test
    fun openSheetRefetchesWhenSessionMovesAndNotWhenClosed() {
        var calls = 0
        show {
            calls++
            SessionInfo()
        }
        // 抽屉没开：会话有动静不取
        snapshot.value = snapshot.value.copy(agents = listOf(agent.copy(turn = 4)))
        compose.waitForIdle()
        assertEquals(0, calls)

        compose.onNodeWithTag(CHAT_HEADER_TAG).performClick()
        compose.waitForIdle()
        assertEquals(1, calls)
        snapshot.value = snapshot.value.copy(agents = listOf(agent.copy(turn = 5)))
        compose.waitForIdle()
        assertEquals(2, calls)
        snapshot.value = snapshot.value.copy(agents = listOf(agent.copy(turn = 5, state = "done")))
        compose.waitForIdle()
        assertEquals(3, calls)
    }

    @Test
    fun bridgeRowsShowSkeletonUntilFetchSettlesAndAgainOnReopenAfterFailure() {
        var gate = CompletableDeferred<SessionInfo>()
        show { gate.await() }
        compose.onNodeWithTag(CHAT_HEADER_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话信息加载中…").assertExists()

        // 取失败：骨架换成报错卡；点重试又摆骨架
        gate.completeExceptionally(IllegalStateException("bridge 断了"))
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话信息加载中…").assertDoesNotExist()
        compose.onNodeWithText("其余几项没取到").assertExists()
        gate = CompletableDeferred()
        // 抽屉在 Robolectric 里落点不准，走语义点击
        compose.onNodeWithText("重试").performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话信息加载中…").assertExists()
        compose.onNodeWithText("其余几项没取到").assertDoesNotExist()
        gate.completeExceptionally(IllegalStateException("bridge 又断了"))
        compose.waitForIdle()

        // 关掉重开再取：又摆上，取到换成真内容
        gate = CompletableDeferred()
        Espresso.pressBack()
        compose.waitForIdle()
        compose.onNodeWithText("会话信息").assertDoesNotExist()
        compose.onNodeWithTag(CHAT_HEADER_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话信息加载中…").assertExists()
        gate.complete(SessionInfo(permissionMode = "bypassPermissions"))
        compose.waitForIdle()
        compose.onNodeWithContentDescription("会话信息加载中…").assertDoesNotExist()
        compose.onNodeWithText("跳过所有确认").assertExists()
    }

    @Test
    fun failedFetchStillShowsAgentRows() {
        show { error("bridge 断了") }
        compose.onNodeWithTag(CHAT_HEADER_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithText("会话信息").assertExists()
        // cwd 为空时头部副标题正好也是「main」，按文字全局找会撞上头部——限定在抽屉里找
        compose.onNode(hasAnyAncestor(hasTestTag(SESSION_INFO_TAG)) and hasText("main"), useUnmergedTree = true).assertExists()
    }
}

private fun androidx.compose.ui.test.SemanticsNodeInteraction.assertDoesNotExistSafely() = assertDoesNotExist()
