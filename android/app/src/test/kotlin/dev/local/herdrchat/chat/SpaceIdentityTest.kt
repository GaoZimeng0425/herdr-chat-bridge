package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 空间的身份（new-space-and-session 02）：路由、过滤、列表 key 都走它。 */
class SpaceIdentityTest {

    private fun agent(t: String, where: String, space: String = "") =
        Agent(terminal = t, title = t, where = where, space = space)

    @Test
    fun `身份：有 id 用 id 没有（旧 bridge）退回名字`() {
        assertEquals("sp1", spaceKey(Space(name = "Octok", id = "sp1")))
        assertEquals("name:Octok", spaceKey(Space(name = "Octok")))
    }

    @Test
    fun `重名的两个空间各有各的身份 按身份找得到对的那个`() {
        val spaces = listOf(
            Space(name = "app", id = "sp1", folder = "/code/app-a"),
            Space(name = "app", id = "sp2", folder = "/code/app-b"),
        )
        assertEquals(2, spaces.map { spaceKey(it) }.toSet().size)
        assertEquals("/code/app-b", spaceByKey(spaces, "sp2")?.folder)
        assertNull(spaceByKey(spaces, "sp9"))
    }

    @Test
    fun `旧 bridge 下按名字找 与改之前一致`() {
        val spaces = listOf(Space(name = "Octok"), Space(name = "LAB"))
        assertEquals("LAB", spaceByKey(spaces, "name:LAB")?.name)
        assertNull(spaceByKey(spaces, "name:Nope"))
    }

    @Test
    fun `会话属不属于一个空间：空间有 id 看会话的空间 id 没有就看 where 的空间名`() {
        val byId = Space(name = "app", id = "sp2")
        assertTrue(agentInSpace(agent("t1", where = "app / 1", space = "sp2"), byId))
        // 同名、别的空间
        assertFalse(agentInSpace(agent("t2", where = "app / 1", space = "sp1"), byId))
        // 没有空间标签的会话不属于任何有 id 的空间
        assertFalse(agentInSpace(agent("t3", where = "app / 1"), byId))

        val byName = Space(name = "Octok")
        assertTrue(agentInSpace(agent("t4", where = "Octok / 2", space = "sp7"), byName))
        assertFalse(agentInSpace(agent("t5", where = "Other / 1"), byName))
    }
}
