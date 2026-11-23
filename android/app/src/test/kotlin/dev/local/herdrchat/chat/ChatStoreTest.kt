package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.BridgeStatus
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptOption
import dev.local.herdrchat.net.Space
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * ChatStore 归约测试（06 票 gRPC 事件模型版）：agents/spaces 列表、会话快照/增量/
 * reset、发送占位对账（unary 回执 + canonical 回声替换）、loading/failed/reopen
 * 状态机——后者是 WS 时代空白 bug 修出的 UX 语义，必须钉住。
 */
class ChatStoreTest {

    private fun agent(t: String, state: String? = "idle") =
        Agent(terminal = t, title = "标题$t", where = "UI / 1", state = state, turn = 1)

    private fun msg(id: String, role: String, text: String, terminal: String = "tA", queued: Boolean = false) = ChatMessage(
        id = id,
        terminal = terminal,
        role = role,
        ts = "2026-11-20T12:00:00Z",
        parts = listOf(Part.Text(text)),
        queued = queued,
    )

    private fun snapshot(
        vararg messages: ChatMessage,
        terminal: String = "tA",
        more: Boolean = false,
        before: String = "",
    ) = BridgeEvent.ChatSnapshot(terminal = terminal, messages = messages.toList(), more = more, before = before)

    @Test
    fun `watch 快照全量替换 agents 与 spaces`() {
        val store = ChatStore()
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tA"), agent("tB")), listOf(Space("UI"))))
        assertEquals(listOf("tA", "tB"), store.agents.map { it.terminal })
        assertEquals(listOf("UI"), store.spaces.map { it.name })
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tC")), emptyList()))
        assertEquals(listOf("tC"), store.agents.map { it.terminal })
        assertTrue(store.spaces.isEmpty())
    }

    @Test
    fun `agent_updated 覆盖单条 gone 移除`() {
        val store = ChatStore()
        store.onEvent(BridgeEvent.AgentsSnapshot(listOf(agent("tA"), agent("tB")), emptyList()))
        store.onEvent(BridgeEvent.AgentUpdated(agent("tA", state = "working")))
        assertEquals("working", store.agents.first { it.terminal == "tA" }.state)
        store.onEvent(BridgeEvent.AgentGone(terminal = "tB"))
        assertEquals(listOf("tA"), store.agents.map { it.terminal })
    }

    @Test
    fun `bridge status 未到为 null 到达后跟随最新一条`() {
        val store = ChatStore()
        assertNull(store.bridgeStatus)
        store.onEvent(BridgeEvent.BridgeStatusChanged(BridgeStatus(false, "0.2.0", "")))
        assertEquals(false, store.bridgeStatus?.hcConnected)
        store.onEvent(BridgeEvent.BridgeStatusChanged(BridgeStatus(true, "0.2.0", "0.1.21")))
        assertEquals("0.1.21", store.bridgeStatus?.hcVersion)
    }

    @Test
    fun `打开后 loading 转圈 快照落地解除 markOpenFailed 后可重开`() {
        val store = ChatStore()
        store.open("tA")
        assertTrue(store.loading)
        assertFalse(store.openFailed)
        // 快照没回来（超时/断流）：错误态 + 重试入口
        store.markOpenFailed()
        assertFalse(store.loading)
        assertTrue(store.openFailed)
        // 重开：再次转圈、清失败态
        store.open("tA")
        assertTrue(store.loading)
        assertFalse(store.openFailed)
        store.onEvent(snapshot(msg("m1", "user", "问")))
        assertFalse(store.loading)
        assertEquals(1, store.messages.size)
        // 晚到的失败清除在快照之后不再生效（markOpenFailed 只在 loading 中生效）
        store.markOpenFailed()
        assertFalse(store.openFailed)
    }

