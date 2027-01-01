package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space

/** 一张顶层会话卡片的数据投影：父会话 + 挂在它下面的单层子会话（含孙辈归拢）。 */
data class SessionCardItem(
    val agent: Agent,
    val children: List<Agent> = emptyList(),
)

/** 分组后的会话卡片列表（Inbox 与空间详情共用）。[collapsible] = 默认收起、点标题展开（「已归档」，moshi-parity 05）。 */
data class SessionCardGroup(
    val title: String,
    val cards: List<SessionCardItem>,
    val collapsible: Boolean = false,
)

/** 会话卡右侧与子会话行的四态状态标记（不再显状态短字，未读由 DoneUnread 表达）。 */
enum class StatusMark {
    /** 需要你（blocked / error）：红实心点。 */
    NeedsYou,

    /** 回复中（working）：黄圆环。 */
    Working,

    /** 完成且没看过（isUnread）：绿实心点。 */
    DoneUnread,

    /** 完成已读 / 空闲 / 无状态：灰圆环。 */
    Quiet,
}

/** 底部 3dp 上下文用量条的颜色分档：<50% 绿 / 50–80% 黄 / ≥80% 红。 */
enum class ContextTone { Low, Medium, High }

data class ContextUsage(val ratio: Float, val tone: ContextTone)

/** AgentGroup → 卡片组：带上各根的子会话；「已归档」那一组标成可折叠（moshi-parity 05）。 */
private fun List<AgentGroup>.toCardGroups(childrenByRoot: Map<String, List<Agent>>): List<SessionCardGroup> =
    map { g ->
        SessionCardGroup(
            title = g.title,
            cards = g.agents.map { root -> SessionCardItem(root, childrenByRoot[root.terminal].orEmpty()) },
            collapsible = g.title == ARCHIVED_GROUP,
        )
    }

/**
 * 把完整终端列表归拢成「顶层卡 + 单层子会话」，并按 Inbox 分组序输出。
 *
 * 规则（session-card-v2）：
 * - 按 `parent` 挂到父会话卡片下；父会话不在列表里时子会话独立成卡，不凭空消失。
 * - 只挂一层：孙辈往上找最近的、在列表里有卡的祖先挂上去；若 `parent` 脏数据成环，
 *   按列表出现顺序破环，绝不死循环、不丢条目。
 * - 子会话不参与顶层分组（跟着父卡走）。
 */
fun inboxSessionGroups(agents: List<Agent>, nowMs: Long = System.currentTimeMillis()): List<SessionCardGroup> {
    val (roots, childrenByRoot) = nestSessions(agents)
    return inboxGroups(roots, nowMs).toCardGroups(childrenByRoot)
}

/**
 * 空间详情页的分组卡片列表：
 * - 先把全量列表归拢成父子关系；
 * - 顶层卡按该空间过滤并带出其全部子会话（哪怕子终端没设 where）；
 * - 若有跨空间孤儿（父卡不在这个空间，但子会话及其后代在这个空间或挂在它们下面），
 *   对这批孤儿集合再跑一次归拢，使孙辈挂回最近在这个空间成卡的祖先下面、不拆成多张卡。
 */
fun spaceSessionGroups(allAgents: List<Agent>, space: Space, nowMs: Long = System.currentTimeMillis()): List<SessionCardGroup> {
    val (allRoots, allChildren) = nestSessions(allAgents)
    val rootsInSpace = allRoots.filter { agentInSpace(it, space) }
    val ownedBySpaceRoots = HashSet<String>(rootsInSpace.size * 2).apply {
        for (root in rootsInSpace) {
            add(root.terminal)
            for (child in allChildren[root.terminal].orEmpty()) add(child.terminal)
        }
    }

    // 找出不在空间顶层子树里的候选：自身在该空间的，以及挂在它们下面的后代（哪怕后代没写 where）
    val remaining = allAgents.filter { it.terminal !in ownedBySpaceRoots }
    val remainingById = remaining.associateBy { it.terminal }
    val orphanPool = remaining.filter { candidate ->
        var cur: Agent? = candidate
        val visited = HashSet<String>()
        var belongs = false
        while (cur != null && visited.add(cur.terminal)) {
            if (agentInSpace(cur, space)) {
                belongs = true
                break
            }
            cur = cur.parent.takeIf { it.isNotEmpty() }?.let { remainingById[it] }
        }
        belongs
    }
    val (orphanRoots, orphanChildren) = nestSessions(orphanPool)

    val combinedRoots = (rootsInSpace + orphanRoots).sortedBy { tabNo(it) }
    val combinedChildren = allChildren + orphanChildren
    return inboxGroups(combinedRoots, nowMs).toCardGroups(combinedChildren)
}

