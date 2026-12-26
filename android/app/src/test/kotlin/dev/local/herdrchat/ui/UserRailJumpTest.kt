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
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.chat.RAIL_TAG
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.test.StandardTestDispatcher
import org.junit.Assert.assertEquals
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

    private fun show(messages: List<UiMessage>) {
        snapshot = Snapshot(
            agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
            openTerminal = "t1",
            messages = messages,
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
                    loadSessionInfo = null,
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
