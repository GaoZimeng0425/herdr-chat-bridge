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
    fun terminalScreenReasonsReadAsPlainChinese() {
        fun screen(status: Status, description: String) = screenFailureReason(StatusException(status.withDescription(description)))
        assertEquals("连不上 Mac", screen(Status.UNAVAILABLE, "io exception"))
        assertEquals("这个终端已经不在了", screen(Status.NOT_FOUND, "no_such_terminal: t1"))
        assertEquals("Mac 一直没回应", screen(Status.DEADLINE_EXCEEDED, "deadline exceeded after 5s"))
        // 说不成人话的带上状态码，查问题时有线索；不是 gRPC 报的错就不写原因
        assertEquals("Mac 没能读出来（INTERNAL）", screen(Status.INTERNAL, "hc read: connection closed"))
        assertEquals("", screenFailureReason(RuntimeException("boom")))
    }

    @Test
    fun timeoutHasAReasonToo() {
        assertEquals("一直没收到会话内容", openFailureReason(RuntimeException("打开会话超时")))
    }
}
