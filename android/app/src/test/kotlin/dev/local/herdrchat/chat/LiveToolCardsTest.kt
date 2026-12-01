package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 工具卡片（mods-live-channel 06）：工具一开始就出卡（名称 + 一句话说明），挂在正式消息后面一起分组——同一次回复里
 * 连续的工具调用照「跨消息合成一簇」规则与已落盘的并成一组；落盘后被正式的那张取代、回填结果。
 * 从 ChatStore 这一头喂事件，看 [displayBlocks] 吃进 [liveToolMessage] 之后的分组。
 */
class LiveToolCardsTest {

    private fun msg(id: String, role: String, vararg parts: Part) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = parts.toList())

    private fun tool(id: String, name: String, summary: String, ok: Boolean? = null) =
        Part.Tool(toolUseId = id, name = name, summary = summary, result = ok?.let { ToolResult(ok = it, preview = "") })

    private fun ChatStore.live(vararg events: LiveEvent) {
        for (event in events) onEvent(BridgeEvent.ChatLive("tA", event))
    }

    private fun opened(vararg messages: ChatMessage): ChatStore = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = messages.toList()))
    }

    private fun ChatStore.blocks() = displayBlocks(messages + listOfNotNull(liveToolMessage(liveBlocks)))

    /** 最后一组工具：(名称, 说明, 是否进行中, 结果)。 */
    private fun ChatStore.lastTools() = (blocks().last() as DisplayBlock.Tools).tools
        .map { listOf(it.name, it.summary, isLiveTool(it), it.result?.ok) }

    @Test
    fun `工具块开始时就带着名称与说明`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(LiveEvent.Started("b1", BlockKind.TOOL, toolName = "Bash", summary = "等两秒再打招呼"))

        assertEquals(listOf(listOf("Bash", "等两秒再打招呼", true, null)), store.lastTools())
        // 工具卡不走「进行中的块」那一路（不另画一行），只在分组里出现一次
        assertEquals(emptyList<LiveBlock>(), shownLiveBlocks(store.liveBlocks, store.messages))
    }

    @Test
    fun `进行中的工具卡与前面已落盘的工具并成一组`() {
        val store = opened(
            msg("m1", "user", Part.Text("跑一下")),
            msg("s1", "assistant", tool("repl_1", "Bash", "编译", ok = true)),
        )
        store.live(LiveEvent.Started("b1", BlockKind.TOOL, toolName = "Read", summary = "hosts"))

        assertEquals(
            listOf(listOf("Bash", "编译", false, true), listOf("Read", "hosts", true, null)),
            store.lastTools(),
        )
        assertEquals(2, store.blocks().size)
    }

    @Test
    fun `中间隔着正文就另起一组`() {
        val store = opened(
            msg("s1", "assistant", tool("repl_1", "Bash", "编译", ok = true)),
            msg("a2", "assistant", Part.Text("编译过了，再看看配置")),
        )
        store.live(LiveEvent.Started("b1", BlockKind.TOOL, toolName = "Read", summary = "hosts"))

        assertEquals(listOf(listOf("Read", "hosts", true, null)), store.lastTools())
        assertEquals(3, store.blocks().size)
    }

    @Test
    fun `落盘后换成正式的那张 不出两张 结果回填成失败`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(
            LiveEvent.Started("b1", BlockKind.TOOL, toolName = "Bash", summary = "ls /nope"),
            LiveEvent.Commit(listOf("b1"), msg("s1", "assistant", tool("repl_1", "Bash", "ls /nope")), overwrite = false),
        )
        assertNull(liveToolMessage(store.liveBlocks))
        assertEquals(listOf(listOf("Bash", "ls /nope", false, null)), store.lastTools())

        store.live(LiveEvent.Commit(emptyList(), msg("s1", "assistant", tool("repl_1", "Bash", "ls /nope", ok = false)), overwrite = true))
        assertEquals(listOf(listOf("Bash", "ls /nope", false, false)), store.lastTools())
    }

    @Test
    fun `几张进行中的工具卡按开始的先后 别的块不混进来`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(
            LiveEvent.Started("b1", BlockKind.TOOL, toolName = "Bash", summary = "一"),
            LiveEvent.Started("b2", BlockKind.THINKING, toolName = "", summary = ""),
            LiveEvent.Started("b3", BlockKind.TOOL, toolName = "Grep", summary = "二"),
        )
        val message = liveToolMessage(store.liveBlocks)
        assertEquals(listOf("一", "二"), message?.parts?.map { (it as Part.Tool).summary })
        assertTrue(message!!.parts.all { isLiveTool(it as Part.Tool) })
    }
}
