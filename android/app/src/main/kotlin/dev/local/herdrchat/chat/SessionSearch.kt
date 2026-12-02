package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space

/*
 * 搜索 / 跳转（parity-1-discover 04）：搜索页的两组结果都是纯函数。
 * 搜索词去首尾空白、不分大小写按子串匹配；空词 = 不过滤（搜索页兼做「全部列表」）。
 */

/**
 * 会话组：先按 session-card-v2 归拢成「顶层卡 + 单层子会话」，按 Inbox 同序摊平（不带组标题），
 * 父卡自身或它的任一子会话的标题命中即整张卡命中；子会话不单独成卡。
 * 父卡可搜的字段：标题、空间段、标签页段、项目目录最后一段。
 */
fun searchSessions(agents: List<Agent>, query: String): List<SessionCardItem> {
    val q = query.trim()
    val cards = inboxSessionGroups(agents).flatMap { it.cards }
    if (q.isEmpty()) return cards
    return cards.filter { card ->
        searchFields(card.agent).any { it.hits(q) } || card.children.any { it.title.hits(q) }
    }
}

/** 空间组：Spaces 页同序，只按空间名匹配；没有会话的空间也保留（界面置灰）。 */
fun searchSpaces(spaces: List<Space>, query: String): List<Space> {
    val q = query.trim()
    val ordered = spacesInDisplayOrder(spaces)
    return if (q.isEmpty()) ordered else ordered.filter { it.name.hits(q) }
}

/** Spaces 页的空间顺序（会话多的在前；搜索页的空间组同序）。 */
fun spacesInDisplayOrder(spaces: List<Space>): List<Space> = spaces.sortedByDescending { it.agents }

private fun searchFields(a: Agent): List<String> = listOf(
    a.title,
    a.where.substringBefore(" /"),
    a.where.substringAfter(" / ", ""),
    a.cwd.trimEnd('/').substringAfterLast('/'),
)

private fun String.hits(query: String): Boolean = contains(query, ignoreCase = true)