/**
 * 纯归拢算法：把列表拆成顶层卡（roots）和每个顶层卡名下的单层子会话表。
 * 环检测：从任意节点沿 parent 往上走，若回到本次路径中已见节点，则把路径里列表下标最小的
 * 节点破环为根，保证确定性且无丢项。
 */
internal fun nestSessions(agents: List<Agent>): Pair<List<Agent>, Map<String, List<Agent>>> {
    if (agents.isEmpty()) return emptyList<Agent>() to emptyMap()
    val byId = LinkedHashMap<String, Agent>(agents.size)
    val indexById = HashMap<String, Int>(agents.size)
    agents.forEachIndexed { idx, a ->
        byId[a.terminal] = a
        indexById[a.terminal] = idx
    }

    // 解析每个节点的最终顶层根（null 表示自己就是顶层根）
    val resolvedRoot = HashMap<String, String>(agents.size)
    for (a in agents) {
        if (a.terminal in resolvedRoot) continue
        val chain = mutableListOf<String>()
        val seen = HashSet<String>()
        var cur: String? = a.terminal
        while (cur != null) {
            val cached = resolvedRoot[cur]
            if (cached != null) {
                for (node in chain) resolvedRoot[node] = cached
                break
            }
            if (!seen.add(cur)) {
                // 成环：取环内列表最靠前的节点作为根
                val cycleStart = chain.indexOf(cur)
                val cycle = chain.subList(cycleStart, chain.size)
                val root = cycle.minBy { indexById[it] ?: Int.MAX_VALUE }
                for (node in chain) resolvedRoot[node] = root
                break
            }
            chain.add(cur)
            val parentId = byId[cur]?.parent.orEmpty()
            if (parentId.isEmpty() || parentId !in byId) {
                // 没有父节点，或父节点不在列表里 → cur 就是顶层根
                for (node in chain) resolvedRoot[node] = cur
                break
            }
            cur = parentId
        }
    }

    val roots = mutableListOf<Agent>()
    val children = LinkedHashMap<String, MutableList<Agent>>()
    for (a in agents) {
        val rootId = resolvedRoot[a.terminal] ?: a.terminal
        if (rootId == a.terminal) {
            roots.add(a)
        } else {
            children.getOrPut(rootId) { mutableListOf() }.add(a)
        }
    }
    return roots to children
}

/** 四态状态标记映射（未读与状态合一，出错沿用红点）。 */
fun statusMarkFor(agent: Agent): StatusMark = when {
    agent.state == "blocked" || agent.state == "error" -> StatusMark.NeedsYou
    agent.state == "working" -> StatusMark.Working
    isUnread(agent) -> StatusMark.DoneUnread
    else -> StatusMark.Quiet
}

/** 上下文用量比例与颜色分档：已用 <= 0 或窗口 <= 0 返回 null（不显示空条）；<50% 绿 / 50–80% 黄 / ≥80% 红。 */
fun contextUsageFor(used: Long, window: Long): ContextUsage? {
    if (used <= 0 || window <= 0) return null
    val ratio = (used.toDouble() / window.toDouble()).coerceIn(0.0, 1.0).toFloat()
    return ContextUsage(ratio = ratio, tone = usageToneFor(ratio))
}

/** 用量颜色分档（上下文进度条与账户用量小条共用一套）：<50% 绿 / 50–80% 黄 / ≥80% 红。 */
fun usageToneFor(ratio: Float): ContextTone = when {
    ratio < 0.5f -> ContextTone.Low
    ratio < 0.8f -> ContextTone.Medium
    else -> ContextTone.High
}

/** 第二行「空间 / tab」：tab 名是纯数字时显示「#数字」，其余原样保留。 */
fun formatWhere(where: String): String {
    val sep = where.indexOf(" / ")
    if (sep < 0) return where
    val space = where.substring(0, sep)
    val tab = where.substring(sep + 3).trim()
    return if (tab.isNotEmpty() && tab.all { it in '0'..'9' }) {
        "$space / #$tab"
    } else {
        where
    }
}

/** 第三行「分支 · 模型 · effort」（session-info 01）：缺哪项不显示哪项、不留孤立分隔点，都没有返回空串。 */
fun formatCardMeta(branch: String, model: String, effort: String): String = joinDotted(branch, model, effort)

/** tools 角标数字：<= 0 返回 null（不显示），超过 99 返回 "99+"。 */
fun formatToolsCount(tools: Long): String? = when {
    tools <= 0 -> null
    tools > 99 -> "99+"
    else -> tools.toString()
}
