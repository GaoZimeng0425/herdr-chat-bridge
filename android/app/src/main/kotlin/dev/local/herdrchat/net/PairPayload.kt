package dev.local.herdrchat.net

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** 配对码内容（扫码配对，解码侧）：Mac 菜单栏二维码里的单行 JSON。 */
@Serializable
data class PairPayload(
    val v: Int,
    val host: String,
    val port: Int,
    val token: String,
    /** 机器名（可选，仅展示用）。 */
    val name: String? = null,
    /**
     * 这台 Mac 全部能连的地址（`host:port`），按优先级排，第一个就是 `host:port`（multi-network）：
     * 手机照着挨个试，换网不用重新配对。更早的 Mac 出的码没有这个字段。
     */
    val hosts: List<String>? = null,
) {
    companion object {
        const val VERSION = 1
    }

    /** 手机可以挨个试的地址（`host:port`），按优先级排；老码只有 `host:port` 一个。 */
    val addresses: List<String>
        get() = hosts?.takeIf { it.isNotEmpty() } ?: listOf("$host:$port")
}

/** 解码结果：Ok / 版本太新（提示升级 app）/ 不是配对码（扫到了别的码）。 */
sealed interface PairParseOutcome {
    data class Ok(val payload: PairPayload) : PairParseOutcome
    data object NewerVersion : PairParseOutcome
    data object NotPairCode : PairParseOutcome
}

private val json = Json { ignoreUnknownKeys = true }

fun parsePairPayload(string: String): PairParseOutcome {
    val payload = runCatching { json.decodeFromString<PairPayload>(string) }.getOrNull()
        ?: return PairParseOutcome.NotPairCode
    if (payload.v != PairPayload.VERSION) return PairParseOutcome.NewerVersion
    if (payload.host.isEmpty() || payload.port <= 0 || payload.token.isEmpty()) {
        return PairParseOutcome.NotPairCode
    }
    return PairParseOutcome.Ok(payload)
}
