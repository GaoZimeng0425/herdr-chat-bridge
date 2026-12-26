package dev.local.herdrchat.chat

import java.time.Instant
import java.time.format.DateTimeParseException

/**
 * turn 耗时小签（07 票）：按 user 消息切 turn，turn 内末条 assistant ts − user ts，
 * 挂在 turn 最后一个渲染块（key 与 [displayBlocks] 同源）。「⏱ Ns / ⏱ Xm Ys」，
 * <1s 不标。纯客户端计算，协议零改动；ts 解析失败/缺失（本地占位气泡）安全跳过。
 * working 中的 turn 由渲染层过滤（流式态末块还在变，不叠加）。
 */
fun turnLabels(messages: List<UiMessage>): Map<String, String> {
    val blocks = displayBlocks(messages)
    val tsById = messages.associate { it.id to it.ts }
    val labels = mutableMapOf<String, String>()

    var turnStart: Instant? = null // 无 user 前导的开头块不标
    var i = 0
    while (i < blocks.size) {
        when (val block = blocks[i]) {
            is DisplayBlock.User -> turnStart = parseTs(block.message.ts)
            else -> {
                if (block.startsTurn) {
                    turnStart = parseTs(tsById[block.key].orEmpty())
                    i++
                    continue
                }
                val next = blocks.getOrNull(i + 1)
                val isTurnTail = next?.startsTurn != false
                val start = turnStart
                if (isTurnTail && start != null) {
                    formatLabel(start, parseTs(tsById[messageIdOf(block)] ?: ""))?.let {
                        labels[block.key] = it
                    }
                }
            }
        }
        i++
    }
    return labels
}

private fun messageIdOf(block: DisplayBlock): String? = when (block) {
    is DisplayBlock.Rich -> block.messageId
    is DisplayBlock.Reasoning -> block.lastMessageId.ifBlank { block.messageId }
    is DisplayBlock.Tools -> block.lastMessageId.ifBlank { null }
    is DisplayBlock.User -> block.message.id
    is DisplayBlock.Notice -> null
    is DisplayBlock.Images -> block.messageId
}

/** ISO 8601 时间戳 → 时刻；空或解析不了为 null（耗时签与时间签共用）。 */
internal fun parseTs(ts: String): Instant? = try {
    if (ts.isBlank()) null else Instant.parse(ts)
} catch (_: DateTimeParseException) {
    null
}

private fun formatLabel(start: Instant, end: Instant?): String? {
    if (end == null || !end.isAfter(start)) return null
    val seconds = java.time.Duration.between(start, end).seconds
    if (seconds < 1) return null
    return if (seconds < 60) {
        "⏱ ${seconds}s"
    } else {
        "⏱ ${seconds / 60}m ${seconds % 60}s"
    }
}
