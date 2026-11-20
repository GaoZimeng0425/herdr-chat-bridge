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
    get() = tools.running

/** 折叠态摘要：按工具名计数，从多到少（"Bash ×3 · Read ×1"）。 */
fun Segment.Tools.summary(): String = tools.summary()

val List<Part.Tool>.running: Boolean
    get() = any { it.result == null }

fun List<Part.Tool>.summary(): String =
    groupingBy { it.name }.eachCount()
        .entries.sortedByDescending { it.value }
        .joinToString(" · ") { "${it.key} ×${it.value}" }

/**
 * 展示块：消息列表压平后的渲染单元（纯逻辑）。
 * Claude Code 一个 turn 常产出连续多条「纯工具」assistant 消息——
 * 连续消息里的工具段跨消息合成一簇（用户拍板：多个工具合并成一个块，点开展开）；
 * text 段独立成块，user 消息原样保留（气泡），并打断工具合并。
 */
sealed interface DisplayBlock {
    val key: String

    data class User(val message: UiMessage) : DisplayBlock {
        override val key: String get() = message.id
    }

    data class Rich(override val key: String, val messageId: String, val text: String) : DisplayBlock

    data class Tools(override val key: String, val tools: List<Part.Tool>) : DisplayBlock
}

fun displayBlocks(messages: List<UiMessage>): List<DisplayBlock> {
    val blocks = mutableListOf<DisplayBlock>()
    var pendingTools: MutableList<Part.Tool>? = null

    fun flushTools() {
        pendingTools?.takeIf { it.isNotEmpty() }?.let {
            blocks += DisplayBlock.Tools(
                key = "tools:" + it.joinToString(",") { t -> t.toolUseId },
                tools = it.toList(),
            )
        }
        pendingTools = null
    }

    for (message in messages) {
        if (message.role != "assistant") {
            flushTools()
            blocks += DisplayBlock.User(message)
            continue
        }
        for ((segIndex, segment) in segmentParts(message.parts).withIndex()) {
            when (segment) {
                is Segment.Text -> {
                    flushTools()
                    blocks += DisplayBlock.Rich(key = "${message.id}:$segIndex", messageId = message.id, text = segment.text)
                }
                is Segment.Tools -> (pendingTools ?: mutableListOf<Part.Tool>().also { pendingTools = it }).addAll(segment.tools)
            }
        }
    }
    flushTools()
    return blocks
}
