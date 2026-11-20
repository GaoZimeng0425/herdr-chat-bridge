package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part

/**
 * 消息内分段（UI 聚合显示的纯逻辑）：text part 独立成段；
 * 连续的 tool parts 聚成一个簇（默认折叠成一行摘要，见 ChatScreen）。
 */
sealed interface Segment {
    data class Text(val text: String) : Segment
    data class Tools(val tools: List<Part.Tool>) : Segment
}

fun segmentParts(parts: List<Part>): List<Segment> {
    val segments = mutableListOf<Segment>()
    var cluster: MutableList<Part.Tool>? = null
    for (part in parts) {
        when (part) {
            is Part.Text -> {
                cluster?.let { if (it.isNotEmpty()) segments += Segment.Tools(it.toList()) }
                cluster = null
                segments += Segment.Text(part.text)
            }
            is Part.Tool -> (cluster ?: mutableListOf<Part.Tool>().also { cluster = it }).add(part)
        }
    }
    cluster?.let { if (it.isNotEmpty()) segments += Segment.Tools(it.toList()) }
    return segments
}

/** 簇是否还有工具在跑（无 result = 未回结果）。 */
val Segment.Tools.running: Boolean
    get() = tools.any { it.result == null }

/** 折叠态摘要：按工具名计数，从多到少（"Bash ×3 · Read ×1"）。 */
fun Segment.Tools.summary(): String =
    tools.groupingBy { it.name }.eachCount()
        .entries.sortedByDescending { it.value }
        .joinToString(" · ") { "${it.key} ×${it.value}" }
