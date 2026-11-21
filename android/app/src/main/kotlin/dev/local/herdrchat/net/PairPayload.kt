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
) {
    companion object {
        const val VERSION = 1
    }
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
