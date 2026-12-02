package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 横幅（parity-1-discover 05）：Watch 流的 updated 事件对比该会话之前的状态，
 * 转为 需要你 / 出错 / 完成 时产生一条；首份快照与 gone 不产生。
 */
class BannerTest {

    private fun agent(terminal: String = "t1", state: String?, title: String = "修登录页", where: String = "WORK / 2") =
        Agent(terminal = terminal, title = title, where = where, state = state)

    @Test
    fun `转为需要你产生一条横幅 带标题与空间`() {
        val banner = bannerFor(listOf(agent(state = "working")), BridgeEvent.AgentUpdated(agent(state = "blocked")))
        assertEquals(Banner(terminal = "t1", title = "修登录页", space = "WORK", kind = BannerKind.NeedsYou), banner)
    }

    @Test
    fun `转为出错与完成各自产生对应文案`() {
        val before = listOf(agent(state = "working"))
        assertEquals(BannerKind.Error, bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "error")))?.kind)
        assertEquals(BannerKind.Done, bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "done")))?.kind)
        assertEquals("需要你", BannerKind.NeedsYou.text)
        assertEquals("出错了，需要你", BannerKind.Error.text)
        assertEquals("完成了", BannerKind.Done.text)
    }

    @Test
    fun `状态不变不产生`() {
        // 需要你期间标题或轮数变化也会推 updated：不能重复弹
        val before = listOf(agent(state = "blocked"))
        assertNull(bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "blocked", title = "新标题"))))
    }

    @Test
    fun `转为回复中或空闲不产生`() {
        val before = listOf(agent(state = "blocked"))
        assertNull(bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "working"))))
        assertNull(bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "idle"))))
    }

    @Test
    fun `首份快照与 gone 不产生`() {
        val snapshot = BridgeEvent.AgentsSnapshot(listOf(agent(state = "blocked")), emptyList())
        assertNull(bannerFor(emptyList(), snapshot))
        assertNull(bannerFor(listOf(agent(state = "working")), snapshot)) // 重连后的重推快照也不弹
        assertNull(bannerFor(listOf(agent(state = "working")), BridgeEvent.AgentGone("t1")))
    }

    @Test
    fun `之前没见过的会话不产生`() {
        // 没有「之前的状态」可比：不算转换
        assertNull(bannerFor(emptyList(), BridgeEvent.AgentUpdated(agent(state = "blocked"))))
    }

    @Test
    fun `非 agent 子终端不产生`() {
        val before = listOf(agent(state = "working").copy(isAgent = false))
        assertNull(bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "done").copy(isAgent = false))))
    }

    @Test
    fun `同一会话连续转换各产生一条`() {
        var agents = listOf(agent(state = "working"))
        val kinds = mutableListOf<BannerKind?>()
        for (state in listOf("blocked", "working", "error", "done")) {
            val event = BridgeEvent.AgentUpdated(agent(state = state))
            kinds += bannerFor(agents, event)?.kind
            agents = listOf(event.agent)
        }
        assertEquals(listOf(BannerKind.NeedsYou, null, BannerKind.Error, BannerKind.Done), kinds)
    }

    @Test
    fun `标题为空时用目录末段再用终端号`() {
        val before = listOf(agent(state = "working", title = ""))
        val updated = agent(state = "done", title = "").copy(cwd = "/Users/me/proj/")
        assertEquals("proj", bannerFor(before, BridgeEvent.AgentUpdated(updated))?.title)
        assertEquals("t1", bannerFor(before, BridgeEvent.AgentUpdated(agent(state = "done", title = "")))?.title)
    }

    // —— 抑制 ——

    private val banner = Banner(terminal = "t1", title = "修登录页", space = "WORK", kind = BannerKind.NeedsYou)

    private fun gate() = BannerGate().apply {
        setForeground(true)
        setOnboarding(false)
    }

    @Test
    fun `前台且没在看这个会话时放行`() {
        assertTrue(gate().admits(banner))
    }

    @Test
    fun `正在看这个会话时不弹 看别的会话时照弹`() {
        val g = gate()
        g.setChatVisible("t1", true)
        assertFalse(g.admits(banner))
        g.setChatVisible("t1", false) // 按返回 / pad 右栏切到设置
        g.setChatVisible("t2", true)
        assertTrue(g.admits(banner))
    }

    @Test
    fun `换会话时旧页面的不可见晚到 不清掉新页面`() {
        // pad 右栏换会话：新会话的「可见」可能先于旧会话的「不可见」到达
        val g = gate()
        g.setChatVisible("t1", true)
        g.setChatVisible("t2", true)
        g.setChatVisible("t1", false)
        assertTrue(g.admits(banner)) // 在看 t2，t1 的横幅照弹
        assertFalse(g.admits(banner.copy(terminal = "t2")))
    }

    @Test
    fun `app 不在前台时不弹`() {
        val g = gate()
        g.setForeground(false)
        assertFalse(g.admits(banner))
    }

    @Test
    fun `引导页时不弹`() {
        val g = gate()
        g.setOnboarding(true)
        assertFalse(g.admits(banner))
    }

    @Test
    fun `还没报告前后台时按不在前台处理`() {
        assertFalse(BannerGate().apply { setOnboarding(false) }.admits(banner))
    }

    // —— 顶部插槽：同一时刻只留最新一条 ——

    @Test
    fun `新横幅替换旧的`() {
        val slot = TopSlot().show(banner, id = 1).show(banner.copy(terminal = "t2"), id = 2)
        assertEquals("t2", slot.banner?.banner?.terminal)
        assertEquals(2L, slot.banner?.id)
    }

    @Test
    fun `旧横幅的到时消失不清掉新横幅`() {
        val slot = TopSlot().show(banner, id = 1).show(banner.copy(terminal = "t2"), id = 2)
        assertEquals(slot, slot.dismiss(1))
        assertNull(slot.dismiss(2).banner)
    }

    // —— 胶囊角标 ——

    @Test
    fun `角标数与 Inbox 需要你组条数一致`() {
        val agents = listOf(
            agent("a", "blocked"),
            agent("b", "error"),
            // 置顶的进置顶组，不在需要你组
            agent("c", "blocked").copy(pinned = true),
            agent("d", "working"),
            agent("e", "done"),
        )
        assertEquals(inboxGroups(agents).first { it.title == "需要你" }.agents.size, needsYouCount(agents))
        assertEquals(2, needsYouCount(agents))
        assertEquals(0, needsYouCount(listOf(agent("d", "working"))))
    }
}
