package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent

data class AgentGroup(val title: String, val agents: List<Agent>)

/** Inbox 视图（照 herdr 手机端）：Pinned 置顶区 + 按状态分组，空组不出现。 */
fun inboxGroups(agents: List<Agent>): List<AgentGroup> {
    val groups = mutableListOf<AgentGroup>()
    val pinned = agents.filter { it.pinned }
    if (pinned.isNotEmpty()) groups += AgentGroup("Pinned", pinned)
    for ((state, title) in listOf(
        "working" to "回复中", "blocked" to "待确认", "error" to "出错",
        "idle" to "空闲", "done" to "完成",
    )) {
        val inState = agents.filter { it.state == state && !it.pinned }
        if (inState.isNotEmpty()) groups += AgentGroup(title, inState)
    }
    // 状态为 null 的（没上报过）已在上游过滤，兜底不再处理
    return groups
}

/** Index 视图：按自定义看板分类（labels.index）分组，未分类兜底，分类按出现序。 */
fun indexGroups(agents: List<Agent>): List<AgentGroup> {
    val order = mutableListOf<String>()
    val byIndex = linkedMapOf<String?, MutableList<Agent>>()
    for (a in agents) {
        val key = a.index
        if (!byIndex.containsKey(key)) {
            byIndex[key] = mutableListOf()
            key?.let { order += it }
        }
        byIndex[key]!! += a
    }
    return order.map { AgentGroup(it, byIndex[it]!!) } +
        (byIndex[null]?.takeIf { it.isNotEmpty() }?.let { listOf(AgentGroup("未分类", it)) } ?: emptyList())
}

/** Spaces 视图：按 where 的 space 前缀分组，组内按 tab 号数值序。 */
fun spaceGroups(agents: List<Agent>): List<AgentGroup> {
    val bySpace = linkedMapOf<String, MutableList<Agent>>()
    for (a in agents) {
        val space = a.where.substringBefore(" /").ifBlank { "—" }
        bySpace.getOrPut(space) { mutableListOf() } += a
    }
    return bySpace.map { (space, list) ->
        AgentGroup(space, list.sortedBy { it.where.substringAfterLast("/", "0").trim().toIntOrNull() ?: 0 })
    }
}
