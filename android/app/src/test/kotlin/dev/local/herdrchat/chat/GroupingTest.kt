package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 列表分组（Inbox / Index / Spaces 三视图）的纯逻辑。 */
class GroupingTest {

    private fun a(
        t: String, state: String? = "idle", pinned: Boolean = false,
        where: String = "MEETING / 1", index: String? = null, helpers: Long = 0,
    ) = Agent(terminal = t, title = t, where = where, state = state, pinned = pinned, index = index, helpers = helpers)

    @Test
    fun `Inbox 视图：Pinned 区置顶 + 按状态分组 空组不出现`() {
        val agents = listOf(
            a("t1", state = "idle"), a("t2", state = "working"),
            a("t3", state = "idle", pinned = true), a("t4", state = "done"),
            a("t5", state = "blocked", pinned = true),
        )
        val groups = inboxGroups(agents)
        // pinned 的条目只出现在置顶区（t5 是 blocked 但被 Pinned 吸收，不重复进状态组）
        assertEquals(listOf("Pinned", "回复中", "空闲", "完成"), groups.map { it.title })
        assertEquals(listOf("t3", "t5"), groups[0].agents.map { it.terminal })
        assertEquals(listOf("t2"), groups[1].agents.map { it.terminal })
        assertEquals(listOf("t1"), groups[2].agents.map { it.terminal })
    }

    @Test
    fun `Inbox 视图：没有置顶时无 Pinned 区 全空列表无组`() {
        assertEquals(listOf("空闲"), inboxGroups(listOf(a("t1"))).map { it.title })
        assertTrue(inboxGroups(emptyList()).isEmpty())
    }

    @Test
    fun `Index 视图：按看板分类分组 未分类兜底 分类按出现序`() {
        val agents = listOf(
            a("t1", index = "waiting"), a("t2"), a("t3", index = "idea"),
            a("t4", index = "waiting"), a("t5", index = null),
        )
        val groups = indexGroups(agents)
        assertEquals(listOf("waiting", "idea", "未分类"), groups.map { it.title })
        assertEquals(listOf("t1", "t4"), groups[0].agents.map { it.terminal })
        assertEquals(listOf("t2", "t5"), groups[2].agents.map { it.terminal })
    }

    @Test
    fun `Spaces 视图：按 where 前缀分组 组内按 tab 号`() {
        val agents = listOf(
            a("t1", where = "MEETING / 2"), a("t2", where = "UI / 1"),
            a("t3", where = "MEETING / 1"), a("t4", where = "MEETING / 10"),
        )
        val groups = spaceGroups(agents)
        assertEquals(listOf("MEETING", "UI"), groups.map { it.title })
        assertEquals(listOf("t3", "t1", "t4"), groups[0].agents.map { it.terminal }) // tab 1,2,10 数值序
    }
}
