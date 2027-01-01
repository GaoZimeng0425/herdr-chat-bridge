package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 新消息模型（message-model 07）的翻历史：整串带 more 时，往前翻的编号 = 手机上最上面那条；翻回来的一页原样接在最前面，
 * 不去重、不合并（同一份投影切出来的，翻页处本来就不重不错）。
 */
class ChatStoreProjectedPagingTest {

    private fun entry(i: Int) = if (i % 2 == 0) {
        ChatMessage(id = "e$i", terminal = "tA", role = "user", ts = "", parts = listOf(Part.Text("第${i}句")))
    } else {
        ChatMessage(id = "e$i", terminal = "tA", role = "assistant", ts = "", parts = listOf(Part.Text("答$i")))
    }

    private val whole = (0 until 137).map(::entry)

    private fun opened(entries: List<ChatMessage>, more: Boolean) = ChatStore().apply {
        open("tA")
        onEvent(BridgeEvent.ProjectedList(terminal = "tA", entries = entries, more = more))
    }

    private fun page(entries: List<ChatMessage>, more: Boolean, terminal: String = "tA") =
        BridgeEvent.ProjectedPage(terminal = terminal, entries = entries, more = more)

    @Test
    fun `整串前面还有 往前翻的编号是最上面那条`() {
        val store = opened(whole.takeLast(50), more = true)
        assertTrue(store.moreHistory)
        assertEquals("e87", store.historyCursor())
        assertEquals("e87", store.beginLoadEarlier())
        assertTrue(store.loadingEarlier)
        // 在途时不重入
        assertNull(store.beginLoadEarlier())
    }

    private fun marks(indices: Iterable<Int>) = indices.filter { it % 2 == 0 }.map { BridgeEvent.SaidMark("e$it", "第${it}句") }

    @Test
    fun `更早你说过的话先列着 翻进来的就从目录里去掉`() {
        val store = ChatStore().apply {
            open("tA")
            onEvent(BridgeEvent.ProjectedList("tA", whole.takeLast(50), more = true, earlierSaid = marks(0 until 87)))
        }
        assertEquals(marks(0 until 87), store.earlierSaid)
        store.beginLoadEarlier()
        store.onEvent(page(whole.subList(37, 87), more = true))
        assertEquals(marks(0 until 37), store.earlierSaid)
        // 换会话不带过去
        store.open("tB")
        assertTrue(store.earlierSaid.isEmpty())
    }

    @Test
    fun `整串前面没有了 不翻`() {
        val store = opened(whole.takeLast(3), more = false)
        assertFalse(store.moreHistory)
        assertNull(store.historyCursor())
        assertNull(store.beginLoadEarlier())
    }

    @Test
    fun `一页页接在最前面 翻到头与整串相同`() {
        val store = opened(whole.takeLast(50), more = true)
        var end = whole.size - 50
        while (true) {
            val before = store.beginLoadEarlier() ?: break
            assertEquals(whole[end].id, before)
            val start = maxOf(0, end - 50)
            store.onEvent(page(whole.subList(start, end), more = start > 0))
            assertFalse(store.loadingEarlier)
            end = start
        }
        assertEquals(whole.map { it.id }, store.messages.map { it.id })
        assertFalse(store.moreHistory)
        assertNull(store.historyCursor())
    }

    @Test
    fun `翻回来的页原样接上 不按编号去重`() {
        val store = opened(listOf(entry(2), entry(3)), more = true)
        store.beginLoadEarlier()
        // 同一份投影切出来的页不会与手上的重；万一重了也照原样接——手机不做合并判断
        store.onEvent(page(listOf(entry(1), entry(2)), more = false))
        assertEquals(listOf("e1", "e2", "e2", "e3"), store.messages.map { it.id })
    }

    @Test
    fun `翻出来的更早条目之后照样按编号改`() {
        val store = opened(listOf(entry(2), entry(3)), more = true)
        store.beginLoadEarlier()
        store.onEvent(page(listOf(entry(0), entry(1)), more = false))
        val changed = entry(1).copy(parts = listOf(Part.Text("答1改")))
        store.onEvent(BridgeEvent.ProjectedUpdated("tA", changed))
        assertEquals(listOf("第0句", "答1改", "第2句", "答3"), store.messages.map { (it.parts.single() as Part.Text).text })
    }

    @Test
    fun `翻回空页 不再接着翻同一页`() {
        val store = opened(listOf(entry(2), entry(3)), more = true)
        store.beginLoadEarlier()
        store.onEvent(page(emptyList(), more = true))
        assertFalse(store.moreHistory)
        assertNull(store.beginLoadEarlier())
    }

    @Test
    fun `别的终端的页不动当前会话`() {
        val store = opened(listOf(entry(2), entry(3)), more = true)
        store.beginLoadEarlier()
        store.onEvent(page(listOf(entry(0), entry(1)), more = false, terminal = "tB"))
        assertEquals(listOf("e2", "e3"), store.messages.map { it.id })
        assertTrue(store.loadingEarlier)
    }

    @Test
    fun `重开拿到新整串 翻页状态跟着新整串`() {
        val store = opened(whole.takeLast(50), more = true)
        store.beginLoadEarlier()
        store.onEvent(BridgeEvent.ProjectedList(terminal = "tA", entries = listOf(entry(0)), more = false))
        assertFalse(store.loadingEarlier)
        assertFalse(store.moreHistory)
        assertNull(store.historyCursor())
        assertEquals(listOf("e0"), store.messages.map { it.id })
    }
}
