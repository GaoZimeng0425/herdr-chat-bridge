package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part

/**
 * 消息内分段（UI 聚合显示的纯逻辑）：text part 独立成段；
 * 连续的 tool parts 聚成一个簇（默认折叠成一行摘要，见 ChatScreen）；
 * 连续的 reasoning parts 合并成一个思考段（text/tool 打断。05 票）。
 */
sealed interface Segment {
    data class Text(val text: String) : Segment
    data class Reasoning(val text: String, val durationMs: Long?) : Segment
    data class Tools(val tools: List<Part.Tool>) : Segment
}

fun segmentParts(parts: List<Part>): List<Segment> {
    val segments = mutableListOf<Segment>()
    var tools: MutableList<Part.Tool>? = null
    var thinking: MutableList<Part.Reasoning>? = null

    fun flushTools() {
        tools?.takeIf { it.isNotEmpty() }?.let { segments += Segment.Tools(it.toList()) }
        tools = null
    }
    fun flushThinking() {
        thinking?.takeIf { it.isNotEmpty() }?.let {
            segments += Segment.Reasoning(
                text = it.joinToString("\n\n") { r -> r.text },
                durationMs = it.mapNotNull { r -> r.durationMs }.takeIf { d -> d.isNotEmpty() }?.sum(),
            )
        }
        thinking = null
    }

    for (part in parts) {
        when (part) {
            is Part.Text -> {
                flushThinking()
                flushTools()
                segments += Segment.Text(part.text)
            }
            is Part.Reasoning -> {
                flushTools()
                (thinking ?: mutableListOf<Part.Reasoning>().also { thinking = it }).add(part)
            }
            is Part.Tool -> {
                flushThinking()
                (tools ?: mutableListOf<Part.Tool>().also { tools = it }).add(part)
            }
        }
    }
    flushThinking()
    flushTools()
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

    /** 思考卡（连续 reasoning 合并，跨消息也合并；text/tool/user 打断。05 票）。
     *  messageId=首条（saveable 锚）、lastMessageId=末条（07 票 turn 耗时锚）。 */
    data class Reasoning(
        override val key: String,
        val messageId: String,
        val text: String,
        val durationMs: Long?,
        val lastMessageId: String = "",
    ) : DisplayBlock

    /** 工具簇（跨消息合并）。lastMessageId=最后加入工具的来源消息（07 票 turn 耗时锚）。 */
    data class Tools(
        override val key: String,
        val tools: List<Part.Tool>,
        val lastMessageId: String = "",
    ) : DisplayBlock
}

fun displayBlocks(messages: List<UiMessage>): List<DisplayBlock> {
    val blocks = mutableListOf<DisplayBlock>()
    var pendingTools: MutableList<Part.Tool>? = null
    var pendingToolsLastMsg: String? = null
    var pendingThinking: MutableList<Segment.Reasoning>? = null
    var pendingThinkingFirstMsg: String? = null
    var pendingThinkingLastMsg: String? = null
    var reasoningSeq = 0

    fun flushTools() {
        val lastMsg = pendingToolsLastMsg
        pendingTools?.takeIf { it.isNotEmpty() }?.let {
            blocks += DisplayBlock.Tools(
                key = "tools:" + it.joinToString(",") { t -> t.toolUseId },
                tools = it.toList(),
                lastMessageId = lastMsg ?: "",
            )
        }
        pendingTools = null
        pendingToolsLastMsg = null
    }

    fun flushThinking() {
        val first = pendingThinkingFirstMsg
        val last = pendingThinkingLastMsg
        pendingThinking?.takeIf { it.isNotEmpty() }?.let {
            blocks += DisplayBlock.Reasoning(
                // seq 保证同消息多段不撞 key；firstMsg 让卡内 rememberSaveable 跨内容追加稳定
                key = "reasoning:$reasoningSeq:${first ?: ""}",
                messageId = first ?: "",
                text = it.joinToString("\n\n") { s -> s.text },
                durationMs = it.mapNotNull { s -> s.durationMs }.takeIf { d -> d.isNotEmpty() }?.sum(),
                lastMessageId = last ?: "",
            )
            reasoningSeq++
        }
        pendingThinking = null
        pendingThinkingFirstMsg = null
        pendingThinkingLastMsg = null
    }

    for (message in messages) {
        if (message.role != "assistant") {
            flushThinking()
            flushTools()
            blocks += DisplayBlock.User(message)
            continue
        }
        for ((segIndex, segment) in segmentParts(message.parts).withIndex()) {
            when (segment) {
                is Segment.Text -> {
                    flushThinking()
                    flushTools()
                    blocks += DisplayBlock.Rich(key = "${message.id}:$segIndex", messageId = message.id, text = segment.text)
                }
                is Segment.Reasoning -> {
                    flushTools()
                    if (pendingThinkingFirstMsg == null) pendingThinkingFirstMsg = message.id
                    pendingThinkingLastMsg = message.id
                    (pendingThinking ?: mutableListOf<Segment.Reasoning>().also { pendingThinking = it }).add(segment)
                }
                is Segment.Tools -> {
                    flushThinking()
                    pendingToolsLastMsg = message.id
                    (pendingTools ?: mutableListOf<Part.Tool>().also { pendingTools = it }).addAll(segment.tools)
                }
            }
        }
    }
    flushThinking()
    flushTools()
    return blocks
}
