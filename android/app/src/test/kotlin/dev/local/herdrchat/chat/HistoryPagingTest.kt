package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 点了指示条上还没载入的那句：把历史一次补到它——重开着先等、断线重连接着补、没补到说一声。 */
class HistoryPagingTest {

    private val store = ChatStore()
    private val said = mutableListOf<String>()
    private val asked = mutableListOf<String>()
    private var settled = CompletableDeferred<Unit>()

    private fun entries(range: IntRange) = range.map { ChatMessage("e$it", "tA", "user", "", emptyList()) }

    /** 手上是 e80–e99，前面还有。 */
    private fun listArrives() = store.onEvent(BridgeEvent.ProjectedList("tA", entries(80..99), more = true))

    private fun TestScope.paging(onFetch: suspend (Int) -> Unit = {}): HistoryPaging {
        store.open("tA")
        listArrives()
        lateinit var paging: HistoryPaging
        paging = HistoryPaging(
            store,
            backgroundScope,
            fetch = { _, before, limit ->
                asked += before
                onFetch(asked.size)
                val end = before.removePrefix("e").toInt()
                val start = maxOf(0, end - limit)
                BridgeEvent.ProjectedPage("tA", entries(start until end), more = start > 0)
            },
            refreshSettled = { settled.await() },
            reopen = {
                store.open(it)
                paging.invalidate()
            },
            changed = {},
        )
        return paging
    }

    private fun HistoryPaging.reopened() {
        store.open("tA")
        invalidate()
    }

    private suspend fun HistoryPaging.reach(id: String) = loadThrough(id) { said += it }

    private fun top() = store.messages.first().id

    @Test
    fun `一次补到那句 途中标着加载中`() = runTest {
        val paging = paging { delay(100) }
        val reached = async { paging.reach("e3") }
        runCurrent()
        assertTrue(store.loadingEarlier)
        assertTrue(reached.await())
        assertEquals("e0", top())
        assertFalse(store.loadingEarlier)
        assertTrue(said.isEmpty())
    }

    @Test
    fun `正重开着时点 等新整串回来再补`() = runTest {
        val paging = paging()
        paging.reopened()
        val reached = async { paging.reach("e3") }
        runCurrent()
        assertTrue(asked.isEmpty())
        listArrives()
        settled.complete(Unit)
        assertTrue(reached.await())
        assertTrue(said.isEmpty())
    }

    @Test
    fun `一直没重开成 说还没连上`() = runTest {
        val paging = paging()
        paging.reopened()
        assertFalse(paging.reach("e3"))
        assertEquals(listOf("还没连上 Mac，连上了再点"), said)
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `补到一半断线重连 新整串到了接着补`() = runTest {
        val paging = paging { if (it == 1) delay(5_000) }
        val reached = async { paging.reach("e3") }
        runCurrent()
        paging.reopened()
        runCurrent()
        listArrives()
        settled.complete(Unit)
        assertTrue(reached.await())
        assertEquals(listOf("e80", "e80"), asked)
        assertTrue(said.isEmpty())
    }

    @Test
    fun `退到后台作废了 不说也不再翻`() = runTest {
        val paging = paging { delay(5_000) }
        val reached = async { paging.reach("e3") }
        runCurrent()
        paging.invalidate()
        store.endLoadEarlier()
        assertFalse(reached.await())
        assertTrue(said.isEmpty())
        assertEquals(1, asked.size)
    }

    @Test
    fun `没补到只说一句 会话换了说的是换了`() = runTest {
        assertFalse(paging { error("断线") }.reach("e3"))
        assertEquals(listOf("没能载入到那一句，再点一次试试"), said)
        assertFalse(store.loadingEarlier)

        said.clear()
        val expired = StatusException(Status.FAILED_PRECONDITION.withDescription("cursor_expired: x"))
        assertFalse(paging { throw expired }.reach("e3"))
        assertEquals(listOf("会话已切换，已回到最新"), said)
    }

    @Test
    fun `自动翻页在途时点了更早的 让位给它`() = runTest {
        val paging = paging { if (it == 1) delay(5_000) }
        paging.loadEarlier { said += it }
        runCurrent()
        assertTrue(paging.reach("e3"))
        assertEquals("e0", top())
    }
}
