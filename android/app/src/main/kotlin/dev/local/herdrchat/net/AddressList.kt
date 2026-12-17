package dev.local.herdrchat.net

/** 一份干净的地址名单：去首尾空白、去空项、去重，顺序不变。名单来自配对码或 prefs，别信它整齐。 */
internal fun List<String>.cleanAddresses(): List<String> = map { it.trim() }.filter { it.isNotEmpty() }.distinct()

/** prefs 里存的地址列表（这台 Mac 全部能连的地址，multi-network）：一行一个，顺序就是优先级。 */
fun encodeAddresses(addresses: List<String>): String = addresses.joinToString("\n")

fun decodeAddresses(raw: String): List<String> = raw.split('\n').cleanAddresses()

/**
 * 手机挨个试的顺序：配对码给的优先级，把上次连上的那个挪到最前（它最可能是现在连得上的）。
 * 上次连上的不在名单里（或没有）就按优先级原样；重复与空白的只算一个。
 */
fun candidateOrder(priority: List<String>, lastReady: String?): List<String> {
    val ordered = priority.cleanAddresses()
    val sticky = lastReady?.trim().orEmpty()
    if (sticky.isEmpty() || !ordered.contains(sticky)) return ordered
    return listOf(sticky) + ordered.filter { it != sticky }
}
