package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 实时内容的归约（mods-live-channel 03）：进行中的块挂在列表末尾，不参与消息列表的按编号合并；
 * 落盘后先撤块、再按既有规则并入正式消息。从 ChatStore 这一头喂事件、看 [ChatStore.messages]
 * 与 [ChatStore.liveBlocks]。
 */
class ChatStoreLiveEventsTest {

    private fun msg(id: String, role: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = listOf(Part.Text(text)))

    private fun snapshot(vararg messages: ChatMessage) =
        BridgeEvent.ChatSnapshot(terminal = "tA", messages = messages.toList())

    private fun started(id: String, kind: BlockKind = BlockKind.TEXT) =
        LiveEvent.Started(blockId = id, kind = kind, toolName = "", summary = "")

    private fun commit(drop: List<String>, message: ChatMessage, update: Boolean = false) =
        LiveEvent.Commit(dropBlockIds = drop, message = message, overwrite = update)

    /** 往 tA 的会话流上依次喂实时事件。 */
    private fun ChatStore.live(vararg events: LiveEvent) {
        for (event in events) onEvent(BridgeEvent.ChatLive("tA", event))
    }

    private fun openedStoreWith(vararg messages: ChatMessage): ChatStore =
        ChatStore().also {
            it.open("tA")
            it.onEvent(snapshot(*messages))
        }

    private val half = LiveBlock("b1", BlockKind.TEXT, "半截")

    // mods-live-channel 05：服务端的用户正文剥过首尾空白；手机发的那句末尾带空格时，占位照样被正式消息换掉
    @Test
    fun `手机发的那句末尾带空格 落盘的正式消息照样换掉占位 不出两条`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.send("看一下 ")
        store.live(started("b1", BlockKind.USER_INPUT), LiveEvent.Delta("b1", "看一下"))
        assertEquals(emptyList<LiveBlock>(), shownLiveBlocks(store.liveBlocks, store.messages))

        store.live(commit(listOf("b1"), msg("u2", "user", "看一下")))

