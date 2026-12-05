package dev.local.herdrchat.chat

import dev.local.herdrchat.Chat
import dev.local.herdrchat.TerminalScreen
import dev.local.herdrchat.agentRoute
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.widget.widgetRows
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 会话卡片 v2 纯逻辑测试（session-card-v2 缝 2）：
 * 子会话归属、状态标记四态、用量颜色分档、#数字、模型 · effort、tools 99+、跳过非 agent。
 */
class SessionCardModelTest {

    private fun a(
        t: String,
        state: String? = "idle",
        parent: String = "",
        where: String = "Mobile / 1",
        pinned: Boolean = false,
        turn: Long = 0,
        seen: Long = 0,
        isAgent: Boolean = true,
        tools: Long = 0,
        space: String = "",
    ) = Agent(
        terminal = t,
        title = "title-$t",
        where = where,
        state = state,
        parent = parent,
        pinned = pinned,
        turn = turn,
        seen = seen,
        isAgent = isAgent,
        tools = tools,
        space = space,
    )

    // —— 1. 子会话归属 ——

    @Test
    fun `子会话按 parent 归到父会话卡片下 不在顶层另占一张卡`() {
        val list = listOf(
            a("p1", state = "working"),
            a("c1", state = "done", parent = "p1"),
            a("c2", state = null, parent = "p1", isAgent = false),
            a("p2", state = "idle"),
        )
        val groups = inboxSessionGroups(list)
        val topIds = groups.flatMap { g -> g.cards.map { it.agent.terminal } }
        assertEquals(listOf("p1", "p2"), topIds)

        val p1Card = groups.flatMap { it.cards }.first { it.agent.terminal == "p1" }
        assertEquals(listOf("c1", "c2"), p1Card.children.map { it.terminal })
    }

    @Test
    fun `父会话不在列表里时 子会话独立成卡 不会凭空消失`() {
        val list = listOf(
            a("orphan-agent", state = "working", parent = "gone-parent"),
            a("orphan-prog", state = null, parent = "gone-parent", isAgent = false),
        )
        val groups = inboxSessionGroups(list)
        val topIds = groups.flatMap { g -> g.cards.map { it.agent.terminal } }
        assertEquals(listOf("orphan-agent", "orphan-prog"), topIds)
    }

    @Test
    fun `孙辈只挂一层 归到最近的在列表里有卡的祖先下面`() {
        val list = listOf(
            a("root", state = "working"),
            a("child", state = "working", parent = "root"),
            a("grand", state = null, parent = "child", isAgent = false),
            a("great", state = "done", parent = "grand"),
        )
        val groups = inboxSessionGroups(list)
        val cards = groups.flatMap { it.cards }
        assertEquals(listOf("root"), cards.map { it.agent.terminal })
        assertEquals(listOf("child", "grand", "great"), cards.single().children.map { it.terminal })
    }

    @Test
    fun `脏数据 parent 成环时不死循环且不丢条目`() {
        val list = listOf(
            a("a", state = "idle", parent = "b"),
            a("b", state = "idle", parent = "a"),
        )
        val groups = inboxSessionGroups(list)
        val allIds = groups.flatMap { g -> g.cards.flatMap { listOf(it.agent.terminal) + it.children.map { c -> c.terminal } } }
        assertEquals(setOf("a", "b"), allIds.toSet())
        // 谁当根要确定：环里在列表中最靠前的那个
        assertEquals(listOf("a"), groups.flatMap { g -> g.cards.map { it.agent.terminal } })
    }

    // —— 点击去向 ——

    @Test
    fun `点卡去向：agent 进会话页 普通程序进只读终端画面`() {
        assertEquals(Chat("c1"), agentRoute(a("c1", state = "working")))
        assertEquals(TerminalScreen("c2"), agentRoute(a("c2", state = null, isAgent = false)))
    }

