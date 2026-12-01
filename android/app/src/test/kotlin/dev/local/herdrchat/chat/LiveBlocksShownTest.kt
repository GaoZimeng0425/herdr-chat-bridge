package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 进行中的块哪些上屏（mods-live-channel 05）：思考块按现有折叠样式出「思考中」（本机的思考正文是空的，
 * 空的也出）；你发的话立刻显示为用户消息——但手机上刚发、本地「发送中」占位还在的那句不再出第二条，
 * 落盘后由既有规则（同文本替换占位）换成正式的。从 ChatStore 这一头喂事件，看 [shownLiveBlocks]。
 */
class LiveBlocksShownTest {

    private fun msg(id: String, role: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = listOf(Part.Text(text)))

    private fun ChatStore.live(vararg events: LiveEvent) {
        for (event in events) onEvent(BridgeEvent.ChatLive("tA", event))
    }

    private fun ChatStore.block(id: String, kind: BlockKind, text: String) {
        live(LiveEvent.Started(blockId = id, kind = kind, toolName = "", summary = ""))
        if (text.isNotEmpty()) live(LiveEvent.Delta(id, text))
    }

    private fun opened(): ChatStore = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(msg("m1", "user", "问"))))
    }

    private fun ChatStore.shown() = shownLiveBlocks(liveBlocks, messages).map { it.id to it.kind }

    @Test
    fun `思考块逐段变长 空的也上屏`() {
        val store = opened()
        store.block("b1", BlockKind.THINKING, "")
        assertEquals(listOf("b1" to BlockKind.THINKING), store.shown())

        store.live(LiveEvent.Delta("b1", "先想"), LiveEvent.Delta("b1", "一想"))
        assertEquals("先想一想", shownLiveBlocks(store.liveBlocks, store.messages).single().text)
    }

    @Test
    fun `还没出字的正文块与用户输入块不占位`() {
        val store = opened()
        store.block("b1", BlockKind.USER_INPUT, "")
        store.block("b2", BlockKind.TEXT, "")
        assertEquals(emptyList<Pair<String, BlockKind>>(), store.shown())
    }

    @Test
    fun `Mac 上敲的话立刻上屏 落盘后换成正式的用户消息 不出两条`() {
        val store = opened()
        store.block("b1", BlockKind.USER_INPUT, "帮我看看")
        assertEquals(listOf("b1" to BlockKind.USER_INPUT), store.shown())

        store.live(LiveEvent.Commit(dropBlockIds = listOf("b1"), message = msg("u2", "user", "帮我看看"), overwrite = false))
        assertEquals(emptyList<Pair<String, BlockKind>>(), store.shown())
        assertEquals(listOf("m1", "u2"), store.messages.map { it.id })
    }

    @Test
    fun `手机上发的那句 占位还在时用户输入块不再出第二条 落盘后占位换成正式的`() {
        val store = opened()
        store.send("帮我看看")
        store.markSendResult("帮我看看", ok = true)
        store.block("b1", BlockKind.USER_INPUT, "帮我看看")

        assertEquals(emptyList<Pair<String, BlockKind>>(), store.shown())
        assertEquals(1, store.messages.count { it.role == "user" && it.sendState != null })

        store.live(LiveEvent.Commit(dropBlockIds = listOf("b1"), message = msg("u2", "user", "帮我看看"), overwrite = false))
        assertEquals(emptyList<Pair<String, BlockKind>>(), store.shown())
        assertEquals(listOf("m1", "u2"), store.messages.map { it.id })
        assertEquals(null, store.messages.last().sendState)
    }

    @Test
    fun `一个占位只挡一句 别的话照常上屏`() {
        val store = opened()
        store.send("好")
        store.block("b1", BlockKind.USER_INPUT, "好")
        store.block("b2", BlockKind.USER_INPUT, "好")
        store.block("b3", BlockKind.USER_INPUT, "Mac 上敲的")

        assertEquals(listOf("b2" to BlockKind.USER_INPUT, "b3" to BlockKind.USER_INPUT), store.shown())
    }

    @Test
    fun `早先说过同样的话 不挡这次 Mac 上敲的`() {
        val store = opened()
        store.onEvent(BridgeEvent.ChatAppended("tA", msg("u1", "user", "好")))
        store.block("b1", BlockKind.USER_INPUT, "好")
        assertEquals(listOf("b1" to BlockKind.USER_INPUT), store.shown())
    }

    @Test
    fun `进行中的块按开始的先后上屏`() {
        val store = opened()
        store.block("b1", BlockKind.USER_INPUT, "问一句")
        store.block("b2", BlockKind.THINKING, "")
        store.block("b3", BlockKind.TEXT, "答")
        assertEquals(
            listOf("b1" to BlockKind.USER_INPUT, "b2" to BlockKind.THINKING, "b3" to BlockKind.TEXT),
            store.shown(),
        )
    }
}
