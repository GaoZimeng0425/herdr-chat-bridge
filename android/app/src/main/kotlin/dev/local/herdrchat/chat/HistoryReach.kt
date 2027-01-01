package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.isCursorExpired
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull

/** 补到那句最多翻这么多页。 */
private const val REACH_MAX_PAGES = 100

/**
 * 从 [before] 往更早一页页取（[fetch] 收往前翻的编号：先是手机上最上面那条，之后是上一页的首条），直到取到 [target]
 * 那条，拼成一页交出来——列表只变一次，不会一段段往上长。翻到头、翻够 [REACH_MAX_PAGES] 页、到了 [timeoutMs] 或半路
 * 出错时，交出已经取回的那些（下次从那里接着补），一页都没有 → null；第一页就出错、或编号对不上（会话换了）照样抛出。
 */
suspend fun pagesThrough(
    target: String,
    before: String,
    timeoutMs: Long,
    fetch: suspend (before: String) -> BridgeEvent.ProjectedPage,
): BridgeEvent.ProjectedPage? {
    var newestFirst = emptyList<BridgeEvent.ProjectedPage>()
    try {
        withTimeoutOrNull(timeoutMs) {
            var cursor = before
            for (turn in 1..REACH_MAX_PAGES) {
                val page = fetch(cursor)
                newestFirst = newestFirst + page
                if (!page.more || page.entries.isEmpty() || page.entries.any { it.id == target }) break
                cursor = page.entries.first().id
            }
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        if (newestFirst.isEmpty() || isCursorExpired(e)) throw e
    }
    return newestFirst.lastOrNull()?.copy(entries = newestFirst.asReversed().flatMap { it.entries })
}
