package dev.local.herdrchat.net

import io.grpc.Metadata

/** 两端连接共用的鉴权头构造（主客户端与 widget 的一次性拉取同一份口径）。 */
internal fun authMetadataFor(token: String): Metadata = Metadata().apply {
    put(Metadata.Key.of("authorization", Metadata.ASCII_STRING_MARSHALLER), token)
}
