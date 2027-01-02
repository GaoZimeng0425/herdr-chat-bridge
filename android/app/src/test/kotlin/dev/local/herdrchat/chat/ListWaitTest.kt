package dev.local.herdrchat.chat

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 列表等了多久：到点只报一次，等的途中反复更新不重新计时，等到了再断开才重新算。 */
@OptIn(ExperimentalCoroutinesApi::class)
class ListWaitTest {

    @Test
    fun `等的途中反复更新不重新计时 到点报一次`() = runTest {
        var reports = 0
        val wait = ListWait(backgroundScope) { reports++ }
        wait.update(waiting = true)
        advanceTimeBy(ListWait.LIMIT_MS - 1_000)
        wait.update(waiting = true)
        runCurrent()
        assertFalse(wait.over)

        advanceTimeBy(1_001)
        assertTrue(wait.over)
        wait.update(waiting = true)
        advanceTimeBy(ListWait.LIMIT_MS * 2)
        assertTrue(wait.over)
        assertEquals(1, reports)
    }

    @Test
    fun `等到了就清掉 下次从头算`() = runTest {
        var reports = 0
        val wait = ListWait(backgroundScope) { reports++ }
        wait.update(waiting = true)
        advanceTimeBy(ListWait.LIMIT_MS - 1)
        wait.update(waiting = false)
        advanceTimeBy(ListWait.LIMIT_MS)
        assertFalse(wait.over)
        assertEquals(0, reports)

        wait.update(waiting = true)
        advanceTimeBy(ListWait.LIMIT_MS + 1)
        assertTrue(wait.over)
        wait.update(waiting = false)
        assertFalse(wait.over)
    }
}
