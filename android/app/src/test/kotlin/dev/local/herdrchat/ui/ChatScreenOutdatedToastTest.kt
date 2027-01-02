package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.junit4.createComposeRule
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 「版本旧」的会话（mods-outdated）进入时 Toast 一声：换一条同类会话（另一个终端）再弹一次；
 * 非 outdated 的会话不弹。Toast 的计数走 AppToast 的测试替身入口（与 AppToastTest 同一套计数实现，
 * 不真弹）；只数次数，不比文案（样式 / 文案不配测试，用户 2026-12-04 规定）。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenOutdatedToastTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private var shown = 0

    @Before
    fun setUp() {
        AppToast.reset()
        AppToast.factory = { _, _, _ ->
            object : AppToast.Handle {
                override fun show() {
                    shown += 1
                }

                override fun cancel() {}
            }
        }
    }

    @After
    fun tearDown() {
        AppToast.reset()
    }

    private fun screen(terminal: String, adapterState: String?) = Snapshot(
        agents = listOf(Agent(terminal = terminal, title = "会话", app = "claude-code", state = "idle")),
        openTerminal = terminal,
        messages = listOf(UiMessage(id = "m1", role = "user", ts = "", parts = listOf(Part.Text("第一条消息")))),
        adapterState = adapterState,
    )

    /** 显示会话页；返回可改的快照（模拟换会话）。 */
    private fun show(initial: Snapshot): MutableState<Snapshot> {
        val snapshot = mutableStateOf(initial)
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
                    loadSessionInfo = null,
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
        return snapshot
    }

    @Test
    fun `进入版本旧的会话时提示一次 换一条同类会话再提示一次`() {
        val snapshot = show(screen("t1", "outdated"))
        compose.waitForIdle()
        assertEquals(1, shown)

        snapshot.value = screen("t2", "outdated")
        compose.waitForIdle()
        assertEquals(2, shown)
    }

    @Test
    fun `不是版本旧的会话不提示`() {
        val snapshot = show(screen("t1", "ok"))
        compose.waitForIdle()
        assertEquals(0, shown)

        snapshot.value = screen("t2", null)
        compose.waitForIdle()
        assertEquals(0, shown)
    }
}