    @Test
    fun `空间详情页：父卡带出其全部子会话 同空间的子会话不重复成卡 真孤儿仍成卡 分组序与未读优先不变`() {
        val list = listOf(
            a("p1", state = "done", where = "Vela / 2", turn = 1, seen = 1),
            // 未读排前
            a("p2", state = "done", where = "Vela / 1", turn = 2, seen = 1),
            // where 空仍跟父卡
            a("c1", state = null, where = "", parent = "p2", isAgent = false),
            // hc 起的子终端继承父会话的 where：同空间的 agent 子会话只以子行出现，不另占卡
            a("c2", state = "working", where = "Vela / 2", parent = "p2"),
            // 父会话已不在列表里：在这个空间里独立成卡
            a("c3", state = "working", where = "Vela / 3", parent = "gone"),
            // 别的空间的一律不出现
            a("other", state = "working", where = "Other / 1"),
        )
        val groups = spaceSessionGroups(list, Space(name = "Vela"))
        assertEquals(listOf("回复中", "完成"), groups.map { it.title })
        assertEquals(listOf("c3"), groups.first { it.title == "回复中" }.cards.map { it.agent.terminal })
        val done = groups.first { it.title == "完成" }.cards
        assertEquals(listOf("p2", "p1"), done.map { it.agent.terminal })
        assertEquals(listOf("c1", "c2"), done.first().children.map { it.terminal })
    }

    @Test
    fun `空间详情页：父卡在别的空间时 跨空间孤儿再次归拢孙辈（含无 where 孙辈）不拆成两张卡`() {
        val list = listOf(
            a("pA", state = "working", where = "SpaceA / 1"),
            a("cB", state = "working", where = "SpaceB / 1", parent = "pA"),
            a("gB", state = "done", where = "SpaceB / 2", parent = "cB"),
            a("gNoWhere", state = null, where = "", parent = "cB", isAgent = false),
        )
        val groups = spaceSessionGroups(list, Space(name = "SpaceB"))
        val cards = groups.flatMap { it.cards }
        assertEquals(listOf("cB"), cards.map { it.agent.terminal })
        assertEquals(listOf("gB", "gNoWhere"), cards.single().children.map { it.terminal })
    }

    @Test
    fun `空间详情页：重名的两个空间按身份各出各的卡 没有 id 时仍按名字`() {
        val list = listOf(
            a("a1", state = "working", where = "app / 1", space = "sp1"),
            a("a2", state = "done", where = "app / 2", space = "sp2"),
            a("a3", state = "idle", where = "app / 3", space = "sp2"),
        )
        fun cards(s: Space) = spaceSessionGroups(list, s).flatMap { it.cards }.map { it.agent.terminal }.toSet()
        assertEquals(setOf("a1"), cards(Space(name = "app", id = "sp1")))
        assertEquals(setOf("a2", "a3"), cards(Space(name = "app", id = "sp2")))
        // 旧 bridge：空间没有 id，退回按名字——与改之前一致（重名的并在一起）
        assertEquals(setOf("a1", "a2", "a3"), cards(Space(name = "app")))
    }

    // —— 2. 状态标记四态 ——

    @Test
    fun `状态标记四态：需要你与出错红点 回复中黄圆环 完成未读绿点 其余灰圆环`() {
        assertEquals(StatusMark.NeedsYou, statusMarkFor(a("t1", state = "blocked")))
        assertEquals(StatusMark.NeedsYou, statusMarkFor(a("t2", state = "error")))
        assertEquals(StatusMark.Working, statusMarkFor(a("t3", state = "working")))
        assertEquals(StatusMark.DoneUnread, statusMarkFor(a("t4", state = "done", turn = 3, seen = 2)))
        assertEquals(StatusMark.Quiet, statusMarkFor(a("t5", state = "done", turn = 3, seen = 3)))
        assertEquals(StatusMark.Quiet, statusMarkFor(a("t6", state = "idle", turn = 3, seen = 0)))
        assertEquals(StatusMark.Quiet, statusMarkFor(a("t7", state = null, isAgent = false)))
        assertEquals(StatusMark.Quiet, statusMarkFor(a("t8", state = "done", turn = 3, seen = 0, isAgent = false)))
    }

    // —— 3. 上下文用量分档 ——

