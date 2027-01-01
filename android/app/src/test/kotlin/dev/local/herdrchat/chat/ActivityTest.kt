package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 会话页活动 pill 的内容（moshi-parity 07）：在跑的数、子会话、后台命令怎么分。 */
class ActivityTest {

    private fun agent(t: String, parent: String = "", state: String? = "idle", tools: Long = 0) =
        Agent(terminal = t, title = t, parent = parent, state = state, tools = tools)

    @Test
    fun `没有在跑的事就没有 pill`() {
        assertNull(activityFor(agent("p", tools = 0), listOf(agent("p"))))
        assertNull("会话本身不在列表里也没有", activityFor(null, listOf(agent("c", parent = "p"))))
    }

    @Test
    fun `在跑的数扣掉还在回复的子会话 剩下算后台命令`() {
        val parent = agent("p", state = "working", tools = 3)
        val workingChild = agent("c1", parent = "p", state = "working")
        val doneChild = agent("c2", parent = "p", state = "done")
        val activity = activityFor(parent, listOf(parent, workingChild, doneChild, agent("x", parent = "other")))!!
        assertEquals(listOf("c1", "c2"), activity.children.map { it.terminal }) // 只认直接子会话，按列表原序
        assertEquals(2, activity.backgroundCommands) // 3 − 1 个在回复的子会话
        assertEquals(3, activity.running)
    }

    @Test
    fun `子会话比计数多时后台命令不为负`() {
        val parent = agent("p", tools = 1)
        val children = listOf(agent("c1", parent = "p", state = "working"), agent("c2", parent = "p", state = "working"))
        val activity = activityFor(parent, children)!!
        assertEquals(0, activity.backgroundCommands)
        assertEquals(2, activity.running)
    }
}
