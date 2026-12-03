package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ProjectedLiveBlock
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 新消息模型（message-model 02，试验开关打开时）的 ChatStore 归约：整串到达即整体替换、照画，
 * 手机不合并、不去重、不判断语义；本地只在发送请求返回前显示自己刚发的那句。
 */
class ChatStoreProjectedTest {

    private fun user(id: String, text: String) =
        ChatMessage(id = id, terminal = "tA", role = "user", ts = "2026-12-02T09:00:00Z", parts = listOf(Part.Text(text)))

    private fun ai(id: String, vararg parts: Part) =
        ChatMessage(id = id, terminal = "tA", role = "assistant", ts = "2026-12-02T09:00:01Z", parts = parts.toList())

    private fun list(vararg entries: ChatMessage, terminal: String = "tA", more: Boolean = false) =
        BridgeEvent.ProjectedList(terminal = terminal, entries = entries.toList(), more = more)

    private fun ChatStore.shape() = messages.map { m ->
        "${m.role} ${m.id} " + m.parts.joinToString("|") { p ->
            when (p) {
                is Part.Text -> p.text
                is Part.Reasoning -> "[think ${p.text}]"
                is Part.Tool -> "[${p.name}${p.result?.let { r -> if (r.ok) " ok" else " error" } ?: ""}]"
                is Part.Image -> "[img ${p.ref.rowId}]"
            }
        }
    }

