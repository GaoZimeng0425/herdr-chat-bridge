package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 点指示条上很早的那句：一页页取到它为止，拼成一页交给列表。 */
class HistoryReachTest {

    private val asked = mutableListOf<String>()

    private fun entries(range: IntRange) = range.map { ChatMessage("e$it", "tA", "user", "", emptyList()) }

    /** 整段会话 e0 起，每页 [size] 条。 */
    private fun history(size: Int): suspend (String) -> BridgeEvent.ProjectedPage = { before ->
        asked += before
        val end = before.removePrefix("e").toInt()
        val start = maxOf(0, end - size)
        BridgeEvent.ProjectedPage("tA", entries(start until end), more = start > 0)
    }

    @Test
    fun `取到那句为止 拼成一页 旧在前`() = runTest {
        val page = pagesThrough("e12", before = "e50", fetch = history(size = 20))
        assertEquals(listOf("e50", "e30"), asked)
        assertEquals(entries(10 until 50), page?.entries)
        assertEquals(true, page?.more)
    }

    @Test
    fun `翻到头也没有它 或取回空页 就是没补到`() = runTest {
        assertNull(pagesThrough("没有这条", before = "e50", fetch = history(size = 20)))
        assertEquals(listOf("e50", "e30", "e10"), asked)
        assertNull(pagesThrough("e1", before = "e50") { BridgeEvent.ProjectedPage("tA", emptyList(), more = true) })
    }

    @Test
    fun `每页都说前面还有也会停`() = runTest {
        var calls = 0
        assertNull(
            pagesThrough("没有这条", before = "e0") {
                calls += 1
                BridgeEvent.ProjectedPage("tA", entries(calls..calls), more = true)
            },
        )
        assertEquals(100, calls)
    }
}
