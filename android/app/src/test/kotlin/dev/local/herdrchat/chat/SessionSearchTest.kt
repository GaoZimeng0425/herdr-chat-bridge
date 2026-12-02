package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import org.junit.Assert.assertEquals
import org.junit.Test

/** 搜索 / 跳转（parity-1-discover 04）：过滤纯函数。 */
class SessionSearchTest {

    private fun agent(t: String, title: String = "", where: String = "", cwd: String = "", state: String? = "idle", parent: String = "", isAgent: Boolean = true) =
        Agent(terminal = t, title = title, where = where, cwd = cwd, state = state, parent = parent, isAgent = isAgent)

    private fun cardIds(agents: List<Agent>, query: String) = searchSessions(agents, query).map { it.agent.terminal }

    @Test
    fun `按会话标题匹配`() {
        val agents = listOf(agent("t1", title = "重构签名体系"), agent("t2", title = "整理 fixtures"))
        assertEquals(listOf("t1"), cardIds(agents, "签名"))
    }

    @Test
    fun `按空间名 标签页名 项目目录最后一段匹配`() {
        val agents = listOf(
            agent("t1", title = "a", where = "MEETING / 2", cwd = "/Users/x/work/alpha"),
            agent("t2", title = "b", where = "LAB / review", cwd = "/Users/x/work/beta"),
            agent("t3", title = "c", where = "DOCS / 1", cwd = "/Users/meeting/gamma"),
        )
        assertEquals(listOf("t1"), cardIds(agents, "MEETING"))
        assertEquals(listOf("t2"), cardIds(agents, "review"))
        assertEquals(listOf("t3"), cardIds(agents, "gamma"))
        // cwd 只看最后一段：父目录里的 "work" 不算命中
        assertEquals(emptyList<String>(), cardIds(agents, "work"))
    }

    @Test
    fun `子会话标题命中算父卡命中 卡里带全部子会话 子会话不单独成卡`() {
        val agents = listOf(
            agent("p1", title = "父会话"),
            agent("c1", title = "build server", parent = "p1", isAgent = false, state = null),
            agent("c2", title = "lint", parent = "p1", isAgent = false, state = null),
            agent("t9", title = "无关"),
        )
        val cards = searchSessions(agents, "build")
        assertEquals(listOf("p1"), cards.map { it.agent.terminal })
        assertEquals(listOf("c1", "c2"), cards.single().children.map { it.terminal })
    }

    @Test
    fun `父会话不在列表里时 子会话自己成卡并能被搜到`() {
        val agents = listOf(agent("c1", title = "build server", parent = "gone", isAgent = false, state = null))
        assertEquals(listOf("c1"), cardIds(agents, "build"))
    }

    @Test
    fun `空间按名匹配 顺序同 Spaces 页 空词列全部含空空间`() {
        val spaces = listOf(
            Space(name = "DOCS", agents = 0),
            Space(name = "MEETING", agents = 2),
            Space(name = "LAB", agents = 1),
        )
        assertEquals(listOf("MEETING", "LAB", "DOCS"), searchSpaces(spaces, " ").map { it.name })
        assertEquals(listOf("LAB"), searchSpaces(spaces, "la").map { it.name })
    }

    @Test
    fun `不分大小写 去首尾空白`() {
        val agents = listOf(agent("t1", title = "Weekly Report"), agent("t2", title = "other"))
        assertEquals(listOf("t1"), cardIds(agents, "  weekly REP \t"))
    }

    @Test
    fun `空词或纯空白不过滤 顺序同 Inbox 分组摊平`() {
        val agents = listOf(
            agent("t1", title = "空闲", state = "idle"),
            agent("t2", title = "要确认", state = "blocked"),
            agent("t3", title = "在跑", state = "working"),
        )
        // Inbox 序：需要你 → 回复中 → 空闲
        assertEquals(listOf("t2", "t3", "t1"), cardIds(agents, ""))
        assertEquals(listOf("t2", "t3", "t1"), cardIds(agents, "   "))
    }
}
