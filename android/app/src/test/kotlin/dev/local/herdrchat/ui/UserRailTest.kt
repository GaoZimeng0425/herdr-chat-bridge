package dev.local.herdrchat.ui

import android.provider.Settings
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.UserMark
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.chat.RAIL_PEEK_TAG
import dev.local.herdrchat.ui.chat.RAIL_TAG
import dev.local.herdrchat.ui.chat.RailContent
import dev.local.herdrchat.ui.theme.HerdrTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 会话页左缘的指示条：出不出、点了跳到哪、跳过去之后不被新内容拉回底部。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w400dp-h800dp-xhdpi")
class UserRailTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    private fun messages(turns: Int): List<UiMessage> = (1..turns).flatMap { i ->
        listOf(
            UiMessage("u$i", "user", "", listOf(Part.Text("问题 $i"))),
            UiMessage("a$i", "assistant", "", listOf(Part.Text((1..12).joinToString("\n\n") { "回复 $i 第 $it 段" }))),
        )
    }

    private var snapshot by mutableStateOf(Snapshot())

    private fun show(turns: Int) {
        snapshot = Snapshot(
            agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
            openTerminal = "t1",
            messages = messages(turns),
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
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    loadImage = null,
                    loadToolDetail = null,
                )
            }
        }
    }

    private fun tap(description: String) =
        compose.onNodeWithContentDescription(description).performSemanticsAction(SemanticsActions.OnClick)

    @Test
    fun `不到两条不出`() {
        show(turns = 1)
        compose.onNodeWithTag(RAIL_TAG).assertDoesNotExist()
    }

    @Test
    fun `一句话一条 点一条停到那句话上 之后来新内容不拉回底部`() {
        show(turns = 6)
        compose.onAllNodesWithContentDescription("跳到：问题", substring = true).fetchSemanticsNodes().let {
            assertEquals(6, it.size)
        }
        tap("跳到：问题 2")
        compose.onNodeWithText("问题 2").assertIsDisplayed()

        snapshot = snapshot.copy(
            messages = snapshot.messages + UiMessage("a7", "assistant", "", listOf(Part.Text("新来的内容"))),
        )
        compose.onNodeWithText("问题 2").assertIsDisplayed()
    }

    @Test
    fun `跳到最后一句之后 跟底照常`() {
        show(turns = 4)
        tap("跳到：问题 1")
        tap("跳到：问题 4")
        compose.onNodeWithText("问题 4").assertIsDisplayed()
        tap("跳到：问题 1")
        compose.onNodeWithText("问题 4").assertIsNotDisplayed()
    }

    @Test
    fun `手指点一下跳到最近那条 按住上下滑松手才跳`() {
        show(turns = 6)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { click(Offset(centerX, 1f)) }
        compose.onNodeWithText("问题 1").assertIsDisplayed()

        compose.onNodeWithTag(RAIL_TAG).performTouchInput {
            down(Offset(centerX, 1f))
            moveTo(Offset(centerX, bottom / 2 + 1f))
        }
        compose.onNodeWithText("问题 4").assertIsDisplayed() // 旁边浮出的那一行
        compose.onNodeWithText("问题 1").assertIsDisplayed() // 还没松手，没跳
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { up() }
        compose.onNodeWithText("问题 1").assertDoesNotExist()
        compose.onNodeWithText("问题 4").assertIsDisplayed()
    }

    @Test
    fun `跳到最末一句后仍在底部 就照常跟底`() {
        show(turns = 4)
        snapshot = snapshot.copy(messages = snapshot.messages + UiMessage("u9", "user", "", listOf(Part.Text("最后一问"))))
        tap("跳到：问题 1")
        tap("跳到：最后一问")
        compose.onNodeWithText("最后一问").assertIsDisplayed()
        snapshot = snapshot.copy(
            messages = snapshot.messages +
                UiMessage("a9", "assistant", "", listOf(Part.Text((1..30).joinToString("\n\n") { "续 $it" } + "\n\n收尾"))),
        )
        compose.onNodeWithText("收尾").assertIsDisplayed()
    }

    @Test
    fun `系统开了减少动态效果 直接到 跟底的判断一样`() {
        Settings.Global.putFloat(
            RuntimeEnvironment.getApplication().contentResolver,
            Settings.Global.ANIMATOR_DURATION_SCALE,
            0f,
        )
        show(turns = 4)
        snapshot = snapshot.copy(messages = snapshot.messages + UiMessage("u9", "user", "", listOf(Part.Text("最后一问"))))
        tap("跳到：问题 1")
        compose.onNodeWithText("问题 1").assertIsDisplayed()
        snapshot = snapshot.copy(
            messages = snapshot.messages + UiMessage("a8", "assistant", "", listOf(Part.Text("跳走之后来的"))),
        )
        compose.onNodeWithText("问题 1").assertIsDisplayed()
        tap("跳到：最后一问")
        compose.onNodeWithText("最后一问").assertIsDisplayed()
        snapshot = snapshot.copy(
            messages = snapshot.messages +
                UiMessage("a9", "assistant", "", listOf(Part.Text((1..30).joinToString("\n\n") { "续 $it" } + "\n\n收尾"))),
        )
        compose.onNodeWithText("收尾").assertIsDisplayed()
    }

    /** 间距不是整像素时（2.75 密度的手机），排满之后最后一条不能被挤没。 */
    @Test
    fun `排满时最后一条还在`() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(2.75f)) {
                HerdrTheme {
                    Box(Modifier.size(120.dp, 400.dp)) {
                        RailContent((1..200).map { UserMark(it, "u$it", "第 $it 句") }, reading = 199) {}
                    }
                }
            }
        }
        compose.onNodeWithContentDescription("跳到：第 200 句").assertHeightIsAtLeast(5.dp)
    }

    @Test
    fun `按住滑出带外 接着往更早的数 快速松手也照跳`() {
        val jumped = mutableListOf<String>()
        compose.setContent {
            HerdrTheme {
                Box(Modifier.size(120.dp, 400.dp)) {
                    RailContent((1..200).map { UserMark(it, "u$it", "第 $it 句") }, reading = 199) { jumped += it }
                }
            }
        }
        // 摆着的是末尾 40 条（161–200）、每条 12px，从最上面那条再往上拖到它上面第三条
        compose.onNodeWithTag(RAIL_TAG).performTouchInput {
            down(Offset(centerX, 1f))
            moveTo(Offset(centerX, -35f))
            up()
        }
        compose.runOnIdle { assertEquals(listOf("u158"), jumped) }
    }

    private fun showRail(count: Int, jumped: MutableList<String>) {
        compose.setContent {
            HerdrTheme {
                Box(Modifier.size(120.dp, 400.dp)) {
                    RailContent((1..count).map { UserMark(it, "u$it", "第 $it 句") }, reading = count - 1) { jumped += it }
                }
            }
        }
    }

    /** 有的手机按久了弹自己的长按菜单（锤子的「大爆炸」），抬手只给一个「取消」。 */
    @Test
    fun `滑过之后手指事件被系统收走 也跳`() {
        val jumped = mutableListOf<String>()
        showRail(6, jumped)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput {
            down(Offset(centerX, 1f))
            moveTo(Offset(centerX, bottom / 2 + 1f))
            cancel()
        }
        compose.runOnIdle { assertEquals(listOf("u4"), jumped) }
        compose.onNodeWithTag(RAIL_PEEK_TAG).assertDoesNotExist()
    }

    @Test
    fun `按着没动被系统收走 不跳`() {
        val jumped = mutableListOf<String>()
        showRail(6, jumped)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput {
            down(Offset(centerX, 1f))
            advanceEventTime(300)
        }
        compose.mainClock.advanceTimeBy(300)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { cancel() }
        compose.runOnIdle { assertEquals(emptyList<String>(), jumped) }
    }

    @Test
    fun `话少时整列上下各多接一截 点在那里算最靠边那条`() {
        val jumped = mutableListOf<String>()
        showRail(3, jumped)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { click(Offset(centerX, -20.dp.toPx())) }
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { click(Offset(centerX, bottom + 20.dp.toPx())) }
        compose.runOnIdle { assertEquals(listOf("u1", "u3"), jumped) }
    }

    @Test
    fun `按住才浮出那句话 松手就收`() {
        show(turns = 6)
        val rail = compose.onNodeWithTag(RAIL_TAG)
        rail.performTouchInput { down(Offset(centerX, 1f)) }
        compose.onNodeWithTag(RAIL_PEEK_TAG).assertDoesNotExist()
        rail.performTouchInput { advanceEventTime(300) }
        compose.mainClock.advanceTimeBy(300)
        compose.onNodeWithTag(RAIL_PEEK_TAG).assertTextEquals("问题 1")
        rail.performTouchInput { up() }
        compose.onNodeWithTag(RAIL_PEEK_TAG).assertDoesNotExist()
    }

    @Test
    fun `在带外起手 不管`() {
        show(turns = 6)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput {
            down(Offset(right + 20f, centerY))
            moveTo(Offset(right + 20f, centerY - 40f))
        }
        compose.onNodeWithTag(RAIL_PEEK_TAG).assertDoesNotExist()
    }

    @Test
    fun `回复中途说的那句还在等 也有一条 点了跳得到`() {
        show(turns = 4)
        snapshot = snapshot.copy(
            liveBlocks = listOf(
                LiveBlock("b1", LiveBlockKind.TEXT, "正在写"),
                LiveBlock("b2", LiveBlockKind.USER_INPUT, "等着的一句", waiting = true),
            ),
        )
        tap("跳到：问题 1")
        compose.onNodeWithText("等着的一句").assertDoesNotExist()
        tap("跳到：等着的一句")
        compose.onNodeWithText("等着的一句").assertIsDisplayed()
    }

    @Test
    fun `在指示条上横着滑不跳`() {
        show(turns = 6)
        compose.onNodeWithTag(RAIL_TAG).performTouchInput { swipeLeft(startX = right - 1f, endX = left) }
        compose.onNodeWithText("问题 1").assertDoesNotExist()
    }
}
