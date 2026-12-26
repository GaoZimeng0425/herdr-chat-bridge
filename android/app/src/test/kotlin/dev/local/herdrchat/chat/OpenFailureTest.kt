package dev.local.herdrchat.chat

import io.grpc.Status
import io.grpc.StatusException
import org.junit.Assert.assertEquals
import org.junit.Test

class OpenFailureTest {

    private fun failed(status: Status, description: String) =
        openFailureReason(StatusException(status.withDescription(description)))

    @Test
    fun notReadyShowsTheSentenceFromTheBridge() {
        assertEquals("停在确认框", failed(Status.FAILED_PRECONDITION, "session_not_ready: 停在确认框"))
    }

    @Test
    fun knownStatusesReadAsPlainChinese() {
        assertEquals("这个会话的终端已经不在了", failed(Status.NOT_FOUND, "no_such_terminal: t1"))
        assertEquals("这个终端里现在没有在跑的 agent", failed(Status.FAILED_PRECONDITION, "not_an_agent: t1"))
        assertEquals("连不上 Mac", failed(Status.UNAVAILABLE, "io exception"))
    }

    @Test
    fun timeoutHasAReasonToo() {
        assertEquals("一直没收到会话内容", openFailureReason(RuntimeException("打开会话超时")))
    }
}
