package dev.local.herdrchat.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import dev.local.herdrchat.Chat
import dev.local.herdrchat.TerminalScreen
import dev.local.herdrchat.agentRoute
import dev.local.herdrchat.chat.SessionCardItem
import dev.local.herdrchat.net.Agent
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
 * 会话卡片 v2（session-card-v2）行为测试（spec 缝 3）：点父卡 / agent 子会话 / 普通程序子会话各回对应
 * 会话；未读由状态标记表达、状态短字消失；tools 角标显隐；只读终端画面手动刷新每点一次读一次屏。
 * 只读语义树，不比像素。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class SessionCardBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private fun agent(
        t: String,
        title: String,
        state: String?,
        parent: String = "",
        isAgent: Boolean = true,
        turn: Long = 0,
        seen: Long = 0,
        tools: Long = 0,
    ) = Agent(
        terminal = t, title = title, where = "MEETING / 1", state = state, parent = parent,
        isAgent = isAgent, turn = turn, seen = seen, tools = tools,
    )

    private fun showInbox(agents: List<Agent>, onOpen: (Agent) -> Unit = {}) {
        compose.setContent {
            HerdrTheme { InboxScreen(Snapshot(agents = agents), onOpen = onOpen) }
        }
        compose.waitForIdle()
    }

    private fun showCards(agents: List<Agent>) {
        compose.setContent {
            HerdrTheme { Column { agents.forEach { SessionCard(SessionCardItem(it), onOpen = {}) } } }
        }
        compose.waitForIdle()
    }

    // —— 点击分流 ——

    @Test
    fun `点父卡开父会话 点 agent 子会话行开它的会话 点普通程序子会话行开那个程序`() {
        val opened = mutableListOf<String>()
        showInbox(
            listOf(
                agent("p1", "父会话", "working"),
                agent("c1", "reviewer · 两轴评审", "working", parent = "p1"),
                agent("c2", "build · swift build", null, parent = "p1", isAgent = false),
            ),
            onOpen = { opened += it.terminal },
        )

        // 父卡主区与子会话区为同级点击节点：直接点父卡标题不压子行，点子行最左缘（连线缩进区）也只开子会话
        compose.onNodeWithText("父会话").performClick()
        compose.onNodeWithText("reviewer · 两轴评审").performTouchInput { click(Offset(2f, centerY)) }
        compose.onNodeWithText("build · swift build").performTouchInput { click(Offset(2f, centerY)) }

        assertEquals(listOf("p1", "c1", "c2"), opened)
    }

    @Test
    fun `点 agent 子会话经路由进会话页 点普通程序子会话进只读终端画面并可手动刷新再读一次屏`() {
        val agents = listOf(
            agent("p1", "父会话", "working"),
            agent("c1", "reviewer · 两轴评审", "working", parent = "p1"),
            agent("c2", "build · swift build", null, parent = "p1", isAgent = false),
        )
        var route by mutableStateOf<Any?>(null)
        var screenState by mutableStateOf<TerminalScreenUi>(TerminalScreenUi.Loading)
        val screenReads = mutableListOf<String>()

        fun readOnce(terminal: String) {
            screenReads += terminal
            screenState = TerminalScreenUi.Ready(text = "screen #$terminal #${screenReads.size}")
        }

        compose.setContent {
            HerdrTheme {
                when (val r = route) {
                    null -> InboxScreen(
                        Snapshot(agents = agents),
                        onOpen = {
                            val next = agentRoute(it)
                            route = next
                            if (next is TerminalScreen) readOnce(next.terminal)
                        },
                    )
                    is Chat -> ChatScreen(
                        snapshot = Snapshot(agents = agents, openTerminal = r.terminal),
                        draft = "",
                        onDraftChange = {},
                        onBack = { route = null },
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
                    is TerminalScreen -> TerminalScreenView(
                        title = agents.first { it.terminal == r.terminal }.title,
                        state = screenState,
                        onRefresh = { readOnce(r.terminal) },
                        onBack = { route = null },
                    )
                }
            }
        }
        compose.waitForIdle()

        // 1. 点 agent 子会话 → 进它的会话页（还没有消息：空会话占位）
        compose.onNodeWithText("reviewer · 两轴评审").performClick()
        compose.waitForIdle()
        assertEquals(Chat("c1"), route)
        compose.onNodeWithText("空会话").assertIsDisplayed()

        // 2. 返回列表，点普通程序子会话 → 进只读终端画面并读一次屏
        compose.onNodeWithContentDescription("返回").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("build · swift build").performClick()
        compose.waitForIdle()
        assertEquals(TerminalScreen("c2"), route)
        assertEquals(listOf("c2"), screenReads)
        compose.onNodeWithText("screen #c2 #1").assertIsDisplayed()

        // 3. 点手动刷新 → 再读一次屏并更新内容
        compose.onNodeWithContentDescription("刷新").performClick()
        compose.waitForIdle()
        assertEquals(listOf("c2", "c2"), screenReads)
        compose.onNodeWithText("screen #c2 #2").assertIsDisplayed()
    }

    @Test
    fun `第二行的纯数字 tab 显示为 #编号`() {
        showInbox(listOf(agent("p1", "父会话", "idle")))

        compose.onNodeWithText("MEETING / #1").assertExists()
    }

    @Test
    fun `上下文用量条：查得到窗口才显示 百分比可被读屏念出`() {
        showCards(
            listOf(
                agent("k1", "过半", "working").copy(contextUsedTokens = 650_000, contextWindowTokens = 1_000_000),
                agent("k2", "查不到窗口", "idle").copy(contextUsedTokens = 1_500, contextWindowTokens = 0),
            ),
        )

        compose.onNodeWithContentDescription("上下文已用 65%").assertIsDisplayed()
        compose.onAllNodes(hasContentDescription("上下文已用", substring = true)).assertCountEquals(1)
    }

    @Test
    fun `子会话只以子行出现不另占卡 父会话不在列表里时独立成卡`() {
        showInbox(
            listOf(
                agent("p1", "父会话", "idle"),
                agent("c1", "reviewer · 两轴评审", "working", parent = "p1"),
                agent("c9", "孤儿程序", null, parent = "gone", isAgent = false),
            ),
        )

        compose.onAllNodesWithText("reviewer · 两轴评审").assertCountEquals(1)
        compose.onNodeWithText("孤儿程序").assertIsDisplayed()
    }

    // —— 状态标记、未读、tools 角标 ——

    @Test
    fun `未读由状态标记表达并落在没看过的那张卡上 状态短字消失`() {
        showCards(
            listOf(
                agent("d1", "没看过", "done", turn = 5, seen = 4),
                agent("d2", "看过了", "done", turn = 5, seen = 5),
            ),
        )

        compose.onAllNodesWithContentDescription("未读").assertCountEquals(1)
        val markTop = compose.onNodeWithContentDescription("未读").fetchSemanticsNode().boundsInRoot.top
        val secondCardTop = compose.onNodeWithText("看过了").fetchSemanticsNode().boundsInRoot.top
        assertTrue("未读标记要落在「没看过」那张卡上", markTop < secondCardTop)
        compose.onNodeWithText("完成").assertDoesNotExist()
    }

    @Test
    fun `tools 角标：为 0 不显示 有则显数字 超过 99 显 99+`() {
        showCards(
            listOf(
                agent("a1", "空闲的", "idle", tools = 0),
                agent("a2", "两件事", "working", tools = 2),
                agent("a3", "很多事", "working", tools = 140),
            ),
        )

        compose.onAllNodes(hasContentDescription("并行工具 ", substring = true)).assertCountEquals(2)
        compose.onNodeWithContentDescription("并行工具 2").assertIsDisplayed()
        compose.onNodeWithContentDescription("并行工具 99+").assertIsDisplayed()
    }

    // —— 只读终端画面 ——

    @Test
    fun `只读终端画面：读出后显示原文 刷新每点一次读一次屏`() {
        var refreshes = 0
        compose.setContent {
            HerdrTheme {
                TerminalScreenView(
                    title = "build",
                    state = TerminalScreenUi.Ready(text = "Build complete!"),
                    onRefresh = { refreshes += 1 },
                    onBack = {},
                )
            }
        }
        compose.waitForIdle()

        compose.onNodeWithText("Build complete!").assertIsDisplayed()
        compose.onNodeWithContentDescription("刷新").assertIsEnabled()
        assertEquals(0, refreshes)

        compose.onNodeWithContentDescription("刷新").performClick()
        compose.onNodeWithContentDescription("刷新").performClick()

        assertEquals(2, refreshes)
    }

    @Test
    fun `只读终端画面：读取中不响应刷新 失败态显示原因且重试再读一次`() {
        var refreshes = 0
        var state by mutableStateOf<TerminalScreenUi>(TerminalScreenUi.Loading)
        compose.setContent {
            HerdrTheme {
                TerminalScreenView(title = "build", state = state, onRefresh = { refreshes += 1 }, onBack = {})
            }
        }
        compose.waitForIdle()

        compose.onNodeWithContentDescription("正在读取终端画面…").assertIsDisplayed()
        compose.onNodeWithContentDescription("刷新").assertIsNotEnabled()
        compose.onNodeWithContentDescription("刷新").performClick()
        compose.waitForIdle()
        assertEquals(0, refreshes)

        state = TerminalScreenUi.Failed("hc read: connection closed")
        compose.waitForIdle()
        compose.onNodeWithText("hc read: connection closed").assertIsDisplayed()
        compose.onNodeWithContentDescription("刷新").assertIsEnabled()
        compose.onNodeWithText("重试").performClick()
        compose.waitForIdle()

        assertEquals(1, refreshes)
    }
}