    @Test
    fun `上下文用量分档：取不到用量或窗口为 0 不显示 小于 50 绿 50 到 80 黄 大于等于 80 红`() {
        assertNull(contextUsageFor(used = 100_000, window = 0))
        assertNull(contextUsageFor(used = 0, window = -1))
        assertNull(contextUsageFor(used = 0, window = 1_000_000))

        val low = contextUsageFor(used = 499_999, window = 1_000_000)!!
        assertEquals(0.499999f, low.ratio, 0.0001f)
        assertEquals(ContextTone.Low, low.tone)

        val midAt50 = contextUsageFor(used = 500_000, window = 1_000_000)!!
        assertEquals(0.5f, midAt50.ratio, 0.0001f)
        assertEquals(ContextTone.Medium, midAt50.tone)

        val midBelow80 = contextUsageFor(used = 799_999, window = 1_000_000)!!
        assertEquals(ContextTone.Medium, midBelow80.tone)

        val highAt80 = contextUsageFor(used = 800_000, window = 1_000_000)!!
        assertEquals(0.8f, highAt80.ratio, 0.0001f)
        assertEquals(ContextTone.High, highAt80.tone)

        val clamped = contextUsageFor(used = 1_200_000, window = 1_000_000)!!
        assertEquals(1f, clamped.ratio, 0.0001f)
        assertEquals(ContextTone.High, clamped.tone)
    }

    // —— 4. 空间 / tab #数字 ——

    @Test
    fun `第二行空间与 tab：纯数字 tab 显示为 #数字 命名 tab 与异常串原样保留`() {
        assertEquals("Mobile / #1", formatWhere("Mobile / 1"))
        assertEquals("Mobile / #12", formatWhere("Mobile / 12"))
        assertEquals("herdr-chat-bridge / 票05 思考与消息", formatWhere("herdr-chat-bridge / 票05 思考与消息"))
        assertEquals("Mobile / 1a", formatWhere("Mobile / 1a"))
        assertEquals("Mobile", formatWhere("Mobile"))
        assertEquals("", formatWhere(""))
    }

    // —— 5. 分支 · 模型 · effort（session-info 01）——

    @Test
    fun `第三行分支 模型 effort 依次拼接`() {
        assertEquals("main · opus-5-5 · high", formatCardMeta("main", "opus-5-5", "high"))
    }

    @Test
    fun `第三行缺哪项不显示哪项 不留孤立分隔点`() {
        assertEquals("opus-5-5 · high", formatCardMeta("", "opus-5-5", "high"))
        assertEquals("feature/x · high", formatCardMeta("feature/x", "", "high"))
        assertEquals("0123456 · opus-5-5", formatCardMeta("0123456", "opus-5-5", ""))
        assertEquals("main", formatCardMeta("main", " ", ""))
        assertEquals("medium", formatCardMeta("", "", "medium"))
        assertEquals("", formatCardMeta(" ", "  ", " "))
    }

    // —— 6. tools 角标 ——

    @Test
    fun `tools 角标：为 0 隐藏 超过 99 显示 99+`() {
        assertNull(formatToolsCount(0))
        assertNull(formatToolsCount(-1))
        assertEquals("1", formatToolsCount(1))
        assertEquals("99", formatToolsCount(99))
        assertEquals("99+", formatToolsCount(100))
        assertEquals("99+", formatToolsCount(320))
    }

    // —— 7. 非 agent 跳过（小部件、未读、SeenMarker、spaceSummaries） ——

    @Test
    fun `小部件与未读逻辑一律跳过 isAgent=false 的条目`() {
        val agent = a("t1", state = "done", turn = 2, seen = 1, isAgent = true)
        val childProg = a("t2", state = null, parent = "t1", turn = 2, seen = 0, isAgent = false)
        val fakeDoneProg = a("t3", state = "done", parent = "t1", turn = 2, seen = 0, isAgent = false)

        assertTrue(isUnread(agent))
        assertFalse(isUnread(childProg))
        assertFalse(isUnread(fakeDoneProg))

        val marker = SeenMarker()
        marker.setVisible("t2", true)
        assertFalse(marker.shouldMark("t2", childProg))

        val rows = widgetRows(listOf(agent, childProg, fakeDoneProg))
        assertEquals(listOf("t1"), rows.map { it.terminal })

        val summaries = spaceSummaries(listOf(agent, childProg))
        assertEquals(1, summaries.single().count)
    }
}
