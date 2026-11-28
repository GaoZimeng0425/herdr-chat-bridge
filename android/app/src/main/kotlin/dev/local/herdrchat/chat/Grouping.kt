package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent

data class AgentGroup(val title: String, val agents: List<Agent>)

/** 空间行（Spaces 一列）：名 + 会话数 + 最热状态。 */
data class SpaceSummary(val name: String, val count: Int, val hottest: String?)

private val GROUP_ORDER = listOf(
    "需要你" to listOf("blocked", "error"),
    "置顶" to listOf("__pinned__"),
    "回复中" to listOf("working"),
    "空闲" to listOf("idle"),
    "完成" to listOf("done"),
)

/**
 * 未读（parity-1-discover 01）：完成了一轮、还没看过。seen 与 Mac 桌面共用 herdr.seen 游标
 * （手机打开会话时经 Label 写回）。它只是会话身上的一层标记（头像角白点），**不参与分组**：
 * 需要你 / 出错 / 回复中 / 空闲一律不算——它们已经在各自的组里有提示。
 */
fun isUnread(a: Agent): Boolean = a.state == "done" && a.turn > a.seen

/** 组内未读在前、其余保持原序（稳定排序）。分组与组的顺序不受未读影响。 */
private fun unreadFirst(list: List<Agent>): List<Agent> = list.sortedBy { if (isUnread(it)) 0 else 1 }

/**
 * Inbox 分组（定稿 B）：需要你（blocked/error，blocked 在前）→ 置顶 → 回复中 → 空闲 → 完成。
 * 置顶条目只出现在置顶区；空组不出现。组内未读在前（见 [isUnread]）。
 */
fun inboxGroups(agents: List<Agent>): List<AgentGroup> {
    val groups = mutableListOf<AgentGroup>()
    val pinned = agents.filter { it.pinned }
    if (pinned.isNotEmpty()) groups += AgentGroup("置顶", unreadFirst(pinned))
    for ((title, states) in GROUP_ORDER) {
        if (states == listOf("__pinned__")) continue
        val inGroup = agents.filter { it.state in states && !it.pinned }
        if (inGroup.isEmpty()) continue
        val sorted = if (states.first() == "blocked") {
            inGroup.sortedBy { if (it.state == "blocked") 0 else 1 } // blocked 在 error 前
        } else {
            unreadFirst(inGroup)
        }
        groups += AgentGroup(title, sorted)
    }
    // 置顶区固定在「需要你」之后（需要你不存在则居首）
    val pinnedIdx = groups.indexOfFirst { it.title == "置顶" }
    if (pinnedIdx >= 0) {
        val g = groups.removeAt(pinnedIdx)
        val needIdx = groups.indexOfFirst { it.title == "需要你" }
        groups.add(if (needIdx >= 0) needIdx + 1 else 0, g)
    }
    return groups
}

/**
 * 看板筛选值「置顶」：pinned 是独立字段（herdr.pinned），不是 index label——
 * 历史 bug：chips 拿 "pinned" 去匹配 index 永远空。值域撞上同名 index label 时置顶优先。
 */
const val PINNED_FILTER = "pinned"

/** 看板筛选：null = 全部；置顶走 pinned 字段；其余按 index label。 */
fun filterByIndex(agents: List<Agent>, index: String?): List<Agent> = when (index) {
    null -> agents
    PINNED_FILTER -> agents.filter { it.pinned }
    else -> agents.filter { it.index == index }
}

/**
 * 看板 chips 选项（2026-11-21 拍板只读筛选）：全部 + 置顶打头，
 * 后面跟现存的 index label 去重按首现序——没有的 label 不出 chip（死分类即 bug 来源）。
 */
fun indexFilterOptions(agents: List<Agent>): List<Pair<String?, String>> =
    listOf(null to "全部", PINNED_FILTER to "置顶") +
        agents.mapNotNull { it.index }.filter { it != PINNED_FILTER }.distinct().map { it to it }

fun spaceName(a: Agent): String = a.where.substringBefore(" /").ifBlank { "—" }

private fun tabNo(a: Agent): Int = a.where.substringAfterLast("/", "0").trim().toIntOrNull() ?: 0

/** Spaces 一列：按 space 首次出现序，数会话、取最热状态。 */
fun spaceSummaries(agents: List<Agent>): List<SpaceSummary> {
    val byName = linkedMapOf<String, MutableList<Agent>>()
    for (a in agents) byName.getOrPut(spaceName(a)) { mutableListOf() }.add(a)
    val hot = listOf("blocked", "working", "idle", "done", "error")
    return byName.map { (name, list) ->
        SpaceSummary(
            name = name,
            count = list.size,
            hottest = list.mapNotNull { it.state }.minByOrNull { hot.indexOf(it).let { i -> if (i < 0) 99 else i } },
        )
    }
}

/** 空间内会话列表：复用 Inbox 分组规则，组内按 tab 号。 */
fun spaceInnerGroups(agents: List<Agent>, space: String): List<AgentGroup> =
    inboxGroups(agents.filter { spaceName(it) == space }.sortedBy { tabNo(it) })
