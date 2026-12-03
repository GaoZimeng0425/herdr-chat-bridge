package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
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

    // —— 统一「等待回复…」判定（showWaitingReply）——
    //
    // 「优先光标」（用户 2026-12-02 定）：打字光标（07 票）是「Claude 在回复」的主表达，光标在画时等待行一律不出现。
    // 所以分两个世界测：装了 Mods 的会话（有光标、以 replying 为准）和没装 Mods 的会话（光标永远不亮、按会话状态推断）。

    private fun waiting(
        working: Boolean = false,
        replying: Boolean = false,
        cursorShown: Boolean = false,
        hasPendingPrompt: Boolean = false,
        messages: List<UiMessage> = emptyList(),
        liveBlocks: List<LiveBlock> = emptyList(),
        modsConnected: Boolean? = false,
    ): Boolean {
        val withLiveTools = messages + listOfNotNull(liveToolMessage(liveBlocks))
        val blocks = displayBlocks(withLiveTools)
        return showWaitingReply(working, replying, cursorShown, hasPendingPrompt, blocks, liveBlocks, modsConnected)
    }

    /** 没装 Mods 的会话：没有 replying 信号、光标不亮，等待行是唯一的等待表达（按会话状态 working 推断）。 */
    private fun noMods(
        working: Boolean = false,
        hasPendingPrompt: Boolean = false,
        messages: List<UiMessage> = emptyList(),
        liveBlocks: List<LiveBlock> = emptyList(),
    ) = waiting(working = working, hasPendingPrompt = hasPendingPrompt, messages = messages, liveBlocks = liveBlocks, modsConnected = false)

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
    fun `没装 Mods 的会话 光标不亮 发送在途与工作空档由等待行兜底`() {
        // 空闲且末条是用户的话 / AI 回复：不显示
        assertFalse(noMods(working = false, messages = listOf(uiAi("a1", "好了"))))
        assertFalse(noMods(working = false, messages = listOf(uiUser("u1", "早先的一句"))))
        // 发送中（Sending）：立刻显示，哪怕会话状态还没翻成 working（刚点发送那一两秒的空档）
        assertTrue(noMods(working = false, messages = listOf(uiUser("local:1", "你好", SendState.Sending))))
        // 没装 Mods 不会有回声：已发出（Sent）后回到 idle 就不挂了，不能永久显示
        assertFalse(noMods(working = false, messages = listOf(uiUser("local:1", "你好", SendState.Sent))))
        // 发送失败：不显示等待（气泡自有红字重试）
        assertFalse(noMods(working = true, messages = listOf(uiUser("local:1", "你好", SendState.Failed))))
        // working 且末项是你的话 / 工具全部落盘：显示等待，消除空档
        assertTrue(noMods(working = true, messages = listOf(uiUser("u1", "你好"))))
        assertTrue(noMods(working = true, messages = listOf(doneTool)))
        // 思考中 / 工具执行中 / 已出字的正文 / 刚落盘的 AI 正文：自带表达，等待行让位
        assertFalse(noMods(working = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.THINKING, ""))))
        assertFalse(noMods(working = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.TOOL, "", "Read", "a.kt"))))
        assertFalse(noMods(working = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.TEXT, "好"))))
        assertFalse(noMods(working = true, messages = listOf(uiAi("a2", "已落盘的正文"))))
        // 挂起确认卡时在等用户，不显示等待回复
        assertFalse(noMods(working = true, hasPendingPrompt = true, messages = listOf(uiUser("u1", "你好"))))
    }

    @Test
    fun `装了 Mods 的会话 光标在画时等待行一律让位`() {
        // Claude 还没出字：光标单独一行在画（07 票）——不叠一行「等待回复…」
        assertFalse(waiting(working = true, replying = true, cursorShown = true, modsConnected = true, messages = listOf(uiUser("u1", "你好"))))
        // 发送在途 / 等回声 / Mac 上刚敲的话：光标亮着也让位
        assertFalse(waiting(working = false, replying = true, cursorShown = true, modsConnected = true, messages = listOf(uiUser("local:1", "你好", SendState.Sending))))
        assertFalse(waiting(working = false, replying = true, cursorShown = true, modsConnected = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.USER_INPUT, "Mac 敲的"))))
        // 正文出来了：光标贴在最后一个字后面
        assertFalse(waiting(working = true, replying = true, cursorShown = true, modsConnected = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.TEXT, "好"))))
    }

    @Test
    fun `装了 Mods 的会话 光标没在画时以 Mods 的 replying 为准 不看会话状态`() {
        // 一轮结束 / 被打断：replying=false，光标灭了——即使会话状态还是 working（后台任务没跑完），也不再挂等待行
        assertFalse(waiting(working = true, replying = false, cursorShown = false, modsConnected = true, messages = listOf(uiUser("u1", "你好"))))
        assertFalse(waiting(working = true, replying = false, cursorShown = false, modsConnected = true, messages = listOf(doneTool)))
        // 工具正在跑：光标不画（工具卡自带微光），replying=true，但等待行照样让位
        assertFalse(waiting(working = true, replying = true, cursorShown = false, modsConnected = true, liveBlocks = listOf(LiveBlock("b1", BlockKind.TOOL, "", "Read", "a.kt"))))
        // 发送在途 / 等回声：不看 replying，立刻显示（回声还没来、光标也还没亮的空档）
        assertTrue(waiting(working = false, replying = false, cursorShown = false, modsConnected = true, messages = listOf(uiUser("local:1", "你好", SendState.Sending))))
        assertTrue(waiting(working = false, replying = false, cursorShown = false, modsConnected = true, messages = listOf(uiUser("local:1", "你好", SendState.Sent))))
    }

    @Test
    fun `新消息模型下你说的话的占位排在最后 旧路照开始的先后`() {
        val live = listOf(
            LiveBlock("b1", BlockKind.USER_INPUT, "跑完告诉我", waiting = true),
            LiveBlock("b2", BlockKind.THINKING, ""),
            LiveBlock("b3", BlockKind.TEXT, "在跑"),
        )
        val projected = splitPlaceholders(live, projected = true)
        assertEquals(listOf("b2", "b3"), projected.reply.map { it.id })
        assertEquals(listOf("b1"), projected.placeholders.map { it.id })
        val legacy = splitPlaceholders(live, projected = false)
        assertEquals(listOf("b1", "b2", "b3"), legacy.reply.map { it.id })
        assertEquals(emptyList<LiveBlock>(), legacy.placeholders)
    }
}