        assertEquals(listOf("m1", "u2"), store.messages.map { it.id })
        assertEquals(null, store.messages.last().sendState)
    }

    @Test
    fun `started 与 delta 进进行中区域 消息列表不动`() {
        val store = openedStoreWith(msg("m1", "user", "问"))

        store.live(started("b1"), LiveEvent.Delta("b1", "你好"), LiveEvent.Delta("b1", "，世界"))

        assertEquals(listOf("m1"), store.messages.map { it.id })
        assertEquals(listOf(LiveBlock("b1", BlockKind.TEXT, "你好，世界")), store.liveBlocks)
    }

    // 先撤后并在同一次 onEvent 里完成——这里只能看到终态：块没了、消息在、别的块不受牵连
    @Test
    fun `commit 撤掉它取代的块 再把正式消息并进列表`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.live(started("b1"), LiveEvent.Delta("b1", "你好"))

        store.live(commit(listOf("b1"), msg("m2", "assistant", "你好")))

        assertEquals(listOf("m1", "m2"), store.messages.map { it.id })
        assertTrue(store.liveBlocks.isEmpty())
    }

    @Test
    fun `delta 只追加到它点名的那一块`() {
        val store = openedStoreWith()
        store.live(started("bt", BlockKind.THINKING), started("bx"))

        store.live(LiveEvent.Delta("bx", "答"))

        assertEquals(
            listOf(LiveBlock("bt", BlockKind.THINKING, ""), LiveBlock("bx", BlockKind.TEXT, "答")),
            store.liveBlocks,
        )
    }

    @Test
    fun `一次 commit 撤掉多个块 没点名的块留着`() {
        val store = openedStoreWith()
        store.live(started("b1"), started("b2"), started("b3"))

        store.live(commit(listOf("b1", "b3"), msg("m2", "assistant", "答")))

        assertEquals(listOf("b2"), store.liveBlocks.map { it.id })
    }

    @Test
    fun `同一条消息分两行落盘 思考行先追加 正文行再整条覆盖`() {
        val store = openedStoreWith()
        store.live(started("bt", BlockKind.THINKING), LiveEvent.Delta("bt", "想一想"), started("bx"), LiveEvent.Delta("bx", "答"))
        val thought = msg("m2", "assistant", "").copy(parts = listOf(Part.Reasoning("想一想")))

        store.live(commit(listOf("bt"), thought))

        assertEquals(listOf("bx"), store.liveBlocks.map { it.id })
        assertEquals(listOf("m2"), store.messages.map { it.id })

        store.live(commit(listOf("bx"), thought.copy(parts = thought.parts + Part.Text("答")), update = true))

        assertTrue(store.liveBlocks.isEmpty())
        assertEquals(listOf("m2"), store.messages.map { it.id })
        assertEquals(listOf(Part.Reasoning("想一想"), Part.Text("答")), store.messages.single().parts)
    }

    @Test
    fun `drop 撤掉点名的块 消息列表不动`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.live(started("b1"), started("b2"))

        store.live(LiveEvent.Drop(listOf("b2")), LiveEvent.Drop(listOf("不认识的块")))

        assertEquals(listOf("b1"), store.liveBlocks.map { it.id })
        assertEquals(listOf("m1"), store.messages.map { it.id })
    }

    @Test
    fun `别的终端的实时事件不落地`() {
        val store = openedStoreWith(msg("m1", "user", "问"))

        store.onEvent(BridgeEvent.ChatLive("tB", started("b1")))
        store.onEvent(BridgeEvent.ChatLive("tB", commit(emptyList(), msg("m9", "assistant", "别处"))))

        assertTrue(store.liveBlocks.isEmpty())
        assertEquals(listOf("m1"), store.messages.map { it.id })
    }

    @Test
    fun `重连后的快照整体替换 清空进行中区域 靠重放恢复 不重复不缺口`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        // m2 刚落盘（会话文件还没写出这一行），b1 还在往外流
        store.live(commit(emptyList(), msg("m2", "assistant", "第一段")), started("b1"), LiveEvent.Delta("b1", "半截"))
        assertEquals(listOf(half), store.liveBlocks)

        // 重连：文件晚写，快照里只有 m1；旧的在途内容不能留到重放之后
        store.onEvent(snapshot(msg("m1", "user", "问")))
        assertEquals(listOf("m1"), store.messages.map { it.id })
        assertTrue(store.liveBlocks.isEmpty())

        // 重放 = 快照里没有的已完成消息，再是每个进行中的块（started + 带全文的 delta）
        store.live(commit(emptyList(), msg("m2", "assistant", "第一段")), started("b1"), LiveEvent.Delta("b1", "半截"))
        assertEquals(listOf("m1", "m2"), store.messages.map { it.id })
        assertEquals(listOf(half), store.liveBlocks)

        // 之后接着出增量
        store.live(LiveEvent.Delta("b1", "续"))
        assertEquals(listOf(LiveBlock("b1", BlockKind.TEXT, "半截续")), store.liveBlocks)
    }

    @Test
    fun `加载更早与进行中区域互不影响`() {
        val store = ChatStore().also { it.open("tA") }
        store.onEvent(BridgeEvent.ChatSnapshot("tA", listOf(msg("m1", "user", "1")), more = true, before = "c-1"))
        store.live(started("b1"), LiveEvent.Delta("b1", "半截"))

        store.onEvent(BridgeEvent.HistoryPage("tA", listOf(msg("m0", "user", "0")), more = true, before = "c-0"))
        assertEquals(listOf("m0", "m1"), store.messages.map { it.id })
        assertEquals(listOf(half), store.liveBlocks)

        // 反过来：来了新片段，翻页状态原样
        store.live(LiveEvent.Delta("b1", "续"))
        assertEquals(listOf("m0", "m1"), store.messages.map { it.id })
        assertEquals(listOf(LiveBlock("b1", BlockKind.TEXT, "半截续")), store.liveBlocks)
        assertTrue(store.moreHistory)
        assertEquals("c-0", store.historyCursor())
    }

    @Test
    fun `reset 清空进行中区域`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.live(started("b1"), LiveEvent.Delta("b1", "半截"))

        store.onEvent(BridgeEvent.ChatReset("tA"))

        assertTrue(store.liveBlocks.isEmpty())
    }

    @Test
    fun `切换会话清掉上一条会话的进行中区域`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.live(started("b1"), LiveEvent.Delta("b1", "半截"))

        store.open("tB")

        assertTrue(store.liveBlocks.isEmpty())
    }

    @Test
    fun `一轮结束由 drop 撤块 turn_done 与 mods_state 本身不动消息列表和进行中区域`() {
        val store = openedStoreWith(msg("m1", "user", "问"))
        store.live(started("b1"), LiveEvent.Delta("b1", "半截"))

        // bridge 的顺序：先 drop 这一轮全部的块，再 turn_done；报到的变化独立推
        store.live(LiveEvent.ModsState(connected = false))
        assertEquals(listOf(half), store.liveBlocks)
        store.live(LiveEvent.Drop(listOf("b1")), LiveEvent.TurnDone, LiveEvent.ModsState(connected = true))

        assertTrue(store.liveBlocks.isEmpty())
        assertEquals(listOf("m1"), store.messages.map { it.id })
    }
}
