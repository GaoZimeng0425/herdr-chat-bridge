package dev.local.herdrchat.chat

import io.grpc.Status

/** bridge 没给出原因时按状态码说的一句：[outdated] = 旧版 bridge 没有这个请求，[failed] = 其余没成的说法。 */
internal fun Status.plainReason(outdated: String, failed: String): String = when (code) {
    Status.Code.UNIMPLEMENTED -> "Mac 上的 bridge 还是旧版，$outdated"
    Status.Code.UNAVAILABLE, Status.Code.DEADLINE_EXCEEDED -> "连不上 Mac，稍后再试"
    else -> "$failed（$code）"
}
