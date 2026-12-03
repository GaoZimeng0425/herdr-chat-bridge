package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ProjectedLiveBlock
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 进行中的块哪些上屏（mods-live-channel 05、message-model 05）：思考块按现有折叠样式出「思考中」（本机的思考正文是空的，
 * 空的也出）；你说的话的占位显示为用户消息——但手机上刚发、发送请求还没返回（本地「发送中」占位还在）的那句不再出第二条。
 * 从 ChatStore 这一头喂投影层的事件，看 [shownLiveBlocks]。
 */
class LiveBlocksShownTest {

    private fun msg(id: String, role: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = role, parts = listOf(Part.Text(text)))

    private fun block(id: String, kind: LiveBlockKind, text: String = "") = ProjectedLiveBlock(id = id, kind = kind, text = text)

    /** 进行中整段重设：这一轮还在进行，进行中区域换成 [blocks]。 */
    private fun ChatStore.live(vararg blocks: ProjectedLiveBlock) =
        onEvent(BridgeEvent.ProjectedLiveReset("tA", blocks.toList(), ProjectedCursor(replying = true)))

    private fun opened(): ChatStore = ChatStore().also {
        it.open("tA")
        it.onEvent(BridgeEvent.ProjectedList(terminal = "tA", entries = listOf(msg("m1", "user", "问"))))
    }

    private fun ChatStore.shown() = shownLiveBlocks(liveBlocks, messages).map { it.id to it.kind }

    @Test
    fun `思考块逐段变长 空的也上屏`() {
        val store = opened()
        store.live(block("b1", LiveBlockKind.THINKING))
        assertEquals(listOf("b1" to LiveBlockKind.THINKING), store.shown())

        store.onEvent(BridgeEvent.ProjectedLiveDelta("tA", "b1", "先想"))
        store.onEvent(BridgeEvent.ProjectedLiveDelta("tA", "b1", "一想"))
        assertEquals("先想一想", shownLiveBlocks(store.liveBlocks, store.messages).single().text)
    }

    @Test
    fun `还没出字的正文块与空的占位不占位`() {
        val store = opened()
        store.live(block("b1", LiveBlockKind.USER_INPUT, " "), block("b2", LiveBlockKind.TEXT))
        assertEquals(emptyList<Pair<String, LiveBlockKind>>(), store.shown())
    }

    @Test
    fun `你说的话的占位上屏 落盘后由整段重设撤掉 不出两条`() {
        val store = opened()
        store.live(block("b1", LiveBlockKind.USER_INPUT, "帮我看看"))
        assertEquals(listOf("b1" to LiveBlockKind.USER_INPUT), store.shown())

        store.onEvent(BridgeEvent.ProjectedAppended("tA", msg("u2", "user", "帮我看看")))
        store.live()
        assertEquals(emptyList<Pair<String, LiveBlockKind>>(), store.shown())
        assertEquals(listOf("m1", "u2"), store.messages.map { it.id })
    }

    @Test
    fun `手机上发的那句 请求返回前投影层同文的占位不出第二条 返回后照投影层的画`() {
        val store = opened()
        store.send("帮我看看")
        store.live(block("b1", LiveBlockKind.USER_INPUT, "帮我看看"))
        assertEquals(emptyList<Pair<String, LiveBlockKind>>(), store.shown())
        assertEquals(1, store.messages.count { it.role == "user" && it.sendState != null })

        store.markSendResult("帮我看看", ok = true)
        assertEquals(listOf("b1" to LiveBlockKind.USER_INPUT), store.shown())
        assertEquals(0, store.messages.count { it.sendState != null })
    }

    @Test
    fun `发送失败留着的那句不挡投影层同文的占位`() {
        val store = opened()
        store.send("帮我看看")
        store.markSendResult("帮我看看", ok = false)
        store.live(block("b1", LiveBlockKind.USER_INPUT, "帮我看看"))
        assertEquals(listOf("b1" to LiveBlockKind.USER_INPUT), store.shown())
    }

    @Test
    fun `一个本地占位只挡一句 别的话照常上屏`() {
        val store = opened()
        store.send("好")
        store.live(
            block("b1", LiveBlockKind.USER_INPUT, "好"),
            block("b2", LiveBlockKind.USER_INPUT, "好"),
            block("b3", LiveBlockKind.USER_INPUT, "Mac 上敲的"),
        )
        assertEquals(listOf("b2" to LiveBlockKind.USER_INPUT, "b3" to LiveBlockKind.USER_INPUT), store.shown())
    }

    @Test
    fun `早先说过同样的话 不挡这次的占位`() {
        val store = opened()
        store.onEvent(BridgeEvent.ProjectedAppended("tA", msg("u1", "user", "好")))
        store.live(block("b1", LiveBlockKind.USER_INPUT, "好"))
        assertEquals(listOf("b1" to LiveBlockKind.USER_INPUT), store.shown())
    }

