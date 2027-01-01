package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.isCursorExpired
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

/** 一次补到很远的那句时每页要的条数：比滑到顶自动翻的 50 条大，少跑几趟。 */
private const val REACH_PAGE_LIMIT = 200

/** 补到那句的一轮最多翻这么久。 */
private const val REACH_TIMEOUT_MS = 30_000L

/** 正重开着时点的：等新整串最多这么久。 */
private const val REFRESH_WAIT_MS = 15_000L

/** 补到一半断线重连了，接着补；连同第一轮最多这么多轮。 */
private const val REACH_ROUNDS = 2

/**
 * 打开着的会话往更早翻：滑到顶自动翻一页，或点了指示条一次补到那句。同一时刻至多一笔在途。
 * [fetch] 取一页（limit 0 = 服务端默认）；[refreshSettled] 挂起到重开的整串回来、或没更新成为止；
 * [reopen] 重新打开会话；[changed] = store 变了，该发布了。
 */
class HistoryPaging(
    private val store: ChatStore,
    private val scope: CoroutineScope,
    private val fetch: suspend (terminal: String, before: String, limit: Int) -> BridgeEvent.ProjectedPage,
    private val refreshSettled: suspend () -> Unit,
    private val reopen: (terminal: String) -> Unit,
    private val changed: () -> Unit,
) {
    private var job: Job? = null

    /** 单调代次：换会话、重开或收到新整串时递增，陈旧协程既不回灌旧页，也不误清后续请求的 loadingEarlier。 */
    private var seq = 0L

    /** 作废在途的那笔。 */
    fun invalidate() {
        seq++
        job?.cancel()
        job = null
    }

    /**
     * 往更早翻一页。编号对不上（会话已切换）→ 经 [onExpired] 说一声并重新打开会话回到最新（= 重发整串）；
     * 其他失败静默复位，下次滚动再翻。
     */
    fun loadEarlier(onExpired: (String) -> Unit) {
        start(onExpired) { terminal, before -> fetch(terminal, before, 0) }
    }

    /**
     * 把历史一次补到 [id] 那条，补到了返回 true；在途的自动翻页让位给它。正重开着就先等新整串，补到一半断线重连也接着补。
     * 没补到经 [onFail] 说一声；切走、退到后台时不说。
     */
    suspend fun loadThrough(id: String, onFail: (String) -> Unit): Boolean {
        val terminal = store.openTerminal ?: return false
        fun loaded() = store.messages.any { it.id == id }
        repeat(REACH_ROUNDS) {
            if (store.refreshing) withTimeoutOrNull(REFRESH_WAIT_MS) { refreshSettled() }
            if (store.openTerminal != terminal) return false
            if (loaded()) return true
            if (store.refreshing) {
                onFail("还没连上 Mac，连上了再点")
                return false
            }
            invalidate()
            store.endLoadEarlier()
            var told = false
            val mine = start(onExpired = {
                told = true
                onFail(it)
            }) { _, before ->
                pagesThrough(id, before, REACH_TIMEOUT_MS) { fetch(terminal, it, REACH_PAGE_LIMIT) }
            }
            mine?.join()
            if (loaded()) return true
            if (told) return false
            if (mine?.isCancelled != true) {
                onFail("没能载入到那一句，再点一次试试")
                return false
            }
            // 被作废了：在重开就等新整串回来接着补，否则是切走或退到后台
            if (!store.refreshing) return false
        }
        onFail("没能载入到那一句，再点一次试试")
        return false
    }

    /** 两种翻法的共同骨架：[pages] 取回的接在最前面（null = 没取到）；没有更早的可翻、或已有一笔在途时返回 null。 */
    private fun start(
        onExpired: (String) -> Unit,
        pages: suspend (terminal: String, before: String) -> BridgeEvent.ProjectedPage?,
    ): Job? {
        val terminal = store.openTerminal ?: return null
        val before = store.beginLoadEarlier() ?: return null
        val mine = ++seq
        fun current() = seq == mine && store.openTerminal == terminal
        changed()
        val started = scope.launch {
            try {
                val page = pages(terminal, before)
                if (page != null && current()) store.onEvent(page)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (isCursorExpired(e) && current()) {
                    onExpired("会话已切换，已回到最新")
                    reopen(terminal)
                }
            } finally {
                if (current()) {
                    store.endLoadEarlier()
                    changed()
                }
            }
        }
        job = started
        return started
    }
}
