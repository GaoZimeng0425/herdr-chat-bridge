package dev.local.herdrchat.chat

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 会话 / 空间列表等了多久：连续等满 [LIMIT_MS] 就是 [over]，报一次 [onOver]。Mac 连不上时会一直重试，骨架屏不能跟着一直闪，
 * 到点换成写清原因的报错卡。全 app 共用一只表——换页、进搜索都不重新计时。
 */
class ListWait(private val scope: CoroutineScope, private val onOver: () -> Unit) {
    var over = false
        private set

    private var timer: Job? = null

    /** 状态有变就报一声还在不在等；一直在等时反复报不影响计时。 */
    fun update(waiting: Boolean) {
        if (!waiting) {
            timer?.cancel()
            timer = null
            over = false
        } else if (timer == null) {
            timer = scope.launch {
                delay(LIMIT_MS)
                over = true
                onOver()
            }
        }
    }

    companion object {
        const val LIMIT_MS = 10_000L
    }
}
