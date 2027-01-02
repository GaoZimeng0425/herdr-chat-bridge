package dev.local.herdrchat.ui

import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotDisplayed
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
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
 * 进行中的正文在会话页上的行为（mods-live-channel 03）：接在列表末尾、高过视口时贴着尾部跟随、
 * 往上翻时不被拉回、落盘取代时不动。只读语义树与位置，不比像素。
 *
 * 量位置的两条纪律（都是变异验证 / 评审时踩出来的）：锚点必须取一屏之内的节点——视口外的节点被裁成
 * 零矩形，拿它比前后永远相等；「可见」不等于「露出在渐隐之上」——探进底部预留的节点也算可见，
 * 要断言它到列表底边的距离。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class ChatScreenLiveTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    /** 每行独立成段（空行分隔）：单换行在 markdown 里是软换行，会折成一段、不够高。 */
    private fun lines(prefix: String, count: Int) = (1..count).joinToString("\n\n") { "${prefix}第 $it 行" }

    private fun live(id: String, text: String) = LiveBlock(id = id, kind = LiveBlockKind.TEXT, text = text)

    private fun user(id: String, text: String, sendState: SendState? = null) =
        UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(text)), sendState = sendState)

    private fun assistant(id: String, text: String) = UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Text(text)))

    private fun screen(count: Int, vararg liveBlocks: LiveBlock) = Snapshot(
        agents = listOf(Agent(terminal = "t1", title = "会话", state = "working")),
        openTerminal = "t1",
        messages = (1..count).map { i ->
            if (i == count) assistant("m$i", "上一条回复的结尾") else user("m$i", "第 $i 条消息")
        },
        liveBlocks = liveBlocks.toList(),
    )

    /** 显示会话页；返回可改的快照（模拟之后的实时事件）。 */
    private fun show(initial: Snapshot): MutableState<Snapshot> {
        val snapshot = mutableStateOf(initial)
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = snapshot.value,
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
        return snapshot
    }

    /** 贴底时末项底边到列表底边的距离 = 底部预留（渐隐那一段不压着正文）。 */
    private fun reserve(): Float = with(compose.density) { S.chatListBottom.toPx() }

    private fun list() = compose.onNode(hasScrollAction())

    /**
     * 手动推帧（`autoAdvance = false`）：每推一帧都要让主线程空闲一次，否则快照变更派发不出去、
     * 重组根本不发生——只推帧的话后面的断言全是空的。
     */
    private fun pump(frames: Int = 1) {
        repeat(frames) {
            compose.mainClock.advanceTimeByFrame()
            compose.waitForIdle()
        }
    }

    /** [key] 是列表项的 key（消息编号 / `消息编号:段号` / 进行中的块），不是完整的 tag。 */
    private fun tailGap(key: String): Float = compose.messagesBottom() -
        compose.onNodeWithTag(blockTestTag(key)).fetchSemanticsNode().boundsInRoot.bottom

    /** 末项停在底部预留之上（不在组合里也算不在末尾）。 */
    private fun atTail(key: String): Boolean =
        compose.onAllNodesWithTag(blockTestTag(key)).fetchSemanticsNodes().isNotEmpty() && abs(tailGap(key) - reserve()) <= 1f

    private fun assertAtTail(key: String) = assertEquals("末行要回到底部预留之上", reserve(), tailGap(key), 1f)

    /** 列表的滚动位置（语义树给的，往更早翻时变小）：用来断言一段帧里没有被拉向末尾。 */
    private fun scrollPosition(): Float =
        list().fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange].value()

    private fun lineHeight(text: String) =
        compose.onNodeWithText(text).fetchSemanticsNode().boundsInRoot.height

    @Test
    fun `进行中的正文接在列表末尾`() {
        show(screen(6, live("b1", "还没说完的半截")))
        compose.waitForIdle()

        compose.onNodeWithText("还没说完的半截").assertIsDisplayed()
        val lastMessage = compose.onNodeWithTag(blockTestTag("m6:0")).fetchSemanticsNode().boundsInRoot
        val liveBlock = compose.onNodeWithTag(blockTestTag("live:b1")).fetchSemanticsNode().boundsInRoot
        assertTrue("进行中的块要排在上一条回复之后", liveBlock.top >= lastMessage.bottom)
    }

    @Test
    fun `已闭合的块按 Markdown 渲染 只有末块是纯文本`() {
        show(screen(2, live("b1", "- 第一项\n- 第二项\n\n- 还没说完的列表项")))
        compose.waitForIdle()

        compose.onAllNodes(hasText("•")).assertCountEquals(2)
        compose.onNodeWithText("第一项").assertIsDisplayed()
        compose.onNodeWithText("- 还没说完的列表项").assertIsDisplayed()
    }

    @Test
    fun `还没出字的块不占位`() {
        show(screen(4, live("b1", "")))
        compose.waitForIdle()

        compose.onNodeWithTag(blockTestTag("live:b1")).assertDoesNotExist()
        compose.onNodeWithText("上一条回复的结尾").assertIsDisplayed()
    }

    // —— mods-live-channel 06：工具卡片 ——

    private fun toolBlock(id: String, name: String, summary: String) =
        LiveBlock(id = id, kind = LiveBlockKind.TOOL, text = "", toolName = name, summary = summary)

    private fun toolMessage(id: String, vararg tools: Part.Tool) = UiMessage(id = id, role = "assistant", ts = "", parts = tools.toList())

    private fun call(id: String, name: String, summary: String, ok: Boolean?) =
        Part.Tool(toolUseId = id, name = name, summary = summary, result = ok?.let { ToolResult(ok = it, preview = "没有这个文件") })

    @Test
    fun `工具一开始就出卡片 落盘后同一张卡还在 只有一张`() {
        val snapshot = show(screen(4, toolBlock("b1", "Bash", "等两秒再打招呼")))
        compose.waitForIdle()
        compose.onNodeWithText("等两秒再打招呼").assertIsDisplayed()

        val landed = screen(4)
        snapshot.value = landed.copy(messages = landed.messages + toolMessage("s1", call("repl_1", "Bash", "等两秒再打招呼", ok = true)))
        compose.waitForIdle()
        compose.onAllNodesWithText("等两秒再打招呼").assertCountEquals(1)
        compose.onNodeWithText("等两秒再打招呼").assertIsDisplayed()
    }

    @Test
    fun `同一次回复里进行中的工具与已落盘的合成一组 组头是正在跑的那件 跑完是整组汇总`() {
        val before = screen(4)
        val done = toolMessage("s1", call("repl_1", "Bash", "编译", ok = true))
        val snapshot = show(before.copy(messages = before.messages + done, liveBlocks = listOf(toolBlock("b1", "Read", "hosts"))))
        compose.waitForIdle()
        compose.onNodeWithText("hosts").assertIsDisplayed()
        compose.onAllNodesWithText("编译").assertCountEquals(0)

        snapshot.value = before.copy(
            messages = before.messages + done + toolMessage("s2", call("repl_2", "Read", "hosts", ok = true)),
        )
        compose.waitForIdle()
        compose.onNodeWithText("跑 1 条命令、读 1 个文件").assertIsDisplayed()
    }

    @Test
    fun `会话状态还没跟上 有进行中的工具卡就当它在跑 组头仍是正在跑的那件`() {
        val before = screen(4)
        val idle = before.copy(agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")))
        show(
            idle.copy(
                messages = before.messages + toolMessage("s1", call("repl_1", "Bash", "编译", ok = true)),
                liveBlocks = listOf(toolBlock("b1", "Read", "hosts")),
                // 投影层说这一轮还在进行（07 票起「在跑」跟着它，不看会话状态）
                projectedCursor = ProjectedCursor(replying = true),
            ),
        )
        compose.waitForIdle()
        compose.onNodeWithText("hosts").assertIsDisplayed()
    }

    // mods-live-channel 07：被打断后留下的工具卡（合成行约 1 秒后才落盘）不再带微光、组头不再是它
    @Test
    fun `一轮结束后留下的工具卡不再算在跑 组头是整组汇总`() {
        val before = screen(4)
        val idle = before.copy(agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")))
        show(
            idle.copy(
                messages = before.messages + toolMessage("s1", call("repl_1", "Bash", "编译", ok = true)),
                liveBlocks = listOf(toolBlock("b1", "Read", "hosts")),
                projectedCursor = ProjectedCursor(replying = false),
            ),
        )
        compose.waitForIdle()
        compose.onAllNodesWithText("hosts").assertCountEquals(0)
    }

    // —— mods-live-channel 05：思考与你说的话的占位（message-model 05） ——

    @Test
    fun `思考块按现有样式显示思考中 空的也显示 接在列表末尾`() {
        // 一轮进行中（07 票起「思考中」跟着回复进行中走，一轮结束后留下的思考不再是「思考中」）
        show(screen(4, live("b1", "").copy(kind = LiveBlockKind.THINKING)).copy(projectedCursor = ProjectedCursor(replying = true)))
        compose.waitForIdle()

        compose.onNodeWithText("思考中").assertIsDisplayed()
        val lastMessage = compose.onNodeWithTag(blockTestTag("m4:0")).fetchSemanticsNode().boundsInRoot
        val thinking = compose.onNodeWithTag(blockTestTag("live:b1")).fetchSemanticsNode().boundsInRoot
        assertTrue("思考块要排在上一条回复之后", thinking.top >= lastMessage.bottom)
    }

    @Test
    fun `思考有正文时逐段变长 先给几行思路`() {
        val snapshot = show(screen(4, live("b1", "先想").copy(kind = LiveBlockKind.THINKING)).copy(projectedCursor = ProjectedCursor(replying = true)))
        compose.waitForIdle()
        compose.onNodeWithText("先想").assertIsDisplayed()

        snapshot.value = screen(4, live("b1", "先想一想").copy(kind = LiveBlockKind.THINKING)).copy(projectedCursor = ProjectedCursor(replying = true))
        compose.waitForIdle()
        compose.onNodeWithText("先想一想").assertIsDisplayed()
        compose.onNodeWithText("思考中").assertIsDisplayed()
    }

    @Test
    fun `你说的话的占位显示为用户消息 排在进行中的回复之后`() {
        show(
            screen(
                4,
                live("b1", "短句").copy(kind = LiveBlockKind.USER_INPUT),
                live("b2", "回复的开头"),
            ),
        )
        compose.waitForIdle()

        compose.onNodeWithText("短句").assertIsDisplayed()
        val said = compose.onNodeWithTag(blockTestTag("live:b1")).fetchSemanticsNode().boundsInRoot
        val reply = compose.onNodeWithTag(blockTestTag("live:b2")).fetchSemanticsNode().boundsInRoot
        assertTrue("你说的话的占位画在 Claude 正在写的回复之后", reply.bottom <= said.top)
        // 用户气泡靠右（正文靠左）：短句的字落在右半边
        val words = compose.onNodeWithText("短句").fetchSemanticsNode().boundsInRoot
        val width = list().fetchSemanticsNode().boundsInRoot.width
        assertTrue("用户气泡靠右：字的左边 ${words.left} 应过半宽 ${width / 2}", words.left > width / 2)
    }

    @Test
    fun `手机上发的那句本地占位还在时 投影层同文的占位不出第二条`() {
        val base = screen(4)
        show(
            base.copy(
                messages = base.messages + user("local:1", "手机发的", SendState.Sending),
                liveBlocks = listOf(live("b1", "手机发的").copy(kind = LiveBlockKind.USER_INPUT)),
            ),
        )
        compose.waitForIdle()

        compose.onAllNodesWithText("手机发的").assertCountEquals(1)
        compose.onNodeWithTag(blockTestTag("live:b1")).assertDoesNotExist()
    }

    @Test
    fun `没有历史只有进行中的正文时照常显示`() {
        show(screen(0, live("b1", "开头第一句")))
        compose.waitForIdle()

        compose.onNodeWithText("开头第一句").assertIsDisplayed()
        compose.onNodeWithText("空会话").assertDoesNotExist()
    }

    @Test
    fun `进行中的正文高过视口时一进来就落在它的尾部`() {
        compose.mainClock.autoAdvance = false
        show(screen(6, live("b1", lines("进行中", 120))))
        pump(2)

        compose.onNodeWithText("进行中第 120 行").assertIsDisplayed()
        compose.onNodeWithText("进行中第 1 行").assertIsNotDisplayed()
    }

    @Test
    fun `贴着尾部时新片段继续跟着出现`() {
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        compose.waitForIdle()

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 125))))
        compose.waitForIdle()

        compose.onNodeWithText("进行中第 125 行").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `连着来片段 末行一直在底部预留之上`() {
        // 规格轴评审给的可复现序列：从第 120 行起，每步「空 N 帧 → 加 M 行 → 1 帧」，共 40 步。
        // 旧实现（每段重起一条位移动画）会在这里把跟随断掉
        val steps = "4/1 5/1 5/0 4/1 2/1 2/2 4/2 5/0 2/0 5/0 5/2 2/1 4/0 5/0 5/2 2/0 3/2 5/1 3/2 2/1 " +
            "5/1 5/0 5/1 5/2 4/0 2/2 3/0 3/2 5/0 4/1 4/0 4/0 5/0 2/0 3/2 2/2 4/2 5/2 4/0 3/2"
        compose.mainClock.autoAdvance = false
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        pump()

        var count = 120
        for (step in steps.split(" ")) {
            val (idleFrames, addLines) = step.split('/')
            pump(idleFrames.toInt())
            count += addLines.toInt()
            snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", count))))
            pump()
        }
        pump(30)

        compose.onNodeWithText("进行中第 $count 行").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `重放晚一帧到 上一条高过屏幕也落在尾部并接着跟`() {
        compose.mainClock.autoAdvance = false
        // 已完成的末条消息高过屏幕：按现状落在它的开头
        val base = screen(2).copy(messages = screen(2).messages.dropLast(1) + assistant("m3", lines("上一条回复", 120)))
        val snapshot = show(base)
        pump(2)

        // 快照和重放没落在同一帧：进行中的块晚到
        snapshot.value = base.copy(liveBlocks = listOf(live("b1", lines("进行中", 40))))
        pump(6)
        compose.onNodeWithText("进行中第 40 行").assertIsDisplayed()
        assertAtTail("live:b1")

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 60))))
        pump(6)
        compose.onNodeWithText("进行中第 60 行").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `往上翻看旧消息时新片段不把列表拉回底部 翻回底部后接着跟`() {
        val snapshot = show(screen(40, live("b1", "半截")))
        compose.waitForIdle()
        compose.onNodeWithText("半截").assertIsDisplayed()

        // 往更早翻（带惯性，一路到顶）：末项连同末尾几条消息都滚出组合范围
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()
        compose.onNodeWithText("半截").assertDoesNotExist()
        val anchor = compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", "半截\n\n接着说的下一段")))
        compose.waitForIdle()

        compose.onNodeWithText("半截").assertDoesNotExist()
        assertEquals("正在看的旧消息不该被挪动", anchor, compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot)

        // 翻回底部：接着跟
        list().performTouchInput { swipeUpBetweenBars() }
        compose.waitForIdle()
        compose.onNodeWithText("接着说的下一段").assertIsDisplayed()

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", "半截\n\n接着说的下一段\n\n再往下说的一句")))
        compose.waitForIdle()
        compose.onNodeWithText("再往下说的一句").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `往上翻时自己发一句 列表回到末尾`() {
        val snapshot = show(screen(40))
        compose.waitForIdle()
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()
        compose.onNodeWithText("上一条回复的结尾").assertDoesNotExist()

        // 点了发送：本地占位追加在末尾（发送中），下面紧跟统一的「等待回复…」行
        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages + user("local:1", "手机发来的一句", SendState.Sending))
        compose.waitForIdle()

        compose.onNodeWithText("手机发来的一句").assertIsDisplayed()
        assertAtTail(WAITING_REPLY_KEY)

        // 回复开始出现：接着跟（发送让「跟不跟」重新变成跟）
        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 40))))
        compose.waitForIdle()

        compose.onNodeWithText("进行中第 40 行").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `在很长的进行中正文里往上翻 松手后留在原地`() {
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        compose.waitForIdle()
        val line = "进行中第 100 行"
        val before = compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot

        // 慢拖（惯性很小）往更早翻一屏多：末项（进行中的块）还露着，但已经离底很远
        list().performTouchInput { swipe(Offset(centerX, centerY), Offset(centerX, centerY + 500f), 1500L) }
        compose.waitForIdle()
        val anchor = compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot
        assertTrue("拖动后这一行该往下挪，实际只挪了 ${anchor.top - before.top}", anchor.top - before.top > 300f)

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 125))))
        compose.waitForIdle()

        // 整块都在同一个列表项里、仍在组合中：新片段在屏幕外，列表没被拉回去
        compose.onNodeWithText("进行中第 125 行").assertIsNotDisplayed()
        assertEquals("离底已超过余量，新片段不该把列表拉回底部", anchor, compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot)
    }

    @Test
    fun `手指还在列表上时新片段不抢手势`() {
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        compose.waitForIdle()
        val line = "进行中第 100 行"
        val before = compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot

        // 手指按下、往更早拖一段，还没松手
        list().performTouchInput { down(0, center) }
        list().performTouchInput { moveTo(0, center + Offset(0f, 400f), 600L) }
        compose.waitForIdle()
        val anchor = compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot
        assertTrue("拖动后这一行该往下挪，实际只挪了 ${anchor.top - before.top}", anchor.top - before.top > 300f)

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 125))))
        compose.waitForIdle()

        assertEquals("手指还没松开，不该把列表拉走", anchor, compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot)

        list().performTouchInput { up(0) }
        compose.waitForIdle()
        assertEquals("松手后离底已超过余量，继续留在原地", anchor, compose.onNodeWithText(line).fetchSemanticsNode().boundsInRoot)
    }

    @Test
    fun `惯性还没停时新片段不抢`() {
        compose.mainClock.autoAdvance = false
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        pump(2)

        // 快速一甩（往更早），手一松惯性还在走；紧接着来了新片段
        list().performTouchInput { swipe(Offset(centerX, centerY), Offset(centerX, centerY + 300f), 40L) }
        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 125))))

        // 之后一段帧里滚动位置只能一路往更早走（或不动）；被抢去末尾会出现一次往新的方向的跳变
        val positions = mutableListOf<Float>()
        repeat(60) {
            pump()
            positions += scrollPosition()
        }
        assertTrue("片段到达后列表被拉向了末尾：$positions", positions.zipWithNext().all { (a, b) -> b <= a + 0.5f })
        compose.onNodeWithText("进行中第 125 行").assertIsNotDisplayed()
    }

    @Test
    fun `松手时离底不远的贴回底部`() {
        show(screen(40, live("b1", lines("进行中", 60))))
        compose.waitForIdle()

        // 往更早拖一小段就松手（不出余量、惯性很小）
        list().performTouchInput { swipe(Offset(centerX, centerY), Offset(centerX, centerY + 60f), 300L) }
        compose.waitForIdle()

        assertAtTail("live:b1")
    }

    @Test
    fun `贴着底部时新追加的一条也跟过去`() {
        val snapshot = show(screen(30))
        compose.waitForIdle()

        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages + user("m31", "手机发来的一句"))
        compose.waitForIdle()

        compose.onNodeWithText("手机发来的一句").assertIsDisplayed()
        assertAtTail("m31")
    }

    @Test
    fun `进入时末条消息高过屏幕停在该块开头`() {
        // 现状（DESIGN.md：列表初值的固有行为，停开头还是结尾待定）。只有进行中的块才落在尾部
        show(screen(2).copy(messages = screen(2).messages.dropLast(1) + assistant("m3", lines("上一条回复", 120))))
        compose.waitForIdle()

        compose.onNodeWithText("上一条回复第 1 行").assertIsDisplayed()
        compose.onNodeWithText("上一条回复第 120 行").assertIsNotDisplayed()
    }

    @Test
    fun `落盘取代时列表不动`() {
        val text = lines("进行中", 120)
        val snapshot = show(screen(30, live("b1", text)))
        compose.waitForIdle()
        compose.onNodeWithText("进行中第 110 行").assertIsDisplayed()
        val anchor = compose.onNodeWithText("进行中第 110 行").fetchSemanticsNode().boundsInRoot
        val height = lineHeight("进行中第 110 行")

        // bridge 的落盘取代：撤掉 b1，同一条内容作为正式消息追加
        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages + assistant("m31", text), liveBlocks = emptyList())
        compose.waitForIdle()

        compose.onNodeWithTag(blockTestTag("live:b1")).assertDoesNotExist()
        compose.onNodeWithTag(blockTestTag("m31:0")).assertIsDisplayed()
        val after = compose.onNodeWithText("进行中第 110 行").fetchSemanticsNode().boundsInRoot
        assertEquals("同一行文字该留在原处", anchor.top, after.top, 1f)
        assertEquals("同一行文字该一样高", height, after.height, 0.5f)
    }

    @Test
    fun `回复结束切到完成态渲染时列表不挪动`() {
        val text = lines("进行中", 120)
        val snapshot = show(screen(30, live("b1", text)))
        compose.waitForIdle()
        // 落盘（这一轮还在进行）
        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages + assistant("m31", text), liveBlocks = emptyList())
        compose.waitForIdle()
        compose.onNodeWithText("进行中第 110 行").assertIsDisplayed()
        val anchor = compose.onNodeWithText("进行中第 110 行").fetchSemanticsNode().boundsInRoot

        // 这一轮说完：末条消息整条切到完成态渲染，末段底下多出段底距——正文不该被它顶上去
        snapshot.value = snapshot.value.copy(agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")))
        compose.waitForIdle()

        assertEquals(anchor.top, compose.onNodeWithText("进行中第 110 行").fetchSemanticsNode().boundsInRoot.top, 1f)
    }

    @Test
    fun `贴着尾部时新起的第二块也跟过去`() {
        val snapshot = show(screen(6, live("b1", lines("进行中", 120))))
        compose.waitForIdle()

        // 同一轮里新起了一块，接在第一块后面、落在内容区底边之下
        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 120)), live("b2", "新起的一块")))
        compose.waitForIdle()

        compose.onNodeWithText("新起的一块").assertIsDisplayed()
        assertAtTail("live:b2")
    }

    @Test
    fun `进行中的块被上面新落的块顶出视口时找回去`() {
        val snapshot = show(screen(30, live("b1", "半截")))
        compose.waitForIdle()
        compose.onNodeWithText("半截").assertIsDisplayed()

        // 进行中的块上方落盘了一条很长的消息：把它整个顶出视口
        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages + assistant("m31", lines("先落的", 40)))
        compose.waitForIdle()

        compose.onNodeWithText("半截").assertIsDisplayed()
        assertAtTail("live:b1")
    }

    @Test
    fun `后发的占位先被正式消息替换时不算新发送 不把人拉回底部`() {
        val base = screen(40)
        val snapshot = show(base)
        compose.waitForIdle()

        // 连发两句（都还在发送中），然后往上翻看旧消息
        snapshot.value = base.copy(
            messages = base.messages + user("local:1", "第一句", SendState.Sending) + user("local:2", "第二句", SendState.Sending),
        )
        compose.waitForIdle()
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()
        val anchor = compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot

        // 第二句先被正式消息替换：「最后一条占位」变回了第一句——那不是新发送
        snapshot.value = snapshot.value.copy(messages = snapshot.value.messages.dropLast(1) + user("m41", "第二句"))
        compose.waitForIdle()

        assertEquals("正在看的旧消息不该被挪动", anchor, compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot)
    }

    @Test
    fun `自己的消息还在发送中时往上翻 新片段不把人拉回底部`() {
        val base = screen(40)
        val snapshot = show(base)
        compose.waitForIdle()

        snapshot.value = base.copy(messages = base.messages + user("local:1", "手机发来的一句", SendState.Sending))
        compose.waitForIdle()
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()
        val anchor = compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot

        snapshot.value = snapshot.value.copy(liveBlocks = listOf(live("b1", lines("进行中", 30))))
        compose.waitForIdle()

        compose.onNodeWithText("进行中第 30 行").assertDoesNotExist()
        assertEquals("占位还在，但这次变化不是新发送", anchor, compose.onNodeWithText("第 1 条消息").fetchSemanticsNode().boundsInRoot)
    }

    @Test
    fun `重发时列表回到末尾`() {
        val base = screen(40)
        val snapshot = show(base)
        compose.waitForIdle()
        snapshot.value = base.copy(messages = base.messages + user("local:1", "会失败的一句", SendState.Sending))
        compose.waitForIdle()
        snapshot.value = snapshot.value.copy(
            messages = snapshot.value.messages.dropLast(1) + user("local:1", "会失败的一句", SendState.Failed),
        )
        compose.waitForIdle()
        list().performTouchInput { swipeDownBetweenBars() }
        compose.waitForIdle()

        // 点重试：失败的占位撤掉、重新占一条——块数和末块文本都没变，变的只是占位的 id；底下紧跟统一等待行
        snapshot.value = base.copy(messages = base.messages + user("local:2", "会失败的一句", SendState.Sending))
        compose.waitForIdle()

        compose.onNodeWithText("会失败的一句").assertIsDisplayed()
        assertAtTail(WAITING_REPLY_KEY)
    }

    @Test
    fun `停在列表中段松手不会被拉回底部`() {
        val snapshot = show(screen(60))
        compose.waitForIdle()
        val list = list()

        // 慢拖（惯性很小、随距离慢变）不同的距离后松手：停在列表中段的任何位置都该留在原地。其中会经过一条
        // 8dp 宽的带——块间空隙落在离内容区底边 24–32dp 处，这时最后一个可见项不是末项
        // 末条还在底部区背后透着也算「组合着、看得见」，要按它有没有整个沉到露出下沿之下判
        for (distance in 200..520 step 8) {
            list.performTouchInput { swipeUpBetweenBars() }
            compose.waitForIdle()
            compose.onNodeWithText("上一条回复的结尾").assertIsDisplayed()

            list.performTouchInput { swipe(Offset(centerX, centerY), Offset(centerX, centerY + distance.toFloat()), 800L) }
            compose.waitForIdle()

            assertTrue("拖了 $distance px 被拉回了底部", !atTail("m60:0"))
        }
    }
}
