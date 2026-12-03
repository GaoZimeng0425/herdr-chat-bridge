package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.swipeUp
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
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
import kotlin.math.abs

/**
 * 会话页「滑到顶部自动加载更早 + 保持视口不动」的行为测试：
 * - 不再摆手动点击的「↑ 加载更早」按钮；进入长会话时不误触发；
 * - 往上滑到顶部附近自动触发加载，加载中浮层不挤压消息位置；
 * - 更早的消息从上面补进来后，用户眼前的消息在屏幕上纹丝不动（既不跳到最顶，也不被拉回底部），
 *   用户自己继续往上滑就能看到更早的消息；
 * - 短列表、跨页合并工具组、加载失败不死循环且再滑可重试。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenLoadEarlierTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    private fun user(id: String, text: String) =
        UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(text)))

    private fun toolMsg(id: String, toolId: String) =
        UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Tool(toolId, "Read", "读 $toolId", null)))

    private fun screen(
        messages: List<UiMessage>,
        moreHistory: Boolean = true,
        loadingEarlier: Boolean = false,
        historyCursor: String = "c1",
    ) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
        openTerminal = "t1",
        messages = messages,
        moreHistory = moreHistory,
        loadingEarlier = loadingEarlier,
        historyCursor = historyCursor,
    )

    private fun show(
        initial: Snapshot,
        onLoadEarlier: () -> Unit = {},
    ): MutableState<Snapshot> {
        val state = mutableStateOf(initial)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = state.value,
                    draft = "",
                    onDraftChange = {},
                    onBack = {},
                    onSend = {},
                    onRetry = {},
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onLoadEarlier = { onLoadEarlier() },
                    loadSessionInfo = null,
                    loadImage = null,
                )
            }
        }
        compose.waitForIdle()
        return state
    }

    private fun scrollListToTop() {
        val list = compose.onNode(hasScrollAction())
        repeat(15) {
            list.performTouchInput { swipeDown() }
            compose.waitForIdle()
        }
    }

    @Test
    fun `进入长会话停在底部 不误触发加载更早 且不再显示手动加载按钮`() {
        var calls = 0
        val messages = (1..40).map { user("m$it", "第 $it 条消息") }
        show(screen(messages, moreHistory = true)) { calls++ }

        assertEquals(0, calls)
        compose.onNodeWithText("第 40 条消息").assertIsDisplayed()
        compose.onNodeWithText("↑ 加载更早").assertDoesNotExist()
    }

    @Test
    fun `滑到顶部自动触发加载 加载中浮层不挤压消息 前插更早消息后视口纹丝不动且可自行上滑看到旧消息`() {
        var calls = 0
        val initial = (31..60).map { user("m$it", "第 $it 条消息") }
        lateinit var state: MutableState<Snapshot>
        state = show(screen(initial, moreHistory = true, historyCursor = "c1")) {
            calls++
            state.value = state.value.copy(loadingEarlier = true)
        }

        // 一路滑到顶部 → 自动触发加载更早，此时「第 31 条消息」就在屏幕上方，且不再有手动点击按钮
        scrollListToTop()
        assertEquals("滑到顶应自动触发一次加载更早", 1, calls)
        compose.onNodeWithText("↑ 加载更早").assertDoesNotExist()
        compose.onNodeWithText("加载更早…").assertIsDisplayed()
        compose.onNodeWithText("第 31 条消息").assertIsDisplayed()
        val topWhileLoading = compose.onNodeWithTag(blockTestTag("m31")).fetchSemanticsNode().boundsInRoot.top

        // 顶部浮层消失/存在不挤压消息，且前插 30 条更早消息后，第 31 条仍留在完全相同的屏幕位置
        val older = (1..30).map { user("m$it", "第 $it 条消息") }
        state.value = state.value.copy(
            messages = older + initial,
            moreHistory = true,
            loadingEarlier = false,
            historyCursor = "c2",
        )
        compose.waitForIdle()

        // 视口钉在原消息上：既没跳到刚插进来的第 1 条，也没被拉回底部的第 60 条
        compose.onNodeWithText("第 31 条消息").assertIsDisplayed()
        val topAfterPrepend = compose.onNodeWithTag(blockTestTag("m31")).fetchSemanticsNode().boundsInRoot.top
        assertTrue(
            "前插更早消息后原顶部消息位置漂移：前=$topWhileLoading 后=$topAfterPrepend",
            abs(topAfterPrepend - topWhileLoading) <= 2f,
        )
        assertTrue("不应跳到新加载的最老消息（第 1 条）", compose.onAllNodesWithText("第 1 条消息").fetchSemanticsNodes().isEmpty())
        assertTrue("不应被拉回底部（第 60 条）", compose.onAllNodesWithText("第 60 条消息").fetchSemanticsNodes().isEmpty())
        // 视口已经远离新顶部，绝不再连环触发第二次加载
        assertEquals(1, calls)

        // 用户自己继续轻轻往上滑（短拖半屏），自然看到刚补进来的更早消息（第 30 条）
        compose.onNode(hasScrollAction()).performTouchInput {
            swipe(
                start = Offset(centerX, top + 120f),
                end = Offset(centerX, top + 360f),
                durationMillis = 200,
            )
        }
        compose.waitForIdle()
        compose.onNodeWithText("第 30 条消息").assertIsDisplayed()
    }

    @Test
    fun `短列表加载更早后 原有消息与紧邻的更早消息都在屏内 不跳到最顶第 1 条`() {
        val initial = listOf(user("m31", "第 31 条消息"), user("m32", "第 32 条消息"))
        var calls = 0
        val state = show(screen(initial, moreHistory = true, historyCursor = "c1")) { calls++ }
        assertEquals("短列表满屏内即见顶应自动触发一次补页", 1, calls)

        val older = (1..30).map { user("m$it", "第 $it 条消息") }
        state.value = state.value.copy(
            messages = older + initial,
            moreHistory = false,
            loadingEarlier = false,
            historyCursor = "",
        )
        compose.waitForIdle()

        // 不满一屏的列表补满后自然贴底：原有的第 31/32 条和刚补在它们上面的第 30 条都在屏内，绝不跳到第 1 条
        compose.onNodeWithText("第 30 条消息").assertIsDisplayed()
        compose.onNodeWithText("第 31 条消息").assertIsDisplayed()
        compose.onNodeWithText("第 32 条消息").assertIsDisplayed()
        assertTrue(compose.onAllNodesWithText("第 1 条消息").fetchSemanticsNodes().isEmpty())
    }

    @Test
    fun `接近顶部且仍在跟随末尾态时 加载更早不触发 FollowListTail 拉回底部`() {
        // 3 条高消息，且末块 m33 本身远超一屏高度（45 段 ≈ 1387dp > 视口 ≈ 642dp）：
        // 刚进入会话时停在 m33 开头（index=2 ≤ 2、following=true、末块底边探出列表底边一大截）；
        // 若 contentKey 误盯 blocks.size，FollowListTail 会把视口滚到 m33 结尾导致 topAfter 暴跌；
        // 正确实现下原顶部位置应纹丝不动
        val body = (1..45).joinToString("\n\n") { "占位段落 $it" }
        val initial = (31..33).map {
            UiMessage(id = "m$it", role = "assistant", ts = "", parts = listOf(Part.Text("高消息 $it\n\n$body")))
        }
        var calls = 0
        val state = show(screen(initial, moreHistory = true, historyCursor = "c1")) { calls++ }
        assertEquals(1, calls)

        // 先断言测试夹具真的让 m33 未裁剪底边显著超出列表底边（boundsInRoot 会被视口裁切，
        // 必须用 positionInRoot.y + size.height 量真实布局底边，确保若退回 blocks.size 时 FollowListTail 真会滚）
        val listBottom = compose.onNode(hasScrollAction()).fetchSemanticsNode().boundsInRoot.bottom
        val blockNodeBefore = compose.onNodeWithTag(blockTestTag("m33:0")).fetchSemanticsNode()
        val unclippedBottom = blockNodeBefore.positionInRoot.y + blockNodeBefore.size.height
        assertTrue(
            "夹具要求末块未裁剪底边显著超出列表底边：unclippedBottom=$unclippedBottom listBottom=$listBottom",
            unclippedBottom > listBottom + 100f,
        )
        val topBefore = blockNodeBefore.positionInRoot.y

        val older = (1..30).map { user("m$it", "第 $it 条消息") }
        state.value = state.value.copy(
            messages = older + initial,
            moreHistory = false,
            loadingEarlier = false,
            historyCursor = "",
        )
        compose.waitForIdle()

        val topAfter = compose.onNodeWithTag(blockTestTag("m33:0")).fetchSemanticsNode().positionInRoot.y
        assertTrue(
            "following=true 时加载更早不应被 FollowListTail 拉动视口：前=$topBefore 后=$topAfter",
            abs(topAfter - topBefore) <= 2f,
        )
        assertTrue(compose.onAllNodesWithText("第 1 条消息").fetchSemanticsNodes().isEmpty())
    }

    @Test
    fun `跨页合并工具组导致旧首块 key 消失时 视口仍留在合并后的工具组不跳回最顶`() {
        // 旧列表首块是 tools:t31，下面跟着 30 条消息
        val initial = listOf(toolMsg("a31", "t31")) + (32..60).map { user("m$it", "第 $it 条消息") }
        val state = show(screen(initial, moreHistory = true, historyCursor = "c1"))
        scrollListToTop()
        compose.onNodeWithText("第 32 条消息").assertIsDisplayed()

        // 前插页前面 25 条普通消息 + 末尾一条工具消息 t30（与 t31 合并成 tools:t30,t31，旧 key tools:t31 消失）
        val older = (1..25).map { user("m$it", "第 $it 条消息") } + listOf(toolMsg("a30", "t30"))
        state.value = state.value.copy(
            messages = older + initial,
            moreHistory = false,
            loadingEarlier = false,
            historyCursor = "",
        )
        compose.waitForIdle()

        // 视口依然留在第 32 条附近，没有跳到最顶的第 1 条
        compose.onNodeWithText("第 32 条消息").assertIsDisplayed()
        assertTrue("跨页合并工具组不应跳到最顶的第 1 条", compose.onAllNodesWithText("第 1 条消息").fetchSemanticsNodes().isEmpty())
    }

    @Test
    fun `加载更早失败后不在原地死循环重发 用户再次滚动后允许重试`() {
        var calls = 0
        val initial = (31..60).map { user("m$it", "第 $it 条消息") }
        lateinit var state: MutableState<Snapshot>
        state = show(screen(initial, moreHistory = true, historyCursor = "c1")) {
            calls++
            // 模拟请求发出后失败复位（游标与消息均不变）
            state.value = state.value.copy(loadingEarlier = true)
        }

        scrollListToTop()
        assertEquals(1, calls)

        // 模拟失败：loadingEarlier 复位为 false，游标仍是 c1
        state.value = state.value.copy(loadingEarlier = false)
        compose.waitForIdle()
        assertEquals("同一游标失败复位后绝不能原地死循环重发", 1, calls)

        // 用户再往下滚一点再滑回顶 → 放开闸门允许重试
        val list = compose.onNode(hasScrollAction())
        list.performTouchInput { swipeUp() }
        compose.waitForIdle()
        list.performTouchInput { swipeDown() }
        compose.waitForIdle()
        assertEquals("用户再次滚动回到顶部后应允许重试", 2, calls)
    }
}
