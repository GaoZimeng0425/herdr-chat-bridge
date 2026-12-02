package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 回复进行中你又说了一句（排队，GLOSSARY「排队」）：Claude 还在写这一轮，那句要等这一轮结束才轮到。
 * 光标不能跑到排队那句下面（2026-12-02 用户报：Mac 上回复中发的话，手机上光标出现在它下面、看着像顺序反了）。
 * 从 ChatStore 喂实时事件，按会话页同样的装配算光标落点。
 */
class QueuedInputCursorTest {

    private fun msg(id: String, role: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = listOf(Part.Text(text)))

    private fun started(id: String, kind: BlockKind) = LiveEvent.Started(blockId = id, kind = kind, toolName = "", summary = "")

    private fun ChatStore.live(vararg events: LiveEvent) {
        for (event in events) onEvent(BridgeEvent.ChatLive("tA", event))
    }

    private fun opened(vararg messages: ChatMessage) = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = messages.toList()))
    }

    private fun ChatStore.cursor(): CursorAt =
        cursorPlacement(replying, displayBlocks(messages), shownLiveBlocks(liveBlocks, messages))

    @Test
    fun `Claude 正在写正文时你插了一句 光标仍贴在正文后面`() {
        val store = opened(msg("u1", "user", "问"))
        store.live(started("b1", BlockKind.TEXT), LiveEvent.Delta("b1", "正在说"))
        store.live(started("p1", BlockKind.USER_INPUT), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.LiveText("b1"), store.cursor())
    }

    @Test
    fun `这一轮的正文已落盘 还在跑别的时你插了一句 光标贴在落盘的正文后面`() {
        val store = opened(msg("u1", "user", "问"))
        store.live(started("b1", BlockKind.TEXT), LiveEvent.Delta("b1", "先说一段"))
        store.live(LiveEvent.Commit(dropBlockIds = listOf("b1"), message = msg("a1", "assistant", "先说一段"), overwrite = false))
        store.live(started("p1", BlockKind.USER_INPUT), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.Message(displayBlocks(store.messages).last().key), store.cursor())
    }

    @Test
    fun `空闲时说的一句不算排队 光标单独一行等回复`() {
        val store = opened(msg("u1", "user", "问"), msg("a1", "assistant", "答"))
        store.live(started("p1", BlockKind.USER_INPUT), LiveEvent.Delta("p1", "新问题"))

        assertEquals(CursorAt.Alone, store.cursor())
    }
}
