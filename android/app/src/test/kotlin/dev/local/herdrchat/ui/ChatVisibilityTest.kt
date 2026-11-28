package dev.local.herdrchat.ui

import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 会话页的可见性报告（parity-1-discover 01）：写已读只认「在眼前」——页面在组合中且 app 在前台。
 * 这里钉住 ChatVisibility 如实报告：前台 → (会话, true)；退到后台 / 离开页面 → (会话, false)；
 * 回到前台 → true；页面换了所示会话 → 旧的 false、新的 true。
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
    private var terminal by mutableStateOf("t1")
    private val reports = mutableListOf<Pair<String, Boolean>>()

    private fun showPage() {
        compose.setContent {
            HerdrTheme {
                if (showing) {
                    ChatVisibility(terminal, onVisibleChange = { t, visible -> reports.add(t to visible) })
                }
            }
        }
    }

    @Test
    fun `页面在前台时报可见 退到后台报不可见 回到前台再报可见`() {
        showPage()
        compose.waitForIdle()
        assertEquals(listOf("t1" to true), reports)

        compose.activityRule.scenario.moveToState(Lifecycle.State.CREATED) // 退到后台
        compose.waitForIdle()
        assertEquals(listOf("t1" to true, "t1" to false), reports)

        compose.activityRule.scenario.moveToState(Lifecycle.State.RESUMED) // 回来
        compose.waitForIdle()
        assertEquals(listOf("t1" to true, "t1" to false, "t1" to true), reports)
    }

    @Test
    fun `离开会话页报不可见`() {
        // 手机按返回 / pad 右栏切到设置：页面离开组合
        showPage()
        compose.waitForIdle()
        compose.runOnIdle { showing = false }
        compose.waitForIdle()
        assertEquals(listOf("t1" to true, "t1" to false), reports)
    }

    @Test
    fun `页面换到另一个会话 旧的报不可见 新的报可见`() {
        // pad 右栏换会话：同一个组合位置，所示会话变了
        showPage()
        compose.waitForIdle()
        compose.runOnIdle { terminal = "t2" }
        compose.waitForIdle()
        assertTrue(reports.last { it.first == "t2" }.second)
        assertFalse(reports.last { it.first == "t1" }.second)
    }
}
