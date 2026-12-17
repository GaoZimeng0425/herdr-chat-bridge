package dev.local.herdrchat.net

/**
 * 桥接连接状态（UI 三态：未连接/连接中/已连接）。
 * gRPC 语境下 Ready = channel READY（token 在每 RPC 上带，没有握手帧——
 * 鉴权失败以 UNAUTHENTICATED 状态码从具体调用冒出）。
 */
enum class BridgeState { Disconnected, Connecting, Ready }

/**
 * prefs 里存的地址 → (host, port)。兼容两种历史形态：
 * - 旧 WS 地址 `ws://100.119.43.15:7790/v1`（老装机迁移零改动）
 * - 新裸地址 `100.119.43.15:7790`
 * 无端口/解析不出 → null（调用方给配置错误态）。
 */
fun parseTarget(url: String): Pair<String, Int>? {
    var s = url.trim()
        .removePrefix("ws://")
        .removePrefix("http://")
    // 旧 WS 路径尾巴（/v1 或裸 /）剥掉
    s = s.substringBefore("/")
    val idx = s.lastIndexOf(':')
    if (idx <= 0 || idx == s.length - 1) return null
    val port = s.substring(idx + 1).toIntOrNull() ?: return null
    val host = s.substring(0, idx)
    if (host.isBlank() || port !in 1..65535) return null
    return host to port
}

/** prefs 里存的地址列表（这台 Mac 全部能连的地址，multi-network）：一行一个，顺序就是优先级。 */
fun encodeAddresses(addresses: List<String>): String = addresses.joinToString("\n")

fun decodeAddresses(raw: String): List<String> =
    raw.split('\n').map { it.trim() }.filter { it.isNotEmpty() }

/**
 * 手机挨个试的顺序：配对码给的优先级，把上次连上的那个挪到最前（它最可能是现在连得上的）。
 * 上次连上的不在名单里（或没有）就按优先级原样；重复与空白的只算一个。
 */
fun candidateOrder(priority: List<String>, lastReady: String?): List<String> {
    val ordered = priority.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
    val sticky = lastReady?.trim().orEmpty()
    if (sticky.isEmpty() || !ordered.contains(sticky)) return ordered
    return listOf(sticky) + ordered.filter { it != sticky }
}
