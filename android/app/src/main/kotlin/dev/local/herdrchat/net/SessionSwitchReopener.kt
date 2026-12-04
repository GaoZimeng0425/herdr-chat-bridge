package dev.local.herdrchat.net

/**
 * 「会话换了」之后自动重开的闸（agent-adapters 05）：同一条会话的流接二连三以 [isSessionSwitched] 收尾、中间连一份新整串
 * 都没送到，就是在空转——连着换太多次就不再自动重开，按加载失败处理（转圈换成错误态，别对着 bridge 刷）。
 * 新整串一到就清零：隔着一整串的两次切换（例如同一条终端上两个进程轮流报到）各算各的。
 */
internal class SessionSwitchReopener(private val maxConsecutive: Int = MAX_CONSECUTIVE) {
    private var streak = 0

    /** 新整串到了。 */
    fun onList() {
        streak = 0
    }

    /** 又换了一次：true = 还可以自动重开；false = 连得太密，认失败。 */
    fun admit(): Boolean {
        if (streak >= maxConsecutive) return false
        streak += 1
        return true
    }

    companion object {
        const val MAX_CONSECUTIVE = 5
    }
}
