package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 列表分组（定稿 B：需要你→置顶→回复中→空闲→完成折叠；Spaces 一列汇总）。 */
class GroupingTest {

    private fun a(
        t: String,
        state: String? = "idle",
        pinned: Boolean = false,
        where: String = "MEETING / 1",
        index: String? = null,
        helpers: Long = 0,
        turn: Long = 0,
        seen: Long = 0,
    ) = Agent(
        terminal = t, title = t, where = where, state = state, pinned = pinned, index = index, helpers = helpers,
        turn = turn, seen = seen,
    )

    @Test
    fun `Inbox 分组序：需要你 到 置顶 到 回复中 到 空闲 到 完成 空组不出现`() {
        val agents = listOf(
            a("t1", state = "idle"),
            a("t2", state = "working"),
            a("t3", state = "idle", pinned = true),
            a("t4", state = "done"),
            a("t5", state = "blocked"),
            a("t6", state = "error"),
        )
        val groups = inboxGroups(agents)
        assertEquals(listOf("需要你", "置顶", "回复中", "空闲", "完成"), groups.map { it.title })
        assertEquals(listOf("t5", "t6"), groups[0].agents.map { it.terminal }) // blocked 在 error 前
        assertEquals(listOf("t3"), groups[1].agents.map { it.terminal })
        assertEquals(listOf("t2"), groups[2].agents.map { it.terminal })
        assertEquals(listOf("t1"), groups[3].agents.map { it.terminal })
        assertEquals(listOf("t4"), groups[4].agents.map { it.terminal })
    }

    @Test
    fun `error 归需要你 blocked 优先展示 置顶条目不重复进状态组`() {
        val agents = listOf(
            a("t1", state = "error"),
            a("t2", state = "blocked"),
            a("t3", state = "working", pinned = true),
        )
        val groups = inboxGroups(agents)
        // 唯一的 working 是 pinned → 只进置顶区，回复中组为空不出现
        assertEquals(listOf("需要你", "置顶"), groups.map { it.title })
        assertEquals(listOf("t2", "t1"), groups[0].agents.map { it.terminal }) // blocked 在 error 前
        assertEquals(listOf("t3"), groups[1].agents.map { it.terminal })
    }

    @Test
    fun `筛选 chips 按看板 index 过滤 pinned 走置顶字段 全部=null`() {
        val agents = listOf(a("t1", index = "waiting"), a("t2"), a("t3", index = "idea"), a("t4", pinned = true))
        assertEquals(4, filterByIndex(agents, null).size)
        assertEquals(listOf("t1"), filterByIndex(agents, "waiting").map { it.terminal })
        assertEquals(listOf("t4"), filterByIndex(agents, PINNED_FILTER).map { it.terminal })
        assertTrue(filterByIndex(agents, "done").isEmpty())
    }

    @Test
    fun `chips 选项动态构造：全部置顶打头 现存 index label 去重按首现序`() {
        val agents = listOf(
            a("t1", index = "waiting"),
            a("t2", pinned = true),
            a("t3", index = "waiting"),
            a("t4", index = "实验"),
        )
        assertEquals(
            listOf(null to "全部", PINNED_FILTER to "置顶", "waiting" to "waiting", "实验" to "实验"),
            indexFilterOptions(agents),
        )
        // index label 撞 PINNED_FILTER 值域：排除不重复出 chip（置顶字段优先）
        assertEquals(
            listOf(null to "全部", PINNED_FILTER to "置顶"),
            indexFilterOptions(listOf(a("t9", index = "pinned"))),
        )
    }

    @Test
    fun `空间汇总：按 space 一列 数会话数 最热状态 blocked 大于 working 大于 idle 大于 done`() {
        val agents = listOf(
            a("t1", where = "M / 1", state = "idle"),
            a("t2", where = "M / 2", state = "blocked"),
            a("t3", where = "M / 3", state = "working"),
            a("t4", where = "U / 1", state = "done"),
        )
        val spaces = spaceSummaries(agents)
        assertEquals(listOf("M", "U"), spaces.map { it.name })
        assertEquals(3, spaces[0].count)
        assertEquals("blocked", spaces[0].hottest)
        assertEquals("done", spaces[1].hottest)
    }

