package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.TabInfo
import io.grpc.Status

/** 置顶用的 label 键；值 "1" = 置顶，空串 = 删掉。 */
const val PINNED_LABEL = "herdr.pinned"

/** 长按会话卡片出来的那张面板走到哪一步了。 */
sealed interface SessionMenu {
    val terminal: String

    data class Actions(override val terminal: String) : SessionMenu

    /** 正在问 Mac：这个标签页里有什么。 */
    data class Looking(override val terminal: String) : SessionMenu

    data class Confirm(override val terminal: String, val tab: TabInfo, val closing: Boolean = false) : SessionMenu
}

/** 点了置顶立刻有反馈：还没等到 Watch 推回来的那几条先按点的样子排。 */
fun List<Agent>.withPinOverrides(overrides: Map<String, Boolean>): List<Agent> =
    if (overrides.isEmpty()) {
        this
    } else {
        map { agent -> overrides[agent.terminal]?.let { agent.copy(pinned = it) } ?: agent }
    }

/** 关标签页前要让用户看清的几句：会结束什么。[titleOf] 按终端找会话标题。 */
fun closeTabLines(tab: TabInfo, titleOf: (String) -> String?): List<String> = buildList {
    add("空间「${tab.spaceName}」的标签页 ${tab.tabName}，里面有 ${tab.terminals.size} 个终端，都会结束：")
    tab.terminals.forEach { row ->
        val kind = if (row.app.isEmpty()) "普通终端" else AgentKind.of(row.app)?.label ?: row.app
        val state = when (row.status) {
            "working" -> "（正在回复）"
            "blocked" -> "（在等你答复）"
            else -> ""
        }
        val title = titleOf(row.terminal)?.takeIf { it.isNotBlank() }?.let { " · $it" }.orEmpty()
        add("· $kind$state$title")
    }
    if (tab.subAgents > 0) add("它们派出的 ${tab.subAgents} 个子任务也会一起结束")
    if (tab.closesSpace) add("这是空间里最后一个标签页，空间也会一起关掉")
    add("关掉就撤不回来。")
}

private val actionErrorPrefixes = listOf("no_tab: ", "tab_changed: ", "close_tab_failed: ", "bad_request: ")

/** 没等到「关掉了」的答复：bridge 说的（协议头部状态码表），或连接自己断了。 */
private const val UNCONFIRMED_PREFIX = "close_tab_unconfirmed: "

private val Status.connectionLost: Boolean
    get() = code == Status.Code.UNAVAILABLE || code == Status.Code.DEADLINE_EXCEEDED

/** 置顶 / 查标签页 / 关标签页没成时给用户看的原因。 */
fun sessionActionFailure(error: Throwable): String {
    val status = error.grpcStatus() ?: return "连不上 Mac"
    if (status.code == Status.Code.UNIMPLEMENTED) return "Mac 上的 bridge 还是旧版，不支持"
    if (status.connectionLost) return "连不上 Mac"
    val detail = status.description.orEmpty()
    val stripped = actionErrorPrefixes.firstOrNull { detail.startsWith(it) }?.let { detail.removePrefix(it) } ?: detail
    return stripped.ifBlank { status.code.name }
}

/** 点了「关闭」之后没成时说的整句。请求已经发出去了：断线、超时说不准关没关，不能说成「没关成」。 */
fun closeTabFailure(error: Throwable): String {
    val status = error.grpcStatus()
    val detail = status?.description.orEmpty()
    return when {
        detail.startsWith(UNCONFIRMED_PREFIX) -> detail.removePrefix(UNCONFIRMED_PREFIX)
        status?.connectionLost == true -> "和 Mac 的连接断了，不确定关没关，到 Mac 上看一眼"
        else -> "没关成：${sessionActionFailure(error)}"
    }
}
