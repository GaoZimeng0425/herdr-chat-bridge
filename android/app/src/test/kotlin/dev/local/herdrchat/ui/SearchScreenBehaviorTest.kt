package dev.local.herdrchat.ui

import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 搜索 / 跳转（parity-1-discover 04）行为测试：Inbox 搜索框入口、搜索页的过滤 / 清除 / 回车不跳转 /
 * 点会话与点空间的去向 / 空态。只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class SearchScreenBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private val snapshot = Snapshot(
        agents = listOf(
            Agent(terminal = "t1", title = "重构签名体系", where = "MEETING / 2", state = "idle", cwd = "/Users/x/herdr-chat"),
            Agent(terminal = "t2", title = "整理 fixtures", where = "LAB / 1", state = "done"),
            Agent(terminal = "c1", title = "build server", where = "LAB / 1", parent = "t2", isAgent = false),
        ),
        spaces = listOf(
            Space(name = "MEETING", terminals = 2, agents = 1),
            Space(name = "LAB", terminals = 2, agents = 1),
            Space(name = "DOCS", terminals = 1, agents = 0),
        ),
    )

    private val opened = mutableListOf<String>()
    private val openedSpaces = mutableListOf<String>()

    private fun showSearch() {
        compose.setContent {
            HerdrTheme {
                SearchScreen(
                    snapshot = snapshot,
                    onBack = {},
                    onOpen = { opened += it.terminal },
                    onOpenSpace = { openedSpaces += it },
                )
            }
        }
        compose.waitForIdle()
    }

    private fun field() = compose.onNode(hasSetTextAction())

    @Test
    fun `Inbox 标题下有搜索框 点它进搜索页`() {
        var openedSearch = 0
        compose.setContent { HerdrTheme { InboxScreen(snapshot, onOpen = {}, onOpenSearch = { openedSearch++ }) } }
        compose.onNodeWithContentDescription("搜索会话和空间").performClick()
        assertEquals(1, openedSearch)
    }

    @Test
    fun `进搜索页自动聚焦 空词时列出全部会话和全部空间`() {
        showSearch()
        field().assertIsFocused()
        compose.onNodeWithText("重构签名体系").assertExists()
        compose.onNodeWithText("整理 fixtures").assertExists()
        compose.onNodeWithText("build server").assertExists() // 子会话挂在父卡里
        compose.onNodeWithText("DOCS").assertExists() // 没有会话的空间也列出
    }

    @Test
    fun `按项目目录搜 只剩命中的会话 空间组跟着过滤`() {
        showSearch()
        field().performTextInput("herdr-chat")
        compose.onNodeWithText("重构签名体系").assertExists()
        compose.onNodeWithText("整理 fixtures").assertDoesNotExist()
        compose.onNodeWithText("DOCS").assertDoesNotExist()
    }

    @Test
    fun `清除按钮只在有词时出现 点了清空`() {
        showSearch()
        compose.onNodeWithContentDescription("清除").assertDoesNotExist()
        field().performTextInput("fixtures")
        compose.onNodeWithText("重构签名体系").assertDoesNotExist()
        compose.onNodeWithContentDescription("清除").performClick()
        compose.onNodeWithText("重构签名体系").assertExists()
        compose.onNodeWithContentDescription("清除").assertDoesNotExist()
    }

    @Test
    fun `回车只收起键盘 不跳转`() {
        showSearch()
        field().performTextInput("签名")
        field().performImeAction()
        // 词和过滤结果原样保留
        compose.onNodeWithText("重构签名体系").assertExists()
        compose.onNodeWithText("整理 fixtures").assertDoesNotExist()
        assertTrue(opened.isEmpty())
        assertTrue(openedSpaces.isEmpty())
    }

    @Test
    fun `点会话卡开会话 点子会话行开子会话 点空间行进空间详情`() {
        showSearch()
        compose.onNodeWithText("重构签名体系").performClick()
        compose.onNodeWithText("build server").performClick()
        compose.onNodeWithText("DOCS").performClick()
        assertEquals(listOf("t1", "c1"), opened)
        // 交出去的是空间的身份：夹具里的空间没有 id，退回「name:名字」
        assertEquals(listOf("name:DOCS"), openedSpaces)
    }

    @Test
    fun `pad 搜索占左栏 点会话选中它 点空间切到 Spaces 并下钻 收起搜索`() {
        val selected = mutableListOf<String>()
        val tabs = mutableListOf<Int>()
        val drills = mutableListOf<String?>()
        val searchStates = mutableListOf<Boolean>()
        compose.setContent {
            HerdrTheme {
                PadShell(
                    snapshot = snapshot,
                    listFolders = null,
                    info = padWindowInfo(840f, 832f),
                    selected = null,
                    onSelect = { selected += it.terminal },
                    leftTab = 0,
                    onSelectTab = { tabs += it },
                    settingsOpen = false,
                    onToggleSettings = {},
                    drilledSpace = null,
                    onDrill = { drills += it },
                    detail = { _, _ -> },
                    searchOpen = true,
                    onSetSearch = { searchStates += it },
                    autoFocusSearch = false,
                )
            }
        }
        compose.onNode(hasSetTextAction()).assertExists()
        compose.onNodeWithText("重构签名体系").performClick()
        compose.onNodeWithText("DOCS").performClick()
        assertEquals(listOf("t1"), selected)
        assertEquals(listOf(1), tabs)
        assertEquals(listOf<String?>("name:DOCS"), drills)
        assertEquals(listOf(false), searchStates)
    }

    @Test
    fun `空词又没有数据时 空态说的是连接状况而不是没搜到`() {
        compose.setContent {
            HerdrTheme { SearchScreen(snapshot = Snapshot(), onBack = {}, onOpen = {}, onOpenSpace = {}, autoFocus = false) }
        }
        compose.onNodeWithText("未连接").assertExists()
        compose.onNodeWithText("没有匹配的会话或空间").assertDoesNotExist()
    }

    @Test
    fun `没有匹配时显示空态`() {
        showSearch()
        field().performTextInput("zzz-不存在")
        compose.onNodeWithText("没有匹配的会话或空间").assertExists()
    }
}
