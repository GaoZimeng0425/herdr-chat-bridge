package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * mods-live-channel 01 只铺协议：实时事件（ChatLive）到了 ChatStore 这一层什么都不做——
 * 消息列表、确认卡、翻页状态原样。进行中区域与光标在票 03 / 07 才进界面，届时改写这里。
 */
class ChatStoreLiveEventsTest {

    private val message = ChatMessage(id = "m2", role = "assistant", parts = listOf(Part.Text("你好")))

    private val lives = listOf(
        LiveEvent.Started("b1", LiveEvent.BlockKind.TEXT, toolName = "", summary = ""),
        LiveEvent.Delta("b1", "你好"),
        LiveEvent.Commit(dropBlockIds = listOf("b1"), message = message, overwrite = false),
        LiveEvent.Drop(listOf("b2")),
        LiveEvent.TurnDone,
        LiveEvent.ModsState(connected = true),
    )

    @Test
    fun `六种实时事件都不改变会话页的状态`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(
            BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(message), more = true, before = "cur-1", modsConnected = true),
        )

        for (live in lives) store.onEvent(BridgeEvent.ChatLive("tA", live))

        assertEquals(listOf("m2"), store.messages.map { it.id })
        assertEquals("tA", store.openTerminal)
        assertFalse(store.loading)
        assertFalse(store.openFailed)
        assertTrue(store.moreHistory)
        assertEquals("cur-1", store.historyCursor())
    }
}
