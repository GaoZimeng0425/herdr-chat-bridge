package dev.local.herdrchat.chat

import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.UsageWindow
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlin.math.roundToInt

/**
 * 账户用量（session-info 03）纯逻辑：Inbox 标题行小条与用量页的显示规则。
 *
 * - 只显示认得的窗口：5 小时（five_hour）在前、7 天（seven_day）在后；网关的 spend_limit 等不显示。
 * - 重置时刻已过的窗口按「已重置」算 0%（读数来自最后一次有会话调 API 的时刻，可能早于重置）。
 * - 颜色与上下文进度条同一套分档（[usageToneFor]）。
 */
private data class KnownWindow(val kind: String, val short: String, val title: String)

private val knownWindows = listOf(
    KnownWindow("five_hour", "5h", "5 小时"),
    KnownWindow("seven_day", "7d", "7 天"),
)

private const val MINUTE_MS = 60_000L
private const val HOUR_MS = 60 * MINUTE_MS
private const val DAY_MS = 24 * HOUR_MS

/** 标题行小条：[label] 如「5h 47%」，[ratio] 画条，[tone] 上色。 */
data class UsageChipModel(val label: String, val ratio: Float, val tone: ContextTone)

/** 会话页输入框下面那行的一个窗口：[label] 如「5h 47%」，[hot] = 已用到红档（80% 起），字标红。 */
data class UsageBrief(val label: String, val hot: Boolean)

/** 用量页的一行窗口。[exhausted] = 已用满且还没到重置时刻。 */
data class UsageWindowRow(
    val title: String,
    val percent: Int,
    val ratio: Float,
    val tone: ContextTone,
    val resetText: String,
    val exhausted: Boolean,
)

/** 用量页：两行窗口、额度用完的警告（没有为 null）、读数的测得时刻。 */
data class UsagePageModel(val rows: List<UsageWindowRow>, val warning: String?, val updatedText: String)

/** 会话页输入框下面那行（composer-status）：认得的窗口都列，5 小时在前；没有读数返回空表。 */
fun usageBriefsFor(usage: AccountUsage?, nowMs: Long): List<UsageBrief> = knownWindows.mapNotNull { known ->
    val window = usage?.windows?.firstOrNull { it.kind == known.kind } ?: return@mapNotNull null
    // 标红按显示出来的整数判：写着 80% 就是红的
    val percent = effectivePercent(window, nowMs).roundToInt()
    UsageBrief("${known.short} $percent%", hot = usageToneFor(ratioOf(percent.toDouble())) == ContextTone.High)
}

/** 小条取 5 小时窗口，没有就取 7 天；都没有（或还没读数）返回 null = 不显示小条。 */
fun usageChipFor(usage: AccountUsage?, nowMs: Long): UsageChipModel? {
    val windows = usage?.windows ?: return null
    val (known, window) = knownWindows.firstNotNullOfOrNull { k -> windows.firstOrNull { it.kind == k.kind }?.let { k to it } }
        ?: return null
    val percent = effectivePercent(window, nowMs)
    val ratio = ratioOf(percent)
    return UsageChipModel(label = "${known.short} ${percent.roundToInt()}%", ratio = ratio, tone = usageToneFor(ratio))
}

fun usagePageFor(usage: AccountUsage, nowMs: Long, zone: ZoneId): UsagePageModel {
    val rows = knownWindows.mapNotNull { known ->
        usage.windows.firstOrNull { it.kind == known.kind }?.let { known to it }
    }
    val models = rows.map { (known, window) -> rowFor(known, window, nowMs) }
    val warning = rows.firstOrNull { (_, window) -> isExhausted(window, nowMs) }?.let { (known, window) ->
        if (window.resetsAtMs <= 0) {
            "${known.title}额度已用完"
        } else {
            "${known.title}额度已用完，${clockText(window.resetsAtMs, nowMs, zone)} 恢复"
        }
    }
    return UsagePageModel(rows = models, warning = warning, updatedText = updatedText(usage.measuredAtMs, nowMs, zone))
}

private fun rowFor(known: KnownWindow, window: UsageWindow, nowMs: Long): UsageWindowRow {
    val percent = effectivePercent(window, nowMs)
    val ratio = ratioOf(percent)
    return UsageWindowRow(
        title = known.title,
        percent = percent.roundToInt(),
        ratio = ratio,
        tone = usageToneFor(ratio),
        resetText = resetText(window.resetsAtMs, nowMs),
        exhausted = isExhausted(window, nowMs),
    )
}

private fun hasReset(window: UsageWindow, nowMs: Long) = window.resetsAtMs in 1..nowMs

private fun effectivePercent(window: UsageWindow, nowMs: Long): Double =
    if (hasReset(window, nowMs)) 0.0 else window.percentUsed

private fun ratioOf(percent: Double): Float = (percent / 100.0).coerceIn(0.0, 1.0).toFloat()

private fun isExhausted(window: UsageWindow, nowMs: Long) = window.percentUsed >= 100.0 && !hasReset(window, nowMs)

private fun resetText(resetsAtMs: Long, nowMs: Long): String = when {
    resetsAtMs <= 0 -> "重置时间未知"
    resetsAtMs <= nowMs -> "已重置"
    else -> "${durationText(resetsAtMs - nowMs)}后重置"
}

/** 剩余时长：「2 天 10 小时」「1 小时 8 分」「8 分钟」「不到 1 分钟」（向下取整，不夸大剩余）。 */
private fun durationText(ms: Long): String {
    val days = ms / DAY_MS
    val hours = (ms % DAY_MS) / HOUR_MS
    val minutes = (ms % HOUR_MS) / MINUTE_MS
    return when {
        days > 0 -> "$days 天 $hours 小时"
        hours > 0 -> "$hours 小时 $minutes 分"
        minutes > 0 -> "$minutes 分钟"
        else -> "不到 1 分钟"
    }
}

private val clock = DateTimeFormatter.ofPattern("HH:mm")
private val dayClock = DateTimeFormatter.ofPattern("M月d日 HH:mm")

/** 当天只写钟点，别的日子带日期。 */
internal fun clockText(atMs: Long, nowMs: Long, zone: ZoneId): String {
    val at = Instant.ofEpochMilli(atMs).atZone(zone)
    val sameDay = at.toLocalDate() == Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
    return (if (sameDay) clock else dayClock).format(at)
}

private fun updatedText(measuredAtMs: Long, nowMs: Long, zone: ZoneId): String {
    val ago = (nowMs - measuredAtMs).coerceAtLeast(0)
    return when {
        ago < MINUTE_MS -> "刚刚更新"
        ago < HOUR_MS -> "${ago / MINUTE_MS} 分钟前更新"
        ago < DAY_MS -> "${ago / HOUR_MS} 小时前更新"
        else -> "${dayClock.format(Instant.ofEpochMilli(measuredAtMs).atZone(zone))} 更新"
    }
}
