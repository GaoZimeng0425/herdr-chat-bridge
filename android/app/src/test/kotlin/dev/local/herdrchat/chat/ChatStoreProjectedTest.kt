package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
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
        // 本票不翻页（07 票）：有更早的也不进自动加载
        assertFalse(store.moreHistory)
        assertNull(store.historyCursor())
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
}
