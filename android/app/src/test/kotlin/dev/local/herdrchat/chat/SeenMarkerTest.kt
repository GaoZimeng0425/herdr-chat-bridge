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

    private fun agent(turn: Long, seen: Long, state: String = "working") =
        Agent(terminal = "t", title = "t", state = state, turn = turn, seen = seen)

    /** 已在会话页里（页面可见、app 在前台）。 */
    private fun markerOnPage() = SeenMarker().apply { setVisible(true) }

    @Test
    fun `会话页不在眼前时轮数增大不写 回来时补写一次`() {
        val marker = SeenMarker()
        assertFalse(marker.shouldMark(agent(turn = 5, seen = 4))) // 还没进会话页
        marker.setVisible(true)
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4))) // 进来了：补写
        marker.setVisible(false) // 返回 Inbox / 退到后台
        assertFalse(marker.shouldMark(agent(turn = 6, seen = 5))) // 期间完成一轮：不写，留给未读白点
        marker.setVisible(true) // 回来
        assertTrue(marker.shouldMark(agent(turn = 6, seen = 5)))
    }

    @Test
    fun `换会话忘掉发过的记录 可见性不变`() {
        // pad 右栏换会话时页面不离开组合：仍是「在眼前」，新会话照常写
        val marker = markerOnPage()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4)))
        marker.reset()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4)))
    }

    @Test
    fun `打开时 有没看过的一轮就写 看过了不写`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4))) // 打开：seen 落后 → 写
        assertFalse(marker.shouldMark(agent(turn = 5, seen = 5))) // 已经看过这一轮：不写
    }

    @Test
    fun `turn 为 0 不写`() {
        // 首轮进行中：还没有可记的轮
        assertFalse(markerOnPage().shouldMark(agent(turn = 0, seen = 0)))
    }

    @Test
    fun `开着期间轮数变大再写 同一轮只发一次`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4)))
        // 写出去到 hc 把新值推回来之间，别的字段变化也会推 updated：同一轮不再发
        assertFalse(marker.shouldMark(agent(turn = 5, seen = 4)))
        assertFalse(marker.shouldMark(agent(turn = 5, seen = 5))) // 推回来了：不用写
        assertTrue(marker.shouldMark(agent(turn = 6, seen = 5))) // 下一轮完成：再写
        assertFalse(marker.shouldMark(agent(turn = 6, seen = 5)))
    }

    @Test
    fun `写入失败后下一次会重发`() {
        val marker = markerOnPage()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4)))
        marker.onWriteFailed()
        assertTrue(marker.shouldMark(agent(turn = 5, seen = 4)))
    }

    @Test
    fun `不看会话状态 只要 turn 大于 seen`() {
        // 未读标记只认「完成」，写已读却看轮数：开着回复中的会话，上一轮的完成也要记上
        assertTrue(markerOnPage().shouldMark(agent(turn = 5, seen = 4, state = "blocked")))
    }
}
