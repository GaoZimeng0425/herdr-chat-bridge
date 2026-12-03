package dev.local.herdrchat.widget

import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.net.Agent
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** widget 行数据：Agent 的最小投影（渲染层按 DESIGN.md 映射色/字号）。 */
@Serializable
data class WidgetRow(
    val terminal: String,
    val title: String,
    val where: String,
    val state: String? = null,
    val stateSince: Long = 0,
)

/** 落盘快照：在线时的 agents 快照 + 拍摄时刻。离线 = online=false 且 rows 恒空、snapshotAt 停在上次成功的时刻——
 *  连不上就清空报错、不留旧数据（2026-12-03 用户拍板：Tailscale 被杀时小部件应该为空、应该报错）。 */
@Serializable
data class WidgetState(
    val online: Boolean = false,
    val snapshotAt: Long = 0,
    val rows: List<WidgetRow> = emptyList(),
)

/** 连不上的小部件状态：清空行；[lastSuccessAt] = 上次成功的时刻（从没成功过给 0）。 */
fun offlineWidgetState(lastSuccessAt: Long): WidgetState =
    WidgetState(online = false, snapshotAt = lastSuccessAt, rows = emptyList())

/** 小部件要显示的行：只有在线快照才算数（旧版本存过「离线 + 旧行」，也不能拿出来显示）。 */
fun WidgetState?.displayedRows(): List<WidgetRow> = this?.takeIf { it.online }?.rows.orEmpty()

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

private val TIME_TODAY: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")
private val TIME_OTHER_DAY: DateTimeFormatter = DateTimeFormatter.ofPattern("MM-dd HH:mm")

/** 顶栏的数据时刻：快照的绝对时刻——当天只给「20:58」，跨天带日期「12-02 23:50」。
 *  不用相对年龄（「刚刚 / N 分钟前」）：RemoteViews 不会自己重绘，相对年龄只在重绘那一刻成立，
 *  之后会一直挂着「刚刚」（2026-12-03 用户反馈「widget 一直显示老数据」）。 */
fun snapshotTimeLabel(nowMs: Long, snapshotAtMs: Long, zone: ZoneId = ZoneId.systemDefault()): String {
    val at = Instant.ofEpochMilli(snapshotAtMs).atZone(zone)
    val sameDay = at.toLocalDate() == Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
    return at.format(if (sameDay) TIME_TODAY else TIME_OTHER_DAY)
}
