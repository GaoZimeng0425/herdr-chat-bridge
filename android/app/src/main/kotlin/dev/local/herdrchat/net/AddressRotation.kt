package dev.local.herdrchat.net

/**
 * 几个地址里现在该连哪个（multi-network）：按优先级排，几秒内没连上就换下一个，转一圈都没连上接着转。
 * 纯逻辑、不碰 gRPC——时间由调用方传进来，测试不等真时间。
 */
class AddressRotation(
    candidates: List<String>,
    /** 一个地址等这么久还没连上就换下一个 */
    private val switchAfterMs: Long = SWITCH_AFTER_MS,
) {
    private val addresses: List<String> = candidates.map { it.trim() }.filter { it.isNotEmpty() }.distinct()

    init {
        require(addresses.isNotEmpty()) { "没有可以连的地址" }
    }

    private var index = 0
    private var waitingSinceMs: Long? = null

    val current: String get() = addresses[index]

    /** 开始等当前这个连上：刚连上、刚换地址、或者断了以后都调它 */
    fun markWaiting(nowMs: Long) {
        waitingSinceMs = nowMs
    }

    /** 当前这个连上了：不再计时 */
    fun onReady() {
        waitingSinceMs = null
    }

    /** 离「该换下一个」还有多久（毫秒，等够了是 0）；没在等、或只有这一个地址 → null */
    fun msUntilSwitch(nowMs: Long): Long? {
        val since = waitingSinceMs ?: return null
        if (addresses.size == 1) return null
        return (switchAfterMs - (nowMs - since)).coerceAtLeast(0L)
    }

    /** 等够了还没连上：换到下一个并返回它。没在等、还没等够、或只有这一个地址 → null（不动） */
    fun nextIfTimedOut(nowMs: Long): String? {
        val since = waitingSinceMs ?: return null
        if (addresses.size == 1 || nowMs - since < switchAfterMs) return null
        index = (index + 1) % addresses.size
        waitingSinceMs = nowMs
        return current
    }

    companion object {
        const val SWITCH_AFTER_MS = 6_000L
    }
}
