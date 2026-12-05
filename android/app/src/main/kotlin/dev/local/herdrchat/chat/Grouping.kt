package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space

data class AgentGroup(val title: String, val agents: List<Agent>)

/** 空间行（Spaces 一列）：名 + 会话数 + 最热状态。 */
data class SpaceSummary(val name: String, val count: Int, val hottest: String?)

/** 「需要你」组标题：分组与胶囊角标计数共用，改文案不会让角标静默归零。 */
const val NEEDS_YOU_GROUP = "需要你"

private val GROUP_ORDER = listOf(
    NEEDS_YOU_GROUP to listOf("blocked", "error"),
    "置顶" to listOf("__pinned__"),
    "回复中" to listOf("working"),
    "空闲" to listOf("idle"),
    "完成" to listOf("done"),
)

/**
 * 未读（parity-1-discover 01）：完成了一轮、还没看过。seen 与 Mac 桌面共用 herdr.seen 游标
 * （手机打开会话时经 Label 写回）。它只是会话身上的一层标记（右侧状态标记绿点），**不参与分组**：
 * 需要你 / 出错 / 回复中 / 空闲与非 agent 子终端一律不算。
 */
fun isUnread(a: Agent): Boolean = a.isAgent && a.state == "done" && a.turn > a.seen

/** 组内未读在前、其余保持原序（稳定排序）。分组与组的顺序不受未读影响。 */
private fun unreadFirst(list: List<Agent>): List<Agent> = list.sortedBy { if (isUnread(it)) 0 else 1 }

/**
 * Inbox 分组（定稿 B）：需要你（blocked/error，blocked 在前）→ 置顶 → 回复中 → 空闲 → 完成。
 * 置顶条目只出现在置顶区；空组不出现。组内未读在前（见 [isUnread]）。
 * 无状态条目（如父会话已消失的孤儿非 agent 子终端）归入「空闲」，避免凭空消失。
 */
fun inboxGroups(agents: List<Agent>): List<AgentGroup> {
    val groups = mutableListOf<AgentGroup>()
    val pinned = agents.filter { it.pinned }
    if (pinned.isNotEmpty()) groups += AgentGroup("置顶", unreadFirst(pinned))
    for ((title, states) in GROUP_ORDER) {
        if (states == listOf("__pinned__")) continue
        val inGroup = agents.filter { a ->
            !a.pinned && (a.state in states || ("idle" in states && !a.isAgent && a.state == null))
        }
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
        val needIdx = groups.indexOfFirst { it.title == NEEDS_YOU_GROUP }
        groups.add(if (needIdx >= 0) needIdx + 1 else 0, g)
    }
    return groups
}

/** 胶囊 Inbox 格的角标数（parity-1-discover 05）：Inbox「需要你」组的条数（置顶的不在该组）。 */
fun needsYouCount(agents: List<Agent>): Int = inboxGroups(agents).firstOrNull { it.title == NEEDS_YOU_GROUP }?.agents?.size ?: 0

/** `where`（"空间 / 标签页"）的空间段；没有时为空串。 */
fun whereSpace(where: String): String = where.substringBefore(" /")

/** `where` 的标签页段；没有时为空串。 */
fun whereTab(where: String): String = where.substringAfter(" / ", "")

/** 项目目录：`cwd` 最后一段（去掉末尾斜杠）；没有时为空串。 */
fun projectDir(cwd: String): String = cwd.trimEnd('/').substringAfterLast('/')

fun spaceName(a: Agent): String = whereSpace(a.where).ifBlank { "—" }

/**
 * 空间的身份（new-space-and-session 02）：路由、过滤、列表 key 都走它。空间有 id 就用 id，
 * 没有（旧 bridge）退回名字——那时 bridge 本来就按名字把空间并在一起，不会撞。
 */
fun spaceKey(s: Space): String = s.id.ifBlank { "name:" + s.name }

fun spaceByKey(spaces: List<Space>, key: String): Space? = spaces.firstOrNull { spaceKey(it) == key }

/**
 * 一条会话属不属于一个空间（空间内列表的过滤口径，与 bridge 聚合空间的口径一致）：
 * 空间有 id 看会话的空间 id；没有 id 的那组（没有 herdr.space 标签的终端，或旧 bridge）看 where 的空间名。
 */
fun agentInSpace(a: Agent, space: Space): Boolean =
    if (space.id.isNotBlank()) a.space == space.id else spaceName(a) == space.name

internal fun tabNo(a: Agent): Int = a.where.substringAfterLast("/", "0").trim().toIntOrNull() ?: 0

/** Spaces 一列：按 space 首次出现序，只数 agent 会话、取最热状态（跳过非 agent 子终端）。 */
fun spaceSummaries(agents: List<Agent>): List<SpaceSummary> {
    val byName = linkedMapOf<String, MutableList<Agent>>()
    for (a in agents) {
        if (!a.isAgent) continue
        byName.getOrPut(spaceName(a)) { mutableListOf() }.add(a)
    }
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
