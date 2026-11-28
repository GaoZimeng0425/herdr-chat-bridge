package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 写已读的时机（parity-1-discover 01）：会话页在眼前时写、轮数变大再写、turn 为 0 不写、
 * 同一轮只发一次、写失败可重发。「开着」不等于「在眼前」——手机按返回、pad 右栏切到设置、
 * 退到后台，会话仍是打开的，但用户没在看，这时不写（否则未读白点永远不出现）。
 */
class SeenMarkerTest {

    private fun agent(terminal: String = "t", turn: Long, seen: Long, state: String = "working") =
        Agent(terminal = terminal, title = terminal, state = state, turn = turn, seen = seen)

    /** 已在会话页里（页面可见、app 在前台），页面所示会话为 [terminal]。 */
    private fun markerOnPage(terminal: String = "t") = SeenMarker().apply { setVisible(terminal, true) }

    @Test
    fun `可见性报告先于打开到达时不给上一个会话写`() {
        // 进会话页时「页面可见」先到、openChat 后到：此刻 openTerminal 还是上一个会话 A——
        // A 还带着未读白点、用户点的是 B，不能把 A 标成已读
        val marker = SeenMarker()
        marker.setVisible("B", true)
        assertFalse(marker.shouldMark("A", agent("A", turn = 5, seen = 4)))
        assertTrue(marker.shouldMark("B", agent("B", turn = 3, seen = 2))) // B 打开了
    }

    @Test
    fun `会话页不在眼前时轮数增大不写 回来时补写一次`() {
        val marker = SeenMarker()
        assertFalse(marker.shouldMark("t", agent(turn = 5, seen = 4))) // 还没进会话页
        marker.setVisible("t", true)
        assertTrue(marker.shouldMark("t", agent(turn = 5, seen = 4))) // 进来了：补写
        marker.setVisible("t", false) // 返回 Inbox / 退到后台
        assertFalse(marker.shouldMark("t", agent(turn = 6, seen = 5))) // 期间完成一轮：不写，留给未读白点
        marker.setVisible("t", true) // 回来
        assertTrue(marker.shouldMark("t", agent(turn = 6, seen = 5)))
    }

    @Test
    fun `换会话忘掉发过的记录 可见性跟着页面走`() {
        // pad 右栏换会话：页面所示会话变成 B，A 不再在眼前；B 照常写
        val marker = markerOnPage("A")
        assertTrue(marker.shouldMark("A", agent("A", turn = 5, seen = 4)))
        marker.reset()
        marker.setVisible("B", true)
        assertFalse(marker.shouldMark("A", agent("A", turn = 6, seen = 5)))
        assertTrue(marker.shouldMark("B", agent("B", turn = 5, seen = 4)))
    }

    @Test
    fun `打开时 有没看过的一轮就写 看过了不写`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark("t", agent(turn = 5, seen = 4))) // 打开：seen 落后 → 写
        assertFalse(marker.shouldMark("t", agent(turn = 5, seen = 5))) // 已经看过这一轮：不写
    }

    @Test
    fun `turn 为 0 不写`() {
        // 首轮进行中：还没有可记的轮
        assertFalse(markerOnPage().shouldMark("t", agent(turn = 0, seen = 0)))
    }

    @Test
    fun `开着期间轮数变大再写 同一轮只发一次`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark("t", agent(turn = 5, seen = 4)))
        // 写出去到 hc 把新值推回来之间，别的字段变化也会推 updated：同一轮不再发
        assertFalse(marker.shouldMark("t", agent(turn = 5, seen = 4)))
        assertFalse(marker.shouldMark("t", agent(turn = 5, seen = 5))) // 推回来了：不用写
        assertTrue(marker.shouldMark("t", agent(turn = 6, seen = 5))) // 下一轮完成：再写
        assertFalse(marker.shouldMark("t", agent(turn = 6, seen = 5)))
    }

    @Test
    fun `写入失败后下一次会重发`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark("t", agent(turn = 5, seen = 4)))
        marker.onWriteFailed()
        assertTrue(marker.shouldMark("t", agent(turn = 5, seen = 4)))
    }

    @Test
    fun `不看会话状态 只要 turn 大于 seen`() {
        // 未读标记只认「完成」，写已读却看轮数：开着回复中的会话，上一轮的完成也要记上
        assertTrue(markerOnPage().shouldMark("t", agent(turn = 5, seen = 4, state = "blocked")))
    }
}
