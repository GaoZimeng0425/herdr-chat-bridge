package dev.local.herdrchat.chat

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * 每一块的时间签（message-time，规格 `.scratch/message-time/spec.md`）：块靠到它那条消息的 [UiMessage.ts]
 * （协议 ProjectedEntry.ts = 这一条第一行的时间戳，只用于显示）→ 写法见 [timeLabel]。
 * 没有 ts 的块（进行中的块、手机自己临时显示的那句）不在返回里。纯函数，与 [turnLabels] 同一个缝、同用 [displayBlocks]。
 */
fun blockTimeLabels(
    messages: List<UiMessage>,
    nowMs: Long = System.currentTimeMillis(),
    zone: ZoneId = ZoneId.systemDefault(),
): Map<String, String> {
    val tsById = messages.associate { it.id to it.ts }
    val labels = mutableMapOf<String, String>()
    for (block in displayBlocks(messages)) {
        // 块靠到哪条消息：用户气泡 / 正文 / 思考 / 图片 / 提示行 = 自己那条；工具组 = 第一个工具所在的那条（开始时间）
        val sourceId = when (block) {
            is DisplayBlock.User -> block.message.id
            is DisplayBlock.Rich -> block.messageId
            is DisplayBlock.Reasoning -> block.messageId
            is DisplayBlock.Images -> block.messageId
            is DisplayBlock.Tools -> block.firstMessageId
            is DisplayBlock.Notice -> block.key
        }
        timeLabel(tsById[sourceId].orEmpty(), nowMs, zone)?.let { labels[block.key] = it }
    }
    return labels
}

private val clockOfDay: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm")
private val dayInYear: DateTimeFormatter = DateTimeFormatter.ofPattern("M月d日")
private val fullDate: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy年M月d日")

/**
 * 一个时间戳（ISO 8601）的写法，按 [zone] 与「现在」[nowMs] 分档：今天「14:02」、昨天「昨天 23:50」、
 * 今年更早「12月18日 03:12」、不是今年「2025年12月18日 03:12」。空或解析不了为 null（不出签）。
 */
fun timeLabel(ts: String, nowMs: Long, zone: ZoneId): String? {
    val at = parseTs(ts)?.atZone(zone) ?: return null
    val today = Instant.ofEpochMilli(nowMs).atZone(zone).toLocalDate()
    val day = at.toLocalDate()
    val prefix = when {
        day == today -> ""
        day == today.minusDays(1) -> YESTERDAY
        day.year == today.year -> dayInYear.format(at) + " "
        else -> fullDate.format(at) + " "
    }
    return prefix + clockOfDay.format(at)
}

private const val YESTERDAY = "昨天 "