    @Test
    fun `整串照条目画 解除转圈 不提示 Mods`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        assertTrue(store.loading)
        store.onEvent(
            list(
                user("u1", "改成圆角"),
                ai("a1", Part.Reasoning("先看看"), Part.Text("好的"), Part.Tool("t1", "Edit", "A.kt", ToolResult(true, ""))),
                user("q1", "顺便换颜色"),
                ai("a2", Part.Text("改好了")),
                more = true,
            ),
        )
        assertEquals(
            listOf("user u1 改成圆角", "assistant a1 [think 先看看]|好的|[Edit ok]", "user q1 顺便换颜色", "assistant a2 改好了"),
            store.shape(),
        )
        assertFalse(store.loading)
        assertFalse(store.openFailed)
        // 有更早的（07）：滑到顶自动翻，往前翻的编号 = 最上面那条
        assertTrue(store.moreHistory)
        assertEquals("u1", store.historyCursor())
        // 新流不带 Mods 状态：不出「没装 Mods」提示
        assertNull(store.modsConnected)
    }

    @Test
    fun `再来一次整串 整体替换 不与旧的合并`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一"), ai("a1", Part.Text("二"))))
        store.onEvent(list(user("u1", "一"), ai("a1", Part.Text("二改")), user("u2", "三")))
        assertEquals(listOf("user u1 一", "assistant a1 二改", "user u2 三"), store.shape())
    }

    @Test
    fun `别的终端的整串不动当前会话`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一")))
        store.onEvent(list(user("x1", "别处"), terminal = "tB"))
        assertEquals(listOf("user u1 一"), store.shape())
    }

    @Test
    fun `新模型下发送成功即撤掉本地那句 失败留着可重试`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一")))
        store.send("二")
        assertEquals(SendState.Sending, store.messages.last().sendState)
        store.markSendResult("二", ok = true)
        assertEquals(listOf("user u1 一"), store.shape())

        store.send("三")
        store.markSendResult("三", ok = false)
        assertEquals(SendState.Failed, store.messages.last().sendState)
    }

    @Test
    fun `旧模型下发送成功仍留着等回声`() {
        val store = ChatStore()
        store.open("tA")
        store.onEvent(BridgeEvent.ChatSnapshot(terminal = "tA", messages = listOf(user("u1", "一"))))
        store.send("二")
        store.markSendResult("二", ok = true)
        assertEquals(SendState.Sent, store.messages.last().sendState)
    }

    @Test
    fun `历史追加一条接在末尾 按编号改一条整条换掉 没有这一条就忽略`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "改成圆角"), ai("a1", Part.Text("我看看"))))
        store.onEvent(BridgeEvent.ProjectedUpdated("tA", ai("a1", Part.Text("我看看"), Part.Tool("t1", "Bash", "找按钮", ToolResult(true, "")))))
        store.onEvent(BridgeEvent.ProjectedAppended("tA", user("q1", "顺便换颜色")))
        store.onEvent(BridgeEvent.ProjectedAppended("tA", ai("a2", Part.Text("好"))))
        store.onEvent(BridgeEvent.ProjectedUpdated("tA", ai("gone", Part.Text("不在列表里"))))
        assertEquals(
            listOf("user u1 改成圆角", "assistant a1 我看看|[Bash ok]", "user q1 顺便换颜色", "assistant a2 好"),
            store.shape(),
        )
    }

    @Test
    fun `追加的编号已在列表里 按改处理不出两条 别的终端不动`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一")))
        store.onEvent(BridgeEvent.ProjectedAppended("tA", user("u1", "一改")))
        store.onEvent(BridgeEvent.ProjectedAppended("tB", user("x1", "别处")))
        assertEquals(listOf("user u1 一改"), store.shape())
    }

    @Test
    fun `自己刚发还没回执的那句留在最底下 追加的条目排在它前面`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一")))
        store.send("二")
        store.onEvent(BridgeEvent.ProjectedAppended("tA", ai("a1", Part.Text("回一"))))
        assertEquals(listOf("user u1 一", "assistant a1 回一", "user local:1 二"), store.shape())
        assertEquals(SendState.Sending, store.messages.last().sendState)
    }

    @Test
    fun `打开即带进行中全文与光标 接字只接对应块 整段重设替换块与光标`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(
            BridgeEvent.ProjectedList(
                terminal = "tA",
                entries = listOf(user("u1", "讲讲")),
                liveBlocks = listOf(ProjectedLiveBlock("b1", LiveEvent.BlockKind.TEXT, text = "说到一半")),
                cursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.LiveBlock("b1")),
            ),
        )
        assertEquals(listOf(LiveBlock("b1", LiveEvent.BlockKind.TEXT, "说到一半")), store.liveBlocks)
        assertTrue(store.replying)
        assertEquals(ProjectedCursor(true, ProjectedCursor.Anchor.LiveBlock("b1")), store.projectedCursor)

        // 进行中接字：对应块追加，找不到编号或别的终端都忽略
        store.onEvent(BridgeEvent.ProjectedLiveDelta("tA", "b1", "，继续"))
        store.onEvent(BridgeEvent.ProjectedLiveDelta("tA", "missing", "跳过"))
        store.onEvent(BridgeEvent.ProjectedLiveDelta("tB", "b1", "别处"))
        assertEquals(listOf(LiveBlock("b1", LiveEvent.BlockKind.TEXT, "说到一半，继续")), store.liveBlocks)

        // 落盘行到达 + 进行中整段重设：进行中的块撤掉，光标移到已落盘条目
        store.onEvent(BridgeEvent.ProjectedAppended("tA", ai("a1", Part.Text("说到一半，继续"))))
        store.onEvent(
            BridgeEvent.ProjectedLiveReset(
                terminal = "tA",
                blocks = emptyList(),
                cursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.Entry("a1")),
            ),
        )
        assertEquals(emptyList<LiveBlock>(), store.liveBlocks)
        assertTrue(store.replying)
        assertEquals(ProjectedCursor(true, ProjectedCursor.Anchor.Entry("a1")), store.projectedCursor)

        // 一轮结束留半截：块留着，replying 与光标熄灭；别的终端不动
        val half = ProjectedLiveBlock("b2", LiveEvent.BlockKind.TEXT, text = "半截")
        store.onEvent(BridgeEvent.ProjectedLiveReset("tA", listOf(half), ProjectedCursor(replying = false)))
        store.onEvent(BridgeEvent.ProjectedLiveReset("tB", emptyList(), ProjectedCursor(replying = true)))
        assertEquals(listOf(LiveBlock("b2", LiveEvent.BlockKind.TEXT, "半截")), store.liveBlocks)
        assertFalse(store.replying)
        assertEquals(ProjectedCursor(false, ProjectedCursor.Anchor.None), store.projectedCursor)
    }

    @Test
    fun `自己那句只在发送请求返回前临时显示 之后照服务端的占位画 不做文字替换`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        store.onEvent(list(user("u1", "一")))
        store.send("帮我看看")
        // 请求还没返回时服务端的「发送中」占位先到：同一句不出两条
        val sending = ProjectedLiveBlock("b1", LiveEvent.BlockKind.USER_INPUT, text = "帮我看看")
        store.onEvent(BridgeEvent.ProjectedLiveReset("tA", listOf(sending), ProjectedCursor()))
        assertEquals(emptyList<LiveBlock>(), shownLiveBlocks(store.liveBlocks, store.messages))
        // 请求返回：本地那句撤掉，服务端占位接着显示
        store.markSendResult("帮我看看", ok = true)
        assertEquals(listOf("user u1 一"), store.shape())
        assertEquals(listOf(LiveBlock("b1", LiveEvent.BlockKind.USER_INPUT, "帮我看看")), shownLiveBlocks(store.liveBlocks, store.messages))

        // 回复中途：服务端把它换成「等待中」
        val waiting = sending.copy(waiting = true)
        store.onEvent(BridgeEvent.ProjectedLiveReset("tA", listOf(waiting), ProjectedCursor(replying = true)))
        assertEquals(listOf(LiveBlock("b1", LiveEvent.BlockKind.USER_INPUT, "帮我看看", waiting = true)), store.liveBlocks)

        // 被插入：历史追加正式那条、整段重设撤掉占位——手机不按文字找、不替换
        store.onEvent(BridgeEvent.ProjectedAppended("tA", user("q1", "帮我看看")))
        assertEquals(listOf("user u1 一", "user q1 帮我看看"), store.shape())
        store.onEvent(BridgeEvent.ProjectedLiveReset("tA", emptyList(), ProjectedCursor(replying = true)))
        assertEquals(emptyList<LiveBlock>(), store.liveBlocks)
    }

    @Test
    fun `提示行照条目画 带着提示种类与原文`() {
        val store = ChatStore()
        store.open("tA", projected = true)
        val apiError = Notice(Notice.Kind.ApiError, "API Error: Connection lost")
        store.onEvent(
            list(
                user("u1", "继续"),
                ChatMessage(id = "n1", terminal = "tA", role = "notice", ts = "2026-12-02T09:00:02Z", notice = apiError),
            ),
        )
        assertEquals(listOf(null, apiError), store.messages.map { it.notice })
    }
}
