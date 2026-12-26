package dev.local.herdrchat.chat

import io.grpc.Status
import io.grpc.StatusException
import io.grpc.StatusRuntimeException

/** 这次失败带的 gRPC 状态（两种异常是兄弟类，都要认）；不是 gRPC 报的错 = null。 */
internal fun Throwable.grpcStatus(): Status? = when (this) {
    is StatusException -> status
    is StatusRuntimeException -> status
    else -> null
}
