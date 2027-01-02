package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Space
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
 * pad 双栏下的「点别处 blur」（2026-12-02 用户真机反馈「点击 session list 没有 blur」）：
 * 会话列表在左栏、聊天页在右栏，是两片独立区域——右栏 [ChatScreen] 内部挂的轻触失焦够不着左栏，
 * 所以左栏整体也要挂。只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w1280dp-h832dp-xhdpi")
class PadShellTapBlurTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val snapshot = Snapshot(
        agents = listOf(
            Agent(terminal = "t1", title = "重构签名体系", where = "MEETING / 2", state = "idle"),
            Agent(terminal = "t2", title = "整理 fixtures", where = "LAB / 1", state = "idle"),
        ),
        spaces = listOf(Space(name = "MEETING", terminals = 2, agents = 1), Space(name = "LAB", terminals = 2, agents = 1)),
    )

    /** 双栏：左栏列表，右栏是真的 ChatScreen（这样输入框、焦点、键盘控制器都走生产路径）。 */
    private fun show(selected: String?, searchOpen: Boolean = false) {
        compose.setContent {
            HerdrTheme {
                PadShell(
                    snapshot = snapshot,
                    listFolders = null,
                    info = padWindowInfo(1280f, 832f),
                    selected = selected,
                    onSelect = {},
                    leftTab = 0,
                    onSelectTab = {},
                    settingsOpen = false,
                    onToggleSettings = {},
                    drilledSpace = null,
                    onDrill = {},
                    detail = { sel, _ ->
                        if (sel != null) {
                            ChatScreen(
                                snapshot = snapshot.copy(
                                    openTerminal = sel,
                                    messages = listOf(
                                        dev.local.herdrchat.chat.UiMessage("m1", "user", "", listOf(Part.Text("第 1 条消息"))),
                                        dev.local.herdrchat.chat.UiMessage("m2", "assistant", "", listOf(Part.Text("第 2 条消息"))),
                                    ),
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
                                showBack = false,
                            )
                        }
                    },
                    searchOpen = searchOpen,
                    onSetSearch = {},
                    autoFocusSearch = false,
                )
            }
        }
        compose.waitForIdle()
    }

    private fun composer() = compose.onNodeWithTag(COMPOSER_INPUT_TAG)

    private fun focusComposer() {
        composer().performClick()
        compose.waitForIdle()
        composer().assertIsFocused()
    }

    @Test
    fun `右栏输入框聚焦后 点左栏会话列表 输入框失焦`() {
        show(selected = "t1")
        focusComposer()

        // 点左栏里另一张会话卡的标题（手指落在左栏，不在 ChatScreen 里）
        compose.onNodeWithText("整理 fixtures").performClick()
        compose.waitForIdle()

        composer().assertIsNotFocused()
    }

    @Test
    fun `右栏输入框聚焦后 点左栏空白处 输入框失焦`() {
        show(selected = "t1")
        focusComposer()

        // 点左栏顶部的搜索入口（左栏里、不是任何输入框，就是「别处」）
        compose.onNodeWithContentDescription("搜索会话和空间").performClick()
        compose.waitForIdle()

        composer().assertIsNotFocused()
    }

    @Test
    fun `右栏输入框聚焦后 在左栏列表上滑动 也失焦（像 html：外面任何操作都 blur）`() {
        show(selected = "t1")
        focusComposer()

        // 竖向滑动：手指落在输入框外面，不管之后是滚是点，焦点都该走
        compose.onNodeWithText("整理 fixtures").performTouchInput { swipeUp() }
        compose.waitForIdle()

        composer().assertIsNotFocused()
    }

    @Test
    fun `右栏输入框聚焦后 在左栏长按 也失焦`() {
        show(selected = "t1")
        focusComposer()

        compose.onNodeWithText("整理 fixtures").performTouchInput { longClick() }
        compose.waitForIdle()

        composer().assertIsNotFocused()
    }

    @Test
    fun `搜索页显示时 左栏不挂轻触失焦 搜索框自己的焦点保得住`() {
        // 右栏不放会话：搜索框是窗口里唯一的输入框
        show(selected = null, searchOpen = true)
        val searchField = compose.onNode(hasSetTextAction())
        searchField.performClick()
        compose.waitForIdle()
        searchField.assertIsFocused()

        // 点左栏搜索结果里的分组标题（左栏内部、不是输入框）：左栏此时不该清焦点
        compose.onNodeWithText("会话").performClick()
        compose.waitForIdle()
        searchField.assertIsFocused()
    }

    @Test
    fun `右栏输入框没聚焦时 点左栏照常选中 不出错`() {
        val selected = mutableListOf<String>()
        compose.setContent {
            HerdrTheme {
                PadShell(
                    snapshot = snapshot,
                    listFolders = null,
                    info = padWindowInfo(1280f, 832f),
                    selected = null,
                    onSelect = { selected += it.terminal },
                    leftTab = 0,
                    onSelectTab = {},
                    settingsOpen = false,
                    onToggleSettings = {},
                    drilledSpace = null,
                    onDrill = {},
                    detail = { _, _ -> },
                    searchOpen = false,
                    onSetSearch = {},
                    autoFocusSearch = false,
                )
            }
        }
        compose.onNodeWithText("整理 fixtures").performClick()
        compose.waitForIdle()
        assertEquals(listOf("t2"), selected)
    }
}
