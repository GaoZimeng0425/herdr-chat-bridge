package dev.local.herdrchat.chat

import io.grpc.Status

/** 刚新建的会话：bridge 会等 Claude Code 就绪（它那边限时 45 秒），首条整串的限时要比它长。 */
const val STARTING_FIRST_EVENT_TIMEOUT_MS = 60_000L

/** bridge 在「等不到就绪」的错误信息前加的前缀（协议头部状态码表）。 */
private const val NOT_READY_PREFIX = "session_not_ready: "

private const val READ_FAILED_PREFIX = "read_transcript_failed: "

/** 会话没打开成时给用户看的原因。 */
fun openFailureReason(error: Throwable): String {
    val status = error.grpcStatus() ?: return "一直没收到会话内容"
    val detail = status.description.orEmpty()
    return when {
        detail.startsWith(NOT_READY_PREFIX) -> detail.removePrefix(NOT_READY_PREFIX)
        detail.startsWith(READ_FAILED_PREFIX) -> "Mac 读不了这条会话的记录：" + detail.removePrefix(READ_FAILED_PREFIX)
        status.code == Status.Code.NOT_FOUND -> "这个会话的终端已经不在了"
        status.code == Status.Code.FAILED_PRECONDITION -> "这个终端里现在没有在跑的 agent"
        status.code == Status.Code.UNAVAILABLE -> "连不上 Mac"
        else -> "没打开（${status.code}）"
    }
}

/** 终端画面没读成时给用户看的原因；说不出来是空串。 */
fun screenFailureReason(error: Throwable): String {
    val code = error.grpcStatus()?.code ?: return ""
    return when (code) {
        Status.Code.UNAVAILABLE -> "连不上 Mac"
        Status.Code.NOT_FOUND -> "这个终端已经不在了"
        Status.Code.DEADLINE_EXCEEDED -> "Mac 一直没回应"
        else -> "Mac 没能读出来（$code）"
    }
}
