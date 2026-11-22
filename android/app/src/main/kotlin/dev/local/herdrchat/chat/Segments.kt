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

val List<Part.Tool>.running: Boolean
    get() = any { it.result == null }

/** 工具名 → 动词（Claude 工具名；ZCode 工具名不同，null=不计入）。
 *  有序表：动词首次出现的顺序即摘要语序（浏览 → 执行 → 修改）。 */
private val TOOL_VERBS: Map<String, String> = linkedMapOf(
    "Read" to "浏览",
    "Glob" to "浏览",
    "Grep" to "浏览",
    "Bash" to "执行",
    "Edit" to "修改",
    "Write" to "修改",
    "NotebookEdit" to "修改",
)

/** 闭合态摘要：动词化统计「浏览 N · 执行 M · 修改 K」，固定语序、未收录工具不计入；
 *  全不认识兜底「工具 ×N」。 */
fun List<Part.Tool>.summary(): String {
    val counts = groupingBy { TOOL_VERBS[it.name] }.eachCount()
    val text = TOOL_VERBS.values.distinct()
        .filter { counts[it]?.let { count -> count > 0 } == true }
        .joinToString(" · ") { verb -> "$verb ${counts[verb]}" }
    return text.ifEmpty { "工具 ×$size" }
}

/** 组头单行摘要（双态）：运行中=最新一个未回结果工具的摘要（空摘要回落）；全闭合=动词化统计。 */
fun List<Part.Tool>.headline(): String =
    lastOrNull { it.result == null }?.summary?.takeIf { it.isNotBlank() } ?: summary()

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