    @Test
    fun `会话流事件按 terminal 归属 其他终端不串台`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m1", "user", "问")))
        store.onEvent(snapshot(msg("x1", "user", "别的终端"), terminal = "tB"))
        assertEquals(1, store.messages.size)
        store.onEvent(BridgeEvent.ChatAppended("tB", msg("x2", "assistant", "回")))
        assertEquals(1, store.messages.size)
        store.onEvent(BridgeEvent.ChatAppended("tA", msg("m2", "assistant", "答")))
        assertEquals(2, store.messages.size)
    }

    @Test
    fun `append 追加 update 按 id 覆盖 reset 清空并带走 prompt`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m1", "user", "问"), msg("m2", "assistant", "答")))
        store.onEvent(
            BridgeEvent.PromptShown(
                Prompt(terminal = "tA", screen = "确认？", options = listOf(PromptOption("允许", listOf("enter")))),
            ),
        )
        assertEquals("确认？", store.prompt?.screen)
        store.onEvent(BridgeEvent.ChatReset("tA"))
        assertTrue(store.messages.isEmpty())
        assertNull(store.prompt)
        // reset 后同流新快照（会话切换）照常落地
        store.onEvent(snapshot(msg("n1", "user", "新会话")))
        assertEquals(listOf("n1"), store.messages.map { it.id })
    }

    @Test
    fun `发送占位对账 sending 到 sent canonical 回声替换为服务端消息`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m1", "assistant", "答")))
        store.send("新消息")
        val placeholder = store.messages.last()
        assertEquals(SendState.Sending, placeholder.sendState)
        assertTrue(placeholder.id.startsWith("local:"))
        // unary 成功回执
        store.markSendResult("新消息", ok = true)
        assertEquals(SendState.Sent, store.messages.last().sendState)
        // 流上的 canonical 回声替换占位（同文本）
        store.onEvent(BridgeEvent.ChatAppended("tA", msg("m9", "user", "新消息")))
        val replaced = store.messages.last()
        assertEquals("m9", replaced.id)
        assertNull(replaced.sendState)
        assertEquals("2026-11-20T12:00:00Z", replaced.ts)
    }

    @Test
    fun `排队标记穿透快照与回声替换 草稿占位不带标`() {
        // chatv2 01 票：queued 随消息进 UiMessage；working 期间发出的排队输入以
        // canonical 回声（queued=true）替换本地占位（占位本身不知道排队与否）
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("q1", "user", "排队的输入", queued = true)))
        assertEquals(true, store.messages.first().queued)

        store.send("工作中发的")
        store.markSendResult("工作中发的", ok = true)
        assertEquals(false, store.messages.last().queued) // 占位不带标，等回声
        store.onEvent(BridgeEvent.ChatAppended("tA", msg("q2", "user", "工作中发的", queued = true)))
        assertEquals(true, store.messages.last().queued) // 回声替换带上排队标记
        assertEquals("q2", store.messages.last().id)
    }

    @Test
    fun `发送失败出 failed 占位 retry 重新进入 sending`() {
        val store = ChatStore()
        store.open("tA")
        store.send("会失败")
        store.markSendResult("会失败", ok = false)
        assertEquals(SendState.Failed, store.messages.last().sendState)
        store.retry("会失败")
        assertEquals(SendState.Sending, store.messages.last().sendState)
        assertEquals(1, store.messages.size) // failed 占位被清掉重开，不叠加
    }

    @Test
    fun `同文本双发只对账最早一条占位`() {
        val store = ChatStore()
        store.open("tA")
        store.send("一样的话")
        store.send("一样的话")
        // 第一条的 unary 回执：只有最早占位转 Sent，第二条保持 Sending
        store.markSendResult("一样的话", ok = true)
        assertEquals(SendState.Sent, store.messages[0].sendState)
        assertEquals(SendState.Sending, store.messages[1].sendState)
        // 第一条的 canonical 回声：只替换最早占位，第二条原样
        store.onEvent(BridgeEvent.ChatAppended("tA", msg("m9", "user", "一样的话")))
        assertEquals("m9", store.messages[0].id)
        assertNull(store.messages[0].sendState)
        assertEquals(SendState.Sending, store.messages[1].sendState)
    }

    @Test
    fun `history 前插去重 并改用服务端给的游标`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m3", "user", "3"), msg("m4", "user", "4"), more = true, before = "c-snap"))
        assertEquals("c-snap", store.historyCursor())
        store.onEvent(
            BridgeEvent.HistoryPage(
                terminal = "tA",
                messages = listOf(msg("m2", "user", "2"), msg("m3", "user", "3")),
                more = true,
                before = "c-page",
            ),
        )
        assertEquals(listOf("m2", "m3", "m4"), store.messages.map { it.id })
        assertEquals("c-page", store.historyCursor())
        assertTrue(store.moreHistory)
    }

    @Test
    fun `没有更早时无游标 加载更早不可用`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m1", "user", "1"), more = false))
        assertNull(store.historyCursor())
        assertFalse(store.moreHistory)

        store.open("tA")
        store.onEvent(snapshot(msg("m2", "user", "2"), more = true, before = "c1"))
        store.onEvent(BridgeEvent.HistoryPage("tA", listOf(msg("m1", "user", "1")), more = false, before = ""))
        assertNull(store.historyCursor())
        assertFalse(store.moreHistory)
    }

    @Test
    fun `reset 与重新打开清掉旧会话的游标`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m2", "user", "2"), more = true, before = "c-old"))
        store.onEvent(BridgeEvent.ChatReset("tA"))
        assertNull(store.historyCursor())
        assertFalse(store.moreHistory)

        store.onEvent(snapshot(msg("m2", "user", "2"), more = true, before = "c-old"))
        store.open("tA")
        assertNull(store.historyCursor())
    }

    @Test
    fun `别的终端的 history 页不落地`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(snapshot(msg("m2", "user", "2"), more = true, before = "c-a"))
        store.onEvent(BridgeEvent.HistoryPage("tB", listOf(msg("x", "user", "x")), more = false, before = ""))
        assertEquals("c-a", store.historyCursor())
        assertEquals(listOf("m2"), store.messages.map { it.id })
    }
}
