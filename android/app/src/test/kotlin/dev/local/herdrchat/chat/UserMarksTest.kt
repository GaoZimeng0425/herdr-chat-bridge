package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 左缘指示条的纯规则：列哪些、当前是哪条、太多时画哪一段。 */
class UserMarksTest {

    private fun user(id: String, vararg parts: Part) =
        DisplayBlock.User(UiMessage(id = id, role = "user", ts = "", parts = parts.toList()))

    @Test
    fun `只列你说的话 队友消息与回复都不算`() {
        val blocks = listOf(
            DisplayBlock.Rich("a0", "a0", "回复"),
            user("u1", Part.Text("第一句\n第二行")),
            DisplayBlock.Notice("n1", Notice(Notice.Kind.PeerMessage, "队友甲")),
            DisplayBlock.Rich("a1", "a1", "回复"),
            user("u2", Part.Text("  " + "长".repeat(90))),
        )
        assertEquals(
            listOf(UserMark(1, "u1", "第一句 第二行"), UserMark(4, "u2", "长".repeat(60))),
            userMarks(blocks),
        )
    }

    @Test
    fun `还没落盘的那几句接在后面`() {
        val waiting = listOf(LiveBlock("b1", LiveBlockKind.USER_INPUT, " 等着的一句\n第二行", waiting = true))
        assertEquals(listOf(UserMark(7, "live:b1", "等着的一句 第二行")), placeholderMarks(waiting, firstIndex = 7) { "live:${it.id}" })
    }

    @Test
    fun `顶上那一行算给它所属的那句话 开头没有问话的算给第一句`() {
        val marks = listOf(UserMark(1, "u1", ""), UserMark(5, "u2", ""), UserMark(9, "u3", ""))
        assertEquals(listOf(0, 0, 1, 1, 2), listOf(0, 4, 5, 8, 9).map { markAt(marks, it) })
        // 前面还有没载入的：开头那半轮是没载入的最后一句的回复
        val withEarlier = earlierMarks(listOf(BridgeEvent.SaidMark("x", "更早"), BridgeEvent.SaidMark("y", ""))) + marks
        assertEquals(listOf("更早", "图片"), withEarlier.take(2).map { it.text })
        assertEquals(listOf(1, 3), listOf(0, 5).map { markAt(withEarlier, it) })
    }

    @Test
    fun `少时按常距 多了压到下限 再多只摆一段`() {
        assertEquals(RailFit(10, 5), railFit(5, 100f, preferred = 10, tightest = 5))
        assertEquals(RailFit(6, 16), railFit(16, 100f, preferred = 10, tightest = 5))
        assertEquals(RailFit(5, 20), railFit(100, 100f, preferred = 10, tightest = 5))
    }

    @Test
    fun `不到两条或地方摆不下两条就不摆`() {
        assertNull(railFit(1, 100f, preferred = 10, tightest = 5))
        assertNull(railFit(6, 9f, preferred = 10, tightest = 5))
    }

    @Test
    fun `只摆一段时当前那条尽量在中间`() {
        assertEquals(listOf(0, 40, 80), listOf(2, 50, 99).map { railStart(it, count = 100, shown = 20) })
    }

    @Test
    fun `按着滑时那一段不动 滑出带外才跟着挪`() {
        fun start(at: Int) = railStartHeld(from = 40, at = at, count = 100, shown = 20)
        assertEquals(listOf(40, 40, 30, 46, 80), listOf(40, 59, 30, 65, 99).map(::start))
    }

    @Test
    fun `外面还有没摆出来的那一头 四条由淡到实`() {
        fun fades(start: Int) = (0 until 10).map { railFade(it, start, shown = 10, count = 30) }
        val rise = listOf(0.25f, 0.5f, 0.75f)
        assertEquals(rise + List(4) { 1f } + rise.reversed(), fades(start = 5))
        assertEquals(List(7) { 1f } + rise.reversed(), fades(start = 0))
        assertEquals(rise + List(7) { 1f }, fades(start = 20))
    }
}
