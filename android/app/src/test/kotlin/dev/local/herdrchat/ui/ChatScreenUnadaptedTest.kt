package dev.local.herdrchat.ui

import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

private const val UNADAPTED = "opencode 还没接入：手机上看不到这条会话的内容"
private const val EMPTY = "空会话 · 从手机发第一句"

/**
 * 还没接入的 agent 的会话页占位（agent-adapters 01，2026-12-04 用户真机反馈）：Pad 上打开一条正在干活的
 * opencode 会话，正文写着「空会话 · 从手机发第一句」，而输入栏是「已工作 2m03s」——它在电脑上不是空的，
 * 只是 bridge 里还没有 opencode 的适配器、发的是空整串。空列表不能再一律说成空会话。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenUnadaptedTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private fun snapshot(app: String, state: String = "idle", adapterState: String? = null) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "测试会话", app = app, state = state)),
        openTerminal = "t1",
        messages = emptyList(),
        adapterState = adapterState,
    )

    private fun show(initial: Snapshot) {
        val snapshotState = mutableStateOf(initial)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshotState.value,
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
                    loadToolDetail = null,
                )
            }
        }
    }

    @Test
    fun `还没接入的 agent 空列表不说空会话 点名是哪种 agent`() {
        // 真机场景：opencode 正在干活，整串是空的、适配器状态缺省
        show(snapshot(app = "opencode", state = "working"))

        compose.onNodeWithText(UNADAPTED).assertIsDisplayed()
        compose.onNodeWithText(EMPTY).assertDoesNotExist()
    }

    @Test
    fun `接上了的 agent 空列表才是空会话`() {
        // 将来 opencode 有了适配器（状态正常）：刚开的新会话列表真的是空的
        show(snapshot(app = "opencode", adapterState = "ok"))

        compose.onNodeWithText(EMPTY).assertIsDisplayed()
        compose.onNodeWithText(UNADAPTED).assertDoesNotExist()
    }

    @Test
    fun `旧 bridge 不带适配器状态 Claude 会话照常是空会话`() {
        show(snapshot(app = "claude-code"))

        compose.onNodeWithText(EMPTY).assertIsDisplayed()
        compose.onNodeWithText(UNADAPTED).assertDoesNotExist()
    }
}
