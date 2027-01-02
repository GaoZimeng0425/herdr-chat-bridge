package dev.local.herdrchat.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.chat.RAIL_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * 点了指示条之后这一跳本身：停在哪、半路列表变了怎么办、之后跟不跟底。
 * 协程照真机那样排队执行（默认的测试调度器当场执行，「滚动开始又结束」这种边沿在它手里不会丢，在真机上会）。
 */
@OptIn(ExperimentalTestApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class UserRailJumpTest {

    private val compose = createComposeRule(StandardTestDispatcher())

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private var snapshot by mutableStateOf(Snapshot())

    private fun said(id: String, text: String) = UiMessage(id, "user", "", listOf(Part.Text(text)))

    private fun reply(id: String, paragraphs: Int) =
        UiMessage(id, "assistant", "", listOf(Part.Text((1..paragraphs).joinToString("\n\n") { "回复 $id 第 $it 段" })))

    private fun turns(ids: IntRange): List<UiMessage> = ids.flatMap { listOf(said("u$it", "问题 $it"), reply("a$it", 12)) }

    private fun show(
        messages: List<UiMessage>,
        earlier: List<String> = emptyList(),
        loadThrough: suspend (String) -> Boolean = { false },
    ) {
        snapshot = Snapshot(
            agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
            openTerminal = "t1",
            messages = messages,
            earlierSaid = earlier.map { BridgeEvent.SaidMark("u$it", "问题 $it") },
        )
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot,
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
                    onLoadThrough = { id, _ -> loadThrough(id) },
                    loadSessionInfo = null,
                    modelSwitching = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
        settle()
    }

    private fun tap(text: String) =
        compose.onNodeWithContentDescription("跳到：$text").performSemanticsAction(SemanticsActions.OnClick)

    /** 排着队的协程不算「没闲下来」，waitForIdle 不等它们：自己拨钟。 */
    private fun settle() {
        compose.mainClock.advanceTimeBy(1_000)
        compose.waitForIdle()
    }

    private fun topOf(key: String) = compose.onNodeWithTag(blockTestTag(key)).getUnclippedBoundsInRoot().top.value

    private fun stillMotion() = android.provider.Settings.Global.putFloat(
        RuntimeEnvironment.getApplication().contentResolver,
        android.provider.Settings.Global.ANIMATOR_DURATION_SCALE,
        0f,
    )

    @Test
    fun `减少动态效果时直接到位 之后来新内容不拉回底部`() {
        stillMotion()
        show(turns(1..4))
        tap("问题 1")
        settle()
        compose.onNodeWithTag(blockTestTag("u1")).assertIsDisplayed()
        snapshot = snapshot.copy(messages = snapshot.messages + reply("a9", 3))
        settle()
        compose.onNodeWithTag(blockTestTag("u1")).assertIsDisplayed()
    }

    @Test
    fun `还没载入的话也列在指示条上 点了先把历史补到那句再跳`() {
        val asked = mutableListOf<String>()
        show(turns(11..16), earlier = (1..10).map { "$it" }) { id ->
            asked += id
            delay(300)
            snapshot = snapshot.copy(messages = turns(3..10) + snapshot.messages, earlierSaid = snapshot.earlierSaid.take(2))
            true
        }
        tap("问题 3")
        settle()
        assertEquals(listOf("u3"), asked)
        compose.onNodeWithTag(blockTestTag("u3")).assertIsDisplayed()
        compose.onNodeWithContentDescription("跳到：问题 3").assertIsSelected()
        // 已经载入的直接跳，不再去取
        tap("问题 5")
        settle()
        assertEquals(listOf("u3"), asked)
        compose.onNodeWithTag(blockTestTag("u5")).assertIsDisplayed()
    }

    @Test
    fun `补历史的时候又点了别的 以后点的为准`() {
        show(turns(11..16), earlier = listOf("9", "10")) { id ->
            delay(if (id == "u9") 300 else 100)
            snapshot = snapshot.copy(messages = turns(9..10) + snapshot.messages, earlierSaid = emptyList())
            true
        }
        compose.mainClock.autoAdvance = false
        tap("问题 9")
        compose.mainClock.advanceTimeBy(50)
        tap("问题 12")
        compose.mainClock.autoAdvance = true
        settle()
        compose.onNodeWithTag(blockTestTag("u12")).assertIsDisplayed()
        assertEquals(12, snapshot.messages.size)
    }

    @Test
    fun `补历史的时候自己回了底部 到货也不拽走`() {
        show(turns(11..16), earlier = listOf("9", "10")) {
            delay(300)
            snapshot = snapshot.copy(messages = turns(9..10) + snapshot.messages, earlierSaid = emptyList())
            true
        }
        tap("问题 12")
        settle()
        compose.mainClock.autoAdvance = false
        tap("问题 9")
        compose.mainClock.advanceTimeBy(50)
        compose.onNodeWithContentDescription("跳到底部").performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.autoAdvance = true
        settle()
        assertEquals(16, snapshot.messages.size)
        compose.onNodeWithContentDescription("跳到：问题 16").assertIsSelected()
        compose.onNodeWithContentDescription("跳到底部").assertDoesNotExist()
    }

    @Test
    fun `没补到 原地不动`() {
        show(turns(11..16), earlier = listOf("9", "10"))
        tap("问题 14")
        settle()
        val before = topOf("u14")
        tap("问题 9")
        settle()
        assertEquals(before, topOf("u14"), 1f)
    }

    @Test
    fun `跳的半路上载进更早的一页 仍停在点的那句`() {
        show(turns(11..16))
        tap("问题 12")
        settle()
        val landing = topOf("u12")

        tap("问题 16")
        settle()
        compose.mainClock.autoAdvance = false
        tap("问题 11")
        repeat(4) { compose.mainClock.advanceTimeByFrame() }
        snapshot = snapshot.copy(messages = turns(1..10) + snapshot.messages)
        compose.mainClock.autoAdvance = true
        settle()
        assertEquals(landing, topOf("u11"), 1f)
    }

    @Test
    fun `停在底时回复一段段长出来 亮的一直是最后一句`() {
        show(turns(1..3) + said("u9", "最后一问"))
        compose.mainClock.autoAdvance = false
        for (paragraphs in 1..4) {
            snapshot = snapshot.copy(liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TEXT, reply("x", paragraphs * 2).textOf())))
            repeat(4) {
                compose.mainClock.advanceTimeByFrame()
                compose.onNodeWithContentDescription("跳到：最后一问").assertIsSelected()
            }
        }
    }

    @Test
    fun `跳到最后几句时停得离底很近 也不往下贴着底把那句顶出去`() {
        show(turns(1..3) + said("u8", "倒数第二问") + reply("a8", 40) + said("u9", "最后一问") + reply("a9", 30))
        tap("倒数第二问")
        settle()
        val landing = topOf("u8")
        // 最后一条回复从短到长：总有几种长度让落点离底只差一点点
        for (lines in 10..60) {
            val tail = UiMessage("a9", "assistant", "", listOf(Part.Text((1..lines).joinToString("  \n") { "第 $it 行" })))
            snapshot = snapshot.copy(messages = snapshot.messages.dropLast(1) + tail)
            settle()
            tap("倒数第二问")
            settle()
            tap("最后一问")
            settle()
            assertTrue("回复 $lines 行：停在 ${topOf("u9")}，该不高于 $landing", topOf("u9") >= landing - 1f)
        }
    }

    @Test
    fun `按着的时候来了新的一句 松手跳的还是浮出来的那句`() {
        show(turns(1..6))
        val rail = compose.onNodeWithTag(RAIL_TAG)
        rail.performTouchInput {
            down(Offset(centerX, 1f))
            // 第 4 条的最下沿：整列一挪，手指底下就是别的一条了
            moveTo(Offset(centerX, bottom / 6 * 4 - 1f))
        }
        snapshot = snapshot.copy(messages = snapshot.messages + turns(7..7))
        compose.waitForIdle()
        rail.performTouchInput { up() }
        settle()
        compose.onNodeWithTag(blockTestTag("u4")).assertIsDisplayed()
        compose.onNodeWithContentDescription("跳到：问题 4").assertIsSelected()
    }

    private fun UiMessage.textOf() = (parts.single() as Part.Text).text
}
