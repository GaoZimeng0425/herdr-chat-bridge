package dev.local.herdrchat.ui

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import dev.local.herdrchat.chat.SessionCardItem
import dev.local.herdrchat.chat.SessionMenu
import dev.local.herdrchat.chat.closeTabFailure
import dev.local.herdrchat.chat.closeTabLines
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionActionCalls
import dev.local.herdrchat.net.TabInfo
import dev.local.herdrchat.net.TabTerminal
import dev.local.herdrchat.ui.theme.HerdrTheme
import io.grpc.Status
import io.grpc.StatusException
import io.grpc.StatusRuntimeException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 长按会话卡片：出面板、置顶的即时反馈与回退、关标签页要先确认。下游全是假的。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class SessionActionsTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private val tab = TabInfo(
        tab = "tb1",
        tabName = "2",
        spaceName = "演示",
        terminals = listOf(TabTerminal("t1", "claude-code", "working"), TabTerminal("t2")),
    )

    private class Calls(private val tab: TabInfo, private val labelFails: Boolean = false) : SessionActionCalls {
        val log = mutableListOf<String>()
        override suspend fun setLabel(terminal: String, key: String, value: String) {
            log += "label $terminal $key=$value"
            if (labelFails) throw StatusException(Status.UNAVAILABLE)
        }
        override suspend fun inspectTab(terminal: String): TabInfo = tab.also { log += "inspect $terminal" }
        override suspend fun closeTab(terminal: String, seen: TabInfo) {
            log += "close $terminal ${seen.tab}"
        }
    }

    private val said = mutableListOf<String>()
    private val closed = mutableListOf<Set<String>>()

    private fun controller(calls: SessionActionCalls) =
        SessionActionsController(CoroutineScope(Dispatchers.Unconfined), calls, { said += it }, {}, { closed += it })

    @Test
    fun `长按卡片打开那条会话的面板 点按照常打开`() {
        val menus = mutableListOf<String>()
        val opened = mutableListOf<String>()
        compose.setContent {
            HerdrTheme {
                CompositionLocalProvider(LocalSessionMenu provides { agent: Agent -> menus += agent.terminal }) {
                    SessionCard(SessionCardItem(Agent(terminal = "t1", title = "会话甲", state = "idle")), onOpen = { opened += it.terminal })
                }
            }
        }
        compose.onNodeWithText("会话甲").performTouchInput { longClick() }
        compose.runOnIdle { assertEquals(listOf("t1") to emptyList<String>(), menus to opened) }
        compose.onNodeWithText("会话甲").performClick()
        compose.runOnIdle { assertEquals(listOf("t1"), opened) }
    }

    @Test
    fun `置顶立刻生效 写空串是取消 失败回到原样并说一声`() {
        val calls = Calls(tab)
        val controller = controller(calls)
        controller.setPinned("t1", true)
        assertEquals(mapOf("t1" to true), controller.pinOverrides)
        controller.onAgents(listOf(Agent(terminal = "t1", pinned = true)), snapshot = false)
        assertTrue(controller.pinOverrides.isEmpty())
        controller.setPinned("t1", false)
        assertEquals(listOf("label t1 herdr.pinned=1", "label t1 herdr.pinned="), calls.log)

        val failing = controller(Calls(tab, labelFails = true))
        failing.setPinned("t1", true)
        assertTrue(failing.pinOverrides.isEmpty())
        assertEquals(listOf("没能置顶：连不上 Mac"), said)
    }

    /** 每次下游调用都等测试放行。 */
    private class Held(private val tab: TabInfo) : SessionActionCalls {
        val labels = mutableListOf<CompletableDeferred<Unit>>()
        val inspects = mutableListOf<CompletableDeferred<TabInfo>>()
        override suspend fun setLabel(terminal: String, key: String, value: String) =
            CompletableDeferred<Unit>().also { labels += it }.await()
        override suspend fun inspectTab(terminal: String) = CompletableDeferred<TabInfo>().also { inspects += it }.await()
        override suspend fun closeTab(terminal: String, seen: TabInfo) = error("用不到")
    }

    @Test
    fun `刚置顶又取消 路上推来的旧样子不闪回 各次的回执只算自己那次`() {
        val calls = Held(tab)
        val controller = controller(calls)
        fun push(pinned: Boolean) = controller.onAgents(listOf(Agent(terminal = "t1", pinned = pinned)), snapshot = false)

        controller.setPinned("t1", true)
        controller.setPinned("t1", false)
        push(false) // 别的会话有动静带来的一次，还是点之前的样子
        calls.labels[0].complete(Unit)
        push(true) // 第一次点的结果
        assertEquals(mapOf("t1" to false), controller.pinOverrides)
        push(false)
        calls.labels[1].complete(Unit) // 推来的比回执先到，也算数
        assertTrue(controller.pinOverrides.isEmpty())

        controller.setPinned("t1", true)
        controller.setPinned("t1", false)
        calls.labels[2].completeExceptionally(StatusException(Status.UNAVAILABLE))
        assertEquals(mapOf("t1" to false), controller.pinOverrides)
    }

    @Test
    fun `查标签页的失败回来晚了 不关掉已经换成别的会话的面板`() {
        val calls = Held(tab)
        val controller = controller(calls)
        controller.askClose("t1")
        controller.dismiss()
        controller.open("t2")
        calls.inspects.single().completeExceptionally(StatusException(Status.UNAVAILABLE))
        assertEquals(SessionMenu.Actions("t2"), controller.menu.value)
        assertTrue(said.isEmpty())
    }

    @Test
    fun `关的时候断线或超时 说不准关没关 其余才说没关成`() {
        val unsure = "和 Mac 的连接断了，不确定关没关，到 Mac 上看一眼"
        assertEquals(unsure, closeTabFailure(StatusException(Status.UNAVAILABLE)))
        assertEquals(unsure, closeTabFailure(StatusRuntimeException(Status.DEADLINE_EXCEEDED)))
        assertEquals(
            "编的说明",
            closeTabFailure(StatusException(Status.UNAVAILABLE.withDescription("close_tab_unconfirmed: 编的说明"))),
        )
        assertEquals(
            "没关成：编的原因",
            closeTabFailure(StatusException(Status.FAILED_PRECONDITION.withDescription("close_tab_failed: 编的原因"))),
        )
    }

    @Test
    fun `关标签页先问里面有什么 确认了才关`() {
        val calls = Calls(tab)
        val controller = controller(calls)
        controller.askClose("t1")
        assertEquals(listOf("inspect t1"), calls.log)
        assertEquals(SessionMenu.Confirm("t1", tab), controller.menu.value)
        controller.confirmClose()
        assertEquals(listOf("inspect t1", "close t1 tb1"), calls.log)
        assertEquals(listOf(setOf("t1", "t2")), closed)
    }

    @Test
    fun `确认文案写明几个终端 正在回复的 子任务与空间`() {
        val lines = closeTabLines(tab.copy(subAgents = 2, closesSpace = true)) { if (it == "t1") "会话甲" else null }
        assertEquals(
            listOf(
                "空间「演示」的标签页 2，里面有 2 个终端，都会结束：",
                "· Claude Code（正在回复） · 会话甲",
                "· 普通终端",
                "它们派出的 2 个子任务也会一起结束",
                "这是空间里最后一个标签页，空间也会一起关掉",
                "关掉就撤不回来。",
            ),
            lines,
        )
    }

    @Test
    fun `确认面板上有关闭与取消`() {
        var confirmed = false
        compose.setContent {
            HerdrTheme {
                SessionActionContent(SessionMenu.Confirm("t1", tab), emptyList(), { _, _ -> }, {}, { confirmed = true }, {})
            }
        }
        compose.onNodeWithText("取消").assertIsDisplayed()
        compose.onNodeWithText("关闭").performClick()
        compose.runOnIdle { assertTrue(confirmed) }
    }
}
