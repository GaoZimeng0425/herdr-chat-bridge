package dev.local.herdrchat.widget

import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.net.Agent
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** widget 行数据：Agent 的最小投影（渲染层按 DESIGN.md 映射色/字号）。 */
@Serializable
data class WidgetRow(
    val terminal: String,
    val title: String,
    val where: String,
    val state: String? = null,
    val stateSince: Long = 0,
)

/** 落盘快照：最后已知 agents 状态 + 拍摄时刻。 */
@Serializable
data class WidgetState(
    val online: Boolean = false,
    val snapshotAt: Long = 0,
    val rows: List<WidgetRow> = emptyList(),
)

/** 投影 + 排序：复用 Inbox 分组序（需要你置顶，blocked 在 error 前）；跳过非 agent 子终端。 */
fun widgetRows(agents: List<Agent>): List<WidgetRow> =
    inboxGroups(agents.filter { it.isAgent }).flatMap { it.agents }.map { a ->
        WidgetRow(
            terminal = a.terminal,
            title = a.title.ifBlank { a.where },
            where = a.where,
            state = a.state,
            stateSince = a.stateSince,
        )
    }

private val json = Json { ignoreUnknownKeys = true }

fun encodeWidgetState(s: WidgetState): String = json.encodeToString(s)

/** 坏 JSON / 版本不兼容 → null，widget 回退空态，不抛。 */
fun decodeWidgetState(text: String): WidgetState? =
    runCatching { json.decodeFromString<WidgetState>(text) }.getOrNull()

/** 数据年龄：<1 分钟「刚刚」；<60 分钟「N 分钟前」；<24h「N 小时前」；再往上「N 天前」。未来按刚刚。 */
fun ageLabel(nowMs: Long, snapshotAtMs: Long): String {
    val age = (nowMs - snapshotAtMs).coerceAtLeast(0)
    val minutes = age / 60_000
    return when {
        minutes < 1 -> "刚刚"
        minutes < 60 -> "$minutes 分钟前"
        minutes < 24 * 60 -> "${minutes / 60} 小时前"
        else -> "${minutes / 60 / 24} 天前"
    }
}
