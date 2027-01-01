package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 点指示条上很早的那句：一页页取到它为止，拼成一页交给列表。 */
class HistoryReachTest {

    private val asked = mutableListOf<String>()

    private fun entries(range: IntRange) = range.map { ChatMessage("e$it", "tA", "user", "", emptyList()) }

    /** 整段会话 e0 起，每页 20 条；[onTurn] 在第几趟之前做手脚。 */
    private fun history(onTurn: suspend (Int) -> Unit = {}): suspend (String) -> BridgeEvent.ProjectedPage = { before ->
        asked += before
        onTurn(asked.size)
        val end = before.removePrefix("e").toInt()
        val start = maxOf(0, end - 20)
        BridgeEvent.ProjectedPage("tA", entries(start until end), more = start > 0)
    }

    private suspend fun reach(target: String, fetch: suspend (String) -> BridgeEvent.ProjectedPage) =
        pagesThrough(target, before = "e50", timeoutMs = 1_000, fetch)

    @Test
    fun `取到那句为止 拼成一页 旧在前`() = runTest {
        val page = reach("e12", history())
        assertEquals(listOf("e50", "e30"), asked)
        assertEquals(entries(10 until 50), page?.entries)
        assertEquals(true, page?.more)
    }

    @Test
    fun `翻到头也没有它 就停在头上`() = runTest {
        assertEquals(entries(0 until 50), reach("没有这条", history())?.entries)
        assertEquals(listOf("e50", "e30", "e10"), asked)
    }

    @Test
    fun `半路超时或出错 已经取回的不丢`() = runTest {
        assertEquals(entries(30 until 50), reach("e1", history { if (it == 2) awaitCancellation() })?.entries)
        asked.clear()
        assertEquals(entries(30 until 50), reach("e1", history { if (it == 2) error("断线") })?.entries)
    }

    @Test
    fun `第一页就出错 或会话换了 照样抛出`() = runTest {
        assertTrue(runCatching { reach("e1", history { error("断线") }) }.isFailure)
        asked.clear()
        val expired = StatusException(Status.FAILED_PRECONDITION.withDescription("cursor_expired: x"))
        assertEquals(expired, runCatching { reach("e1", history { if (it == 2) throw expired }) }.exceptionOrNull())
    }

    @Test
    fun `每页都说前面还有也会停`() = runTest {
        var calls = 0
        reach("没有这条") {
            calls += 1
            BridgeEvent.ProjectedPage("tA", entries(calls..calls), more = true)
        }
        assertEquals(100, calls)
    }
}
