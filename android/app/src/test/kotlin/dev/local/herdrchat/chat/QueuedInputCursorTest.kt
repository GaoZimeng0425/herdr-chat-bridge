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

    /** bridge 标了排队的用户输入块（回复进行中说的）。 */
    private fun queuedInput(id: String) = LiveEvent.Started(id, BlockKind.USER_INPUT, toolName = "", summary = "", queued = true)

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
        store.live(queuedInput("p1"), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.LiveText("b1"), store.cursor())
    }

    @Test
    fun `这一轮的正文已落盘 还在跑别的时你插了一句 光标贴在落盘的正文后面`() {
        val store = opened(msg("u1", "user", "问"))
        store.live(started("b1", BlockKind.TEXT), LiveEvent.Delta("b1", "先说一段"))
        store.live(LiveEvent.Commit(dropBlockIds = listOf("b1"), message = msg("a1", "assistant", "先说一段"), overwrite = false))
        store.live(queuedInput("p1"), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.Message(displayBlocks(store.messages).last().key), store.cursor())
    }

    @Test
    fun `空闲时说的一句不算排队 光标单独一行等回复`() {
        val store = opened(msg("u1", "user", "问"), msg("a1", "assistant", "答"))
        store.live(started("p1", BlockKind.USER_INPUT), LiveEvent.Delta("p1", "新问题"))

        assertEquals(CursorAt.Alone, store.cursor())
    }

    @Test
    fun `重新打开会话 重放里 bridge 标了排队的那句 光标贴在这一轮落盘的正文后面`() {
        // 快照把 replying 清掉了；重放的第一块就是排队那句（这一轮的正文已落盘），只能靠 bridge 的标记认出它
        val store = opened(msg("u1", "user", "问"), msg("a1", "assistant", "先说一段"))
        store.live(queuedInput("p1"), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.Message(displayBlocks(store.messages).last().key), store.cursor())
    }

    @Test
    fun `这一轮的正文块开了还没出字时你插了一句 不把光标画到那句下面`() {
        val store = opened(msg("u1", "user", "问"))
        store.live(started("b1", BlockKind.TEXT))
        store.live(queuedInput("p1"), LiveEvent.Delta("p1", "插一句"))

        assertEquals(CursorAt.None, store.cursor())
    }

    @Test
    fun `手机上在回复进行中发的那句 占位标排队 光标仍贴在这一轮的正文后面`() {
        val store = opened(msg("u1", "user", "问"))
        store.live(started("b1", BlockKind.TEXT), LiveEvent.Delta("b1", "先说一段"))
        store.live(LiveEvent.Commit(dropBlockIds = listOf("b1"), message = msg("a1", "assistant", "先说一段"), overwrite = false))
        store.send("插一句")

        assertEquals(true, store.messages.last().queued)
        assertEquals(CursorAt.Message(displayBlocks(store.messages).first { it is DisplayBlock.Rich }.key), store.cursor())
    }

    @Test
    fun `空闲时手机发的那句不算排队`() {
        val store = opened(msg("u1", "user", "问"), msg("a1", "assistant", "答"))
        store.send("新问题")

        assertEquals(false, store.messages.last().queued)
    }
}
