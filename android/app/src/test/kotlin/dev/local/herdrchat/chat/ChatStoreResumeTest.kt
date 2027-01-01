package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 同一条会话重开（锁屏回来、断线重连、再点进来）：画面留着、不转圈，新整串到了按编号接上。
 * 换会话仍然清空转圈（[ChatStoreTest]）。
 */
class ChatStoreResumeTest {

    private fun msg(n: Int) =
        ChatMessage(id = "m$n", terminal = "tA", role = "user", ts = "", parts = listOf(Part.Text("第 $n 条")))

    private fun list(range: IntRange, more: Boolean) =
        BridgeEvent.ProjectedList(terminal = "tA", entries = range.map(::msg), more = more)

    private fun permission(id: String) =
        Prompt(terminal = "tA", requestId = id, content = PromptContent.Permission("Bash", "ls"))

    private fun ChatStore.ids() = messages.map { it.id }

    private fun ids(range: IntRange) = range.map { "m$it" }

    /** 打开后看到 4–6，又往上翻出 1–3，前面还有。 */
    private fun opened() = ChatStore().apply {
        open("tA")
        onEvent(list(4..6, more = true))
        beginLoadEarlier()
        onEvent(BridgeEvent.ProjectedPage("tA", (1..3).map(::msg), more = true))
    }

    @Test
    fun `重开同一条会话 画面留着不转圈 整串回来前不往上翻`() {
        val store = opened()
        store.open("tA")
        assertEquals(ids(1..6), store.ids())
        assertFalse(store.loading)
        // 新流还没开好，这时翻页 bridge 只会回「编号对不上」
        assertFalse(store.moreHistory)
        assertNull(store.beginLoadEarlier())
    }

    @Test
    fun `重开后的整串接在翻出来的旧消息后面 还能接着往上翻`() {
        val store = opened()
        store.open("tA")
        store.onEvent(list(5..8, more = true))
        assertEquals(ids(1..8), store.ids())
        assertTrue(store.moreHistory)
        assertEquals("m1", store.historyCursor())
    }

    @Test
    fun `整串还没回来又重开一次 照样接得上`() {
        val store = opened()
        store.open("tA")
        store.open("tA")
        store.onEvent(list(5..8, more = true))
        assertEquals(ids(1..8), store.ids())
        assertTrue(store.moreHistory)
    }

    @Test
    fun `整串已经是全部内容 或和手上的接不上 就整体替换`() {
        val whole = opened()
        whole.open("tA")
        whole.onEvent(list(3..8, more = false))
        assertEquals(ids(3..8), whole.ids())
        assertFalse(whole.moreHistory)

        val switched = opened()
        val before = switched.listGeneration
        switched.open("tA")
        switched.onEvent(list(60..62, more = true))
        assertEquals(ids(60..62), switched.ids())
        assertEquals("m60", switched.historyCursor())
        assertNotEquals("内容全换了，列表要重新落到末尾", before, switched.listGeneration)
    }

    @Test
    fun `接得上时列表还是同一份`() {
        val store = opened()
        val before = store.listGeneration
        store.open("tA")
        store.onEvent(list(5..8, more = true))
        assertEquals(before, store.listGeneration)
    }

    @Test
    fun `没发出去的那句 重开后还在最底下可重试`() {
        val store = opened()
        store.send("别丢了")
        store.markSendResult("别丢了", ok = false)
        store.open("tA")
        store.onEvent(list(5..8, more = true))
        assertEquals(ids(1..8) + "local:1", store.ids())
        assertEquals(SendState.Failed, store.messages.last().sendState)
    }

    @Test
    fun `确认卡留到整串回来 之后以服务端补推的为准`() {
        val store = opened()
        store.onEvent(BridgeEvent.PromptShown(permission("r1")))
        store.open("tA")
        assertEquals("r1", store.prompt?.requestId)
        store.onEvent(list(5..8, more = true))
        assertNull("锁屏期间在电脑上答掉的卡不能留着", store.prompt)
        store.onEvent(BridgeEvent.PromptShown(permission("r1")))
        assertEquals("r1", store.prompt?.requestId)
    }

    @Test
    fun `重开失败 内容留着只标没更新成 再开成功就清掉`() {
        val store = opened()
        store.open("tA")
        assertTrue(store.refreshing)
        store.markOpenFailed("超时")
        assertEquals(ids(1..6), store.ids())
        assertFalse("有内容时不换成整页的加载失败", store.openFailed)
        assertTrue(store.refreshFailed)

        store.open("tA")
        assertFalse(store.refreshFailed)
        store.onEvent(list(5..8, more = true))
        assertFalse(store.refreshing)
        assertFalse(store.refreshFailed)
        assertEquals(ids(1..8), store.ids())
    }
}
