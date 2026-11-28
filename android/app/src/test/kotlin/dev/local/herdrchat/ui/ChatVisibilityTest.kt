package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 会话页的可见性报告（parity-1-discover 01）：写已读只认「在眼前」——页面在组合中且 app 在前台。
 * 这里钉住 ChatScreen 如实报告：前台 → true；退到后台 / 离开页面 → false；回到前台 → true。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w800dp-h1280dp-xhdpi")
class ChatVisibilityTest {

    private val compose = createAndroidComposeRule<ComponentActivity>()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private var showing by mutableStateOf(true)
    private val visible = mutableListOf<Boolean>()

    private fun showChat() {
        compose.setContent {
            HerdrTheme {
                if (showing) {
                    ChatScreen(
                        snapshot = Snapshot(
                            agents = listOf(Agent(terminal = "t1", title = "会话")),
                            openTerminal = "t1",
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
                        onAnswerScreen = { _, _ -> },
                        onLoadEarlier = {},
                        onVisibleChange = { visible.add(it) },
                    )
                }
            }
        }
    }

    @Test
    fun `页面在前台时报可见 退到后台报不可见 回到前台再报可见`() {
        showChat()
        compose.waitForIdle()
        assertEquals(listOf(true), visible)

        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED) // 退到后台
        compose.waitForIdle()
        assertEquals(listOf(true, false), visible)

        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED) // 回来
        compose.waitForIdle()
        assertEquals(listOf(true, false, true), visible)
    }

    @Test
    fun `离开会话页报不可见`() {
        // 手机按返回 / pad 右栏切到设置：页面离开组合
        showChat()
        compose.waitForIdle()
        compose.runOnIdle { showing = false }
        compose.waitForIdle()
        assertEquals(listOf(true, false), visible)
    }
}
