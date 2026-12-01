package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 光标与「说完了」（mods-live-channel 07）：[ChatStore.replying] 跟着进行中的块开始亮、turn_done 灭；
 * 快照清掉它、靠紧随的重放恢复（一轮已结束的重放末尾有 turn_done）。被打断时已显示的半截不随 turn_done 撤，
 * 留到下一轮开始时 bridge 推来的 drop。
 */
class ChatStoreCursorTest {

    private fun msg(id: String, role: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = listOf(Part.Text(text)))

    private fun started(id: String, kind: BlockKind = BlockKind.TEXT) =
        LiveEvent.Started(blockId = id, kind = kind, toolName = "", summary = "")

    private fun ChatStore.live(vararg events: LiveEvent) {
        for (event in events) onEvent(BridgeEvent.ChatLive("tA", event))
    }

    private fun openedStore(): ChatStore = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(msg("m1", "user", "问"))))
    }

    @Test
    fun `空闲时光标不亮`() {
        assertFalse(openedStore().replying)
    }

    @Test
    fun `首个进行中块开始光标亮 落盘不灭 turn_done 才灭`() {
        val store = openedStore()
        store.live(started("b1"), LiveEvent.Delta("b1", "答"))
        assertTrue(store.replying)

        store.live(LiveEvent.Commit(listOf("b1"), msg("a1", "assistant", "答"), overwrite = false))
        assertTrue(store.replying)

        store.live(LiveEvent.TurnDone)
        assertFalse(store.replying)
    }

    @Test
    fun `被打断 已显示的半截留着直到下一轮开始 bridge 撤它`() {
        val store = openedStore()
        store.live(started("b1"), LiveEvent.Delta("b1", "说到一半"), LiveEvent.TurnDone)
        assertEquals(listOf(LiveBlock("b1", BlockKind.TEXT, "说到一半")), store.liveBlocks)
        assertFalse(store.replying)

        // 下一轮开始：bridge 先撤上一轮的半截，再出新的块
        store.live(LiveEvent.Drop(listOf("b1")), started("b2", BlockKind.USER_INPUT), LiveEvent.Delta("b2", "继续"))
        assertEquals(listOf("b2"), store.liveBlocks.map { it.id })
        assertTrue(store.replying)
    }

    @Test
    fun `说到一半打开 快照后重放进行中的块 光标亮`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(msg("m1", "user", "问"))))
        store.live(started("b1"), LiveEvent.Delta("b1", "说到"))
        assertTrue(store.replying)
    }

    @Test
    fun `一轮结束后打开 重放半截再 turn_done 光标灭 半截在`() {
        val store = openedStore()
        store.live(started("b1"), LiveEvent.Delta("b1", "说到一半"), LiveEvent.TurnDone)
        assertFalse(store.replying)
        assertEquals(listOf("b1"), store.liveBlocks.map { it.id })
    }

    @Test
    fun `快照 reset 换会话 Mods 掉线都把光标清掉`() {
        val store = openedStore()
        store.live(started("b1"))
        store.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = emptyList()))
        assertFalse(store.replying)

        store.live(started("b2"))
        store.onEvent(BridgeEvent.ChatReset("tA"))
        assertFalse(store.replying)

        store.live(started("b3"))
        store.live(LiveEvent.ModsState(connected = false))
        assertFalse(store.replying)

        store.live(started("b4"))
        store.open("tB")
        assertFalse(store.replying)
    }

    @Test
    fun `别的终端的 started 不点亮光标`() {
        val store = openedStore()
        store.onEvent(BridgeEvent.ChatLive("tB", started("b1")))
        assertFalse(store.replying)
    }
}
