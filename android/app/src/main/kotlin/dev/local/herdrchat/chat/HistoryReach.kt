package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent

/** 一次补到很远的那句时每页要的条数：比滑到顶自动翻的 50 条大，少跑几趟。 */
const val REACH_PAGE_LIMIT = 200

/** 补到那句最多翻这么多页，再远就当没补到。 */
private const val REACH_MAX_PAGES = 100

/**
 * 从 [before] 往更早一页页取（[fetch] 收往前翻的编号），直到取到 [target] 那条，拼成一页交出来——列表只变一次，
 * 不会一段段往上长。翻到头、取回空页或翻够 [REACH_MAX_PAGES] 页还没有它 → null。
 */
suspend fun pagesThrough(
    target: String,
    before: String,
    fetch: suspend (before: String) -> BridgeEvent.ProjectedPage,
): BridgeEvent.ProjectedPage? {
    var cursor = before
    var newestFirst = emptyList<BridgeEvent.ProjectedPage>()
    repeat(REACH_MAX_PAGES) {
        val page = fetch(cursor)
        newestFirst = newestFirst + page
        if (page.entries.any { it.id == target }) {
            return page.copy(entries = newestFirst.asReversed().flatMap { it.entries })
        }
        if (!page.more || page.entries.isEmpty()) return null
        cursor = page.entries.first().id
    }
    return null
}
