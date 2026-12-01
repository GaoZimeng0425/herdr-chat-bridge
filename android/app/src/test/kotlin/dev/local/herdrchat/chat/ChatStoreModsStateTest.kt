package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * Mods 是否在为打开的会话上报（mods-live-channel 10）：快照带一次，之后 mods_state 变了才推。
 * 会话页据此在没装 Mods 时显示提示行；还没拿到快照时是「未知」，不提示。
 */
class ChatStoreModsStateTest {

    private fun msg(id: String) = ChatMessage(id = id, terminal = "tA", role = "user", parts = listOf(Part.Text("问")))

    private fun ChatStore.snapshot(modsConnected: Boolean) =
        onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(msg("m1")), modsConnected = modsConnected))

    @Test
    fun `打开之后快照之前 Mods 状态未知`() {
        val store = ChatStore().also { it.open("tA") }

        assertNull(store.modsConnected)
    }

    @Test
    fun `快照带着 Mods 状态 mods_state 推来时跟着变`() {
        val store = ChatStore().also { it.open("tA") }

        store.snapshot(modsConnected = false)
        assertEquals(false, store.modsConnected)

        store.onEvent(BridgeEvent.ChatLive("tA", LiveEvent.ModsState(connected = true)))
        assertEquals(true, store.modsConnected)

        store.onEvent(BridgeEvent.ChatLive("tA", LiveEvent.ModsState(connected = false)))
        assertEquals(false, store.modsConnected)
    }

    @Test
    fun `会话切换后以新快照的为准`() {
        val store = ChatStore().also { it.open("tA") }
        store.snapshot(modsConnected = true)

        store.onEvent(BridgeEvent.ChatReset("tA"))
        store.snapshot(modsConnected = false)

        assertEquals(false, store.modsConnected)
    }

    @Test
    fun `换一条会话回到未知 别的终端的 mods_state 不落地`() {
        val store = ChatStore().also { it.open("tA") }
        store.snapshot(modsConnected = false)

        store.onEvent(BridgeEvent.ChatLive("tB", LiveEvent.ModsState(connected = true)))
        assertEquals(false, store.modsConnected)

        store.open("tB")
        assertNull(store.modsConnected)
    }
}
