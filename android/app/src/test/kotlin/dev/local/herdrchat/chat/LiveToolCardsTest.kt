package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ProjectedLiveBlock
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 工具卡片（mods-live-channel 06）：工具一开始就出卡（名称 + 一句话说明），挂在正式消息后面一起分组——同一次回复里
 * 连续的工具调用照「跨消息合成一簇」规则与已落盘的并成一组；落盘后被正式的那张取代、回填结果。
 * 从 ChatStore 这一头喂投影层的事件（整串 / 进行中整段重设 / 历史追加 / 按编号改），看 [displayBlocks] 吃进
 * [liveToolMessage] 之后的分组。
 */
class LiveToolCardsTest {

    private fun msg(id: String, role: String, vararg parts: Part) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = parts.toList())

    private fun tool(id: String, name: String, summary: String, ok: Boolean? = null) =
        Part.Tool(toolUseId = id, name = name, summary = summary, result = ok?.let { ToolResult(ok = it, preview = "") })

    private fun toolBlock(id: String, name: String, summary: String) =
        ProjectedLiveBlock(id = id, kind = LiveBlockKind.TOOL, toolName = name, summary = summary)

    /** 进行中整段重设：这一轮还在进行，进行中区域换成 [blocks]。 */
    private fun ChatStore.live(vararg blocks: ProjectedLiveBlock) =
        onEvent(BridgeEvent.ProjectedLiveReset("tA", blocks.toList(), ProjectedCursor(replying = true)))

    private fun opened(vararg messages: ChatMessage): ChatStore = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ProjectedList(terminal = "tA", entries = messages.toList()))
    }

    private fun ChatStore.blocks() = displayBlocks(messages + listOfNotNull(liveToolMessage(liveBlocks)))

    /** 最后一组工具：(名称, 说明, 是否进行中, 结果)。 */
    private fun ChatStore.lastTools() = (blocks().last() as DisplayBlock.Tools).tools
        .map { listOf(it.name, it.summary, isLiveTool(it), it.result?.ok) }

    @Test
    fun `工具块开始时就带着名称与说明`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(toolBlock("b1", "Bash", "等两秒再打招呼"))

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
        store.live(toolBlock("b1", "Read", "hosts"))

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
        store.live(toolBlock("b1", "Read", "hosts"))

        assertEquals(listOf(listOf("Read", "hosts", true, null)), store.lastTools())
        assertEquals(3, store.blocks().size)
    }

    @Test
    fun `落盘后换成正式的那张 不出两张 结果回填成失败`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(toolBlock("b1", "Bash", "ls /nope"))
        // 落盘：历史追加正式的那张、整段重设撤掉进行中的卡
        store.onEvent(BridgeEvent.ProjectedAppended("tA", msg("s1", "assistant", tool("repl_1", "Bash", "ls /nope"))))
        store.live()
        assertNull(liveToolMessage(store.liveBlocks))
        assertEquals(listOf(listOf("Bash", "ls /nope", false, null)), store.lastTools())

        store.onEvent(BridgeEvent.ProjectedUpdated("tA", msg("s1", "assistant", tool("repl_1", "Bash", "ls /nope", ok = false))))
        assertEquals(listOf(listOf("Bash", "ls /nope", false, false)), store.lastTools())
    }

    @Test
    fun `几张进行中的工具卡按给的先后 别的块不混进来`() {
        val store = opened(msg("m1", "user", Part.Text("跑一下")))
        store.live(
            toolBlock("b1", "Bash", "一"),
            ProjectedLiveBlock(id = "b2", kind = LiveBlockKind.THINKING),
            toolBlock("b3", "Grep", "二"),
        )
        val message = liveToolMessage(store.liveBlocks)
        assertEquals(listOf("一", "二"), message?.parts?.map { (it as Part.Tool).summary })
        assertTrue(message!!.parts.all { isLiveTool(it as Part.Tool) })
    }
}
