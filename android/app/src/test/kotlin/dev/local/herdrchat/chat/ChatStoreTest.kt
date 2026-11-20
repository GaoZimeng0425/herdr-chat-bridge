package dev.local.herdrchat.chat

import dev.local.herdrchat.net.AckError
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ServerFrame
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * ChatStore 归约测试：agents 列表、chat 会话、发送对账（protocol.md 客户端契约）。
 */
class ChatStoreTest {

    private fun agent(t: String, state: String? = "idle") =
        Agent(terminal = t, title = "标题$t", where = "UI / 1", state = state, turn = 1)

    private fun msg(id: String, role: String, text: String) = dev.local.herdrchat.net.ChatMessage(
        id = id,
        terminal = "tA",
        role = role,
        ts = "2026-11-20T12:00:00Z",
        parts = listOf(Part.Text(text)),
    )

    @Test
    fun `agents 帧全量替换本地列表`() {
        val store = ChatStore()
        store.onFrame(ServerFrame.Agents(agents = listOf(agent("tA"), agent("tB"))))
        assertEquals(listOf("tA", "tB"), store.agents.map { it.terminal })
        store.onFrame(ServerFrame.Agents(agents = listOf(agent("tC"))))
        assertEquals(listOf("tC"), store.agents.map { it.terminal })
    }

    @Test
    fun `agent_update 覆盖单条 gone 移除`() {
        val store = ChatStore()
        store.onFrame(ServerFrame.Agents(agents = listOf(agent("tA"), agent("tB"))))
        store.onFrame(ServerFrame.AgentUpdate(agent("tA", state = "working")))
        assertEquals("working", store.agents.first { it.terminal == "tA" }.state)
        store.onFrame(ServerFrame.AgentGone(terminal = "tB"))
        assertEquals(listOf("tA"), store.agents.map { it.terminal })
    }

    @Test
    fun `chat open 后 messages 替换 append 追加 update 覆盖 reset 清空`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        store.onFrame(ServerFrame.ChatMessages(rid = 7, terminal = "tA", messages = listOf(msg("m1", "user", "问题"), msg("m2", "assistant", "回答"))))
        assertEquals(2, store.messages.size)

        store.onFrame(ServerFrame.ChatAppend(terminal = "tA", message = msg("m3", "assistant", "补充")))
        assertEquals(3, store.messages.size)

        store.onFrame(ServerFrame.ChatUpdate(terminal = "tA", message = msg("m2", "assistant", "回答(带工具结果)")))
        assertEquals("回答(带工具结果)", (store.messages[1].parts[0] as Part.Text).text)

        store.onFrame(ServerFrame.ChatReset(terminal = "tA"))
        assertTrue(store.messages.isEmpty())
    }

    @Test
    fun `发送对账 sending 到 sent 到回声替换`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        store.onFrame(ServerFrame.ChatMessages(rid = 7, terminal = "tA", messages = listOf(msg("m1", "assistant", "在"))))
        val rid = store.send("手机发的话") // 本地占位：sending
        assertEquals(2, store.messages.size)
        val local = store.messages.last()
        assertEquals(SendState.Sending, local.sendState)
        assertEquals("手机发的话", (local.parts[0] as Part.Text).text)

        store.onFrame(ServerFrame.Ack(rid = rid, ok = true)) // → sent
        assertEquals(SendState.Sent, store.messages.last().sendState)

        // 同文本 user 回声到达 → 用规范消息替换占位
        store.onFrame(ServerFrame.ChatAppend(terminal = "tA", message = msg("srv-1", "user", "手机发的话")))
        assertEquals(2, store.messages.size)
        assertEquals("srv-1", store.messages.last().id)
        assertNull(store.messages.last().sendState)
    }

    @Test
    fun `ack 失败标 failed 可重试`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        store.onFrame(ServerFrame.ChatMessages(rid = 7, terminal = "tA", messages = emptyList()))
        val rid = store.send("发不出去的话")
        store.onFrame(ServerFrame.Ack(rid = rid, ok = false))
        assertEquals(SendState.Failed, store.messages.last().sendState)
    }

    @Test
    fun `append 的 assistant 回复跟在占位后面 不误吞`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        val rid = store.send("问一句")
        store.onFrame(ServerFrame.Ack(rid = rid, ok = true))
        // 服务端回声还没到，assistant 先回（顺序防御）
        store.onFrame(ServerFrame.ChatAppend(terminal = "tA", message = msg("srv-a", "assistant", "回复")))
        assertEquals(2, store.messages.size)
        store.onFrame(ServerFrame.ChatAppend(terminal = "tA", message = msg("srv-1", "user", "问一句")))
        assertEquals(2, store.messages.size) // 占位被规范 user 替换，assistant 保留
        assertEquals("srv-a", store.messages.last().id)
    }

    @Test
    fun `open 置 loading 快照到达清除`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        assertTrue(store.loading)
        store.onFrame(ServerFrame.ChatMessages(rid = 7, terminal = "tA", messages = listOf(msg("m1", "user", "问"))))
        assertFalse(store.loading)
    }

    @Test
    fun `超时或发送失败置 openFailed 重开复位`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        store.markOpenFailed()
        assertFalse(store.loading)
        assertTrue(store.openFailed)
        store.open("tA", rid = 8)
        assertTrue(store.loading)
        assertFalse(store.openFailed)
    }

    @Test
    fun `chat open 的错误 ack 立即置失败`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        store.onFrame(ServerFrame.Ack(rid = 7, ok = false, error = AckError(code = "no_such_terminal")))
        assertTrue(store.openFailed)
        assertFalse(store.loading)
    }

    @Test
    fun `rid 不匹配的快照不清 loading`() {
        val store = ChatStore()
        store.open("tA", rid = 7)
        // 旧连接/旧一次 open 的快照（rid 对不上）不得当成这次 open 的回包
        store.onFrame(ServerFrame.ChatMessages(rid = 2, terminal = "tA", messages = listOf(msg("m1", "user", "旧的"))))
        assertTrue(store.loading)
        assertTrue(store.messages.isEmpty())
    }

    @Test
    fun `退避 1s 起翻倍封顶 30s`() {
        assertEquals(1000L, backoffMs(0))
        assertEquals(2000L, backoffMs(1))
        assertEquals(4000L, backoffMs(2))
        assertEquals(8000L, backoffMs(3))
        assertEquals(16000L, backoffMs(4))
        assertEquals(30000L, backoffMs(5))
        assertEquals(30000L, backoffMs(9))
    }
}
