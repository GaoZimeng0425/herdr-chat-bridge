package dev.local.herdrchat.net

import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.LinkRejectedException
import dev.local.remotelink.core.LinkRejection
import io.grpc.ManagedChannel
import io.grpc.Status
import io.grpc.okhttp.OkHttpChannelBuilder
import java.util.concurrent.TimeUnit

private const val KEEPALIVE_SECONDS = 15L
private const val KEEPALIVE_TIMEOUT_SECONDS = 10L

/** 长会话的整串可超默认的 4MB */
private const val MAX_INBOUND_BYTES = 32 * 1024 * 1024

/** 主客户端与 widget 一次性拉取共用的 channel。keepalive 比服务端允许的最小间隔（10s）宽，不会被判违规断连。 */
internal fun bridgeChannel(endpoint: Endpoint): ManagedChannel =
    OkHttpChannelBuilder.forAddress(endpoint.host, endpoint.port)
        .usePlaintext()
        // 都是 Tailscale、飞连、局域网里的地址，走系统代理反而连不上
        .proxyDetector { null }
        .keepAliveTime(KEEPALIVE_SECONDS, TimeUnit.SECONDS)
        .keepAliveTimeout(KEEPALIVE_TIMEOUT_SECONDS, TimeUnit.SECONDS)
        .keepAliveWithoutCalls(true)
        .maxInboundMessageSize(MAX_INBOUND_BYTES)
        .build()

/** bridge 明说不让连的两种，还原成 remote-link 认得的；别的失败原样 */
internal fun Exception.asLinkRejection(): Exception = when (Status.fromThrowable(this).code) {
    Status.Code.UNAUTHENTICATED -> LinkRejectedException(LinkRejection.Unauthorized)
    Status.Code.PERMISSION_DENIED -> LinkRejectedException(LinkRejection.ForbiddenSource)
    else -> this
}