    @Test
    fun `空间内列表：复用 Inbox 分组序 按 tab 号排序`() {
        val agents = listOf(
            a("t1", where = "M / 2", state = "working"),
            a("t2", where = "M / 10"),
            a("t3", where = "M / 1", state = "blocked"),
        )
        val groups = spaceInnerGroups(agents, "M")
        assertEquals(listOf("需要你", "回复中", "空闲"), groups.map { it.title })
        assertEquals(listOf("t3"), groups[0].agents.map { it.terminal })
        assertEquals(listOf("t1"), groups[1].agents.map { it.terminal })
        assertEquals(listOf("t2"), groups[2].agents.map { it.terminal }) // tab 10 数值序在 1 后
    }

    @Test
    fun `space 名取 where 前缀 缺省归未分组`() {
        assertEquals("M", spaceName(a("t", where = "M / 2")))
        assertEquals("—", spaceName(a("t", where = "")))
    }

    // 未读（parity-1-discover 01）：独立于会话状态的一层标记（头像角白点），不参与分组

    @Test
    fun `未读 = 完成且 turn 大于 seen 其它状态一律不算`() {
        fun agent(state: String?, turn: Long, seen: Long) = a("t", state = state, turn = turn, seen = seen)
        assertTrue(isUnread(agent("done", 5, 4))) // 完成了一轮、还没看
        assertFalse(isUnread(agent("done", 5, 5))) // 看过了
        assertFalse(isUnread(agent("done", 5, 6))) // 游标追过头也不算（/clear 后以 hc 推来的值为准）
        // 需要你 / 出错 / 回复中 / 空闲：turn 大于 seen 也不算未读
        for (state in listOf("blocked", "error", "working", "idle")) {
            assertFalse("state=$state 不算未读", isUnread(agent(state, 5, 0)))
        }
        assertFalse(isUnread(agent(null, 5, 0)))
    }

    @Test
    fun `组内未读在前 其余保持原序 分组与组的顺序不变 置顶组同样带标记`() {
        val seenDone = a("d1", state = "done", turn = 3, seen = 3) // 看过
        val unreadA = a("d2", state = "done", turn = 2, seen = 1) // 未读
        val plainDone = a("d3", state = "done", turn = 1, seen = 1)
        val unreadB = a("d4", state = "done", turn = 9, seen = 8) // 未读
        val pinnedSeen = a("p1", state = "done", pinned = true, turn = 2, seen = 2) // 置顶、看过
        val pinnedUnread = a("p2", state = "done", pinned = true, turn = 4, seen = 3) // 置顶、未读
        // 回复中：turn 大于 seen 也不算未读、不排前
        val workingBehind = a("w1", state = "working", turn = 7, seen = 0)
        val workingSeen = a("w2", state = "working", turn = 1, seen = 1)
        val agents = listOf(seenDone, unreadA, plainDone, unreadB, pinnedSeen, pinnedUnread, workingBehind, workingSeen)

        val groups = inboxGroups(agents)
        assertEquals(listOf("置顶", "回复中", "完成"), groups.map { it.title })
        assertEquals(listOf("p2", "p1"), groups[0].agents.map { it.terminal })
        assertEquals(listOf("w1", "w2"), groups[1].agents.map { it.terminal })
        assertEquals(listOf("d2", "d4", "d1", "d3"), groups[2].agents.map { it.terminal })
    }

    @Test
    fun `空间内列表同样未读在前 排序出自分组函数`() {
        // 空间详情页不单独改代码：它复用 inboxGroups，口径自动一致
        val agents = listOf(
            a("t1", where = "M / 1", state = "done", turn = 3, seen = 3),
            a("t2", where = "M / 2", state = "done", turn = 2, seen = 1),
            a("t3", where = "M / 3", state = "done", turn = 5, seen = 4),
        )
        assertEquals(listOf("t2", "t3", "t1"), spaceInnerGroups(agents, "M").single().agents.map { it.terminal })
    }
}