    @Test
    fun `进行中的块按投影层给的先后上屏 你说的话的占位画在最后`() {
        val store = opened()
        store.live(
            block("b1", LiveBlockKind.USER_INPUT, "跑完告诉我").copy(waiting = true),
            block("b2", LiveBlockKind.THINKING),
            block("b3", LiveBlockKind.TEXT, "在跑"),
        )
        val shown = shownLiveBlocks(store.liveBlocks, store.messages)
        assertEquals(listOf("b1", "b2", "b3"), shown.map { it.id })
        val split = splitPlaceholders(shown)
        assertEquals(listOf("b2", "b3"), split.reply.map { it.id })
        assertEquals(listOf("b1"), split.placeholders.map { it.id })
    }

    // —— 统一「等待回复…」判定（showWaitingReply）——
    //
    // 「优先光标」（用户 2026-12-02 定）：打字光标（07 票）是「Claude 在回复」的主表达，光标在画时等待行一律不出现；
    // 光标没在画时「还在不在回复」以投影层给的 replying 为准，不看会话状态。

    private fun waiting(
        replying: Boolean = false,
        cursorShown: Boolean = false,
        hasPendingPrompt: Boolean = false,
        messages: List<UiMessage> = emptyList(),
        liveBlocks: List<LiveBlock> = emptyList(),
    ): Boolean {
        val withLiveTools = messages + listOfNotNull(liveToolMessage(liveBlocks))
        val blocks = displayBlocks(withLiveTools)
        return showWaitingReply(replying, cursorShown, hasPendingPrompt, blocks, liveBlocks)
    }

    private fun uiUser(id: String, text: String, sendState: SendState? = null) =
        UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(text)), sendState = sendState)

    private fun uiAi(id: String, text: String) =
        UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Text(text)))

    private val doneTool = UiMessage(
        id = "t1",
        role = "assistant",
        ts = "",
        parts = listOf(Part.Tool("call1", "Bash", "ls", ToolResult(ok = true))),
    )

    @Test
    fun `光标在画时等待行一律让位`() {
        // Claude 还没出字：光标单独一行在画（07 票）——不叠一行「等待回复…」
        assertFalse(waiting(replying = true, cursorShown = true, messages = listOf(uiUser("u1", "你好"))))
        // 发送在途 / 你说的话的占位：光标亮着也让位
        assertFalse(waiting(replying = true, cursorShown = true, messages = listOf(uiUser("local:1", "你好", SendState.Sending))))
        assertFalse(waiting(replying = true, cursorShown = true, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.USER_INPUT, "说的话"))))
        // 正文出来了：光标贴在最后一个字后面
        assertFalse(waiting(replying = true, cursorShown = true, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TEXT, "好"))))
    }

    @Test
    fun `光标没在画时以 replying 为准`() {
        // 一轮结束 / 被打断：replying=false——不挂等待行（不看会话状态）
        assertFalse(waiting(replying = false, messages = listOf(uiUser("u1", "你好"))))
        assertFalse(waiting(replying = false, messages = listOf(doneTool)))
        // 还在回复、光标没地方贴：末项是你的话 / 工具全部落盘 → 显示等待
        assertTrue(waiting(replying = true, messages = listOf(uiUser("u1", "你好"))))
        assertTrue(waiting(replying = true, messages = listOf(doneTool)))
        // 末块是刚落盘的 AI 正文：不叠
        assertFalse(waiting(replying = true, messages = listOf(uiAi("a2", "已落盘的正文"))))
    }

    @Test
    fun `发送在途与你说的话的占位 不看 replying 立刻显示 失败不显示`() {
        assertTrue(waiting(replying = false, messages = listOf(uiUser("local:1", "你好", SendState.Sending))))
        assertTrue(waiting(replying = false, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.USER_INPUT, "说的话"))))
        // 发送失败：不显示等待（气泡自有红字重试）
        assertFalse(waiting(replying = true, messages = listOf(uiUser("local:1", "你好", SendState.Failed))))
    }

    @Test
    fun `已有实时反馈或挂起确认时让位`() {
        // 思考中 / 工具执行中 / 已出字的正文：自带表达
        assertFalse(waiting(replying = true, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.THINKING, ""))))
        assertFalse(waiting(replying = true, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TOOL, "", "Read", "a.kt"))))
        assertFalse(waiting(replying = true, liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TEXT, "好"))))
        // 挂起确认卡时在等用户，不显示等待回复
        assertFalse(waiting(replying = true, hasPendingPrompt = true, messages = listOf(uiUser("u1", "你好"))))
    }
}
