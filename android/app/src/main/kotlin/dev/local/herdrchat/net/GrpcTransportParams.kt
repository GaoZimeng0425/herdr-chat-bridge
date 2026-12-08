package dev.local.herdrchat.net

/** 主客户端与 widget 一次性拉取共用的 gRPC 传输参数。 */
internal const val KEEPALIVE_SECONDS = 15L
internal const val MAX_INBOUND_BYTES = 32 * 1024 * 1024
