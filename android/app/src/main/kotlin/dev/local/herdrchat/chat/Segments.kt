package dev.local.herdrchat.chat

import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Notice as NoticeValue

/**
 * 消息内分段（UI 聚合显示的纯逻辑）：text part 独立成段；
 * 连续的 tool parts 聚成一个簇（默认折叠成一行摘要，见 ChatScreen）；
 * 连续的 reasoning parts 合并成一个思考段（text/tool 打断。05 票）。
 */
sealed interface Segment {
    data class Text(val text: String) : Segment
    data class Reasoning(val text: String) : Segment
    data class Tools(val tools: List<Part.Tool>) : Segment

    /** 连续的图片（message-model 08）：你粘贴的、工具看的。 */
    data class Images(val refs: List<ImageRef>) : Segment
}

fun segmentParts(parts: List<Part>): List<Segment> {
    val segments = mutableListOf<Segment>()
    var tools: MutableList<Part.Tool>? = null
    var thinking: MutableList<Part.Reasoning>? = null
    var images: MutableList<ImageRef>? = null

    fun flushTools() {
        tools?.takeIf { it.isNotEmpty() }?.let { segments += Segment.Tools(it.toList()) }
        tools = null
    }
    fun flushImages() {
        images?.takeIf { it.isNotEmpty() }?.let { segments += Segment.Images(it.toList()) }
        images = null
    }
    fun flushThinking() {
        thinking?.takeIf { it.isNotEmpty() }?.let {
            segments += Segment.Reasoning(text = it.joinToString("\n\n") { r -> r.text })
        }
        thinking = null
    }

    for (part in parts) {
        when (part) {
            is Part.Text -> {
                flushThinking()
                flushTools()
                flushImages()
                segments += Segment.Text(part.text)
            }
            is Part.Reasoning -> {
                flushTools()
                flushImages()
                (thinking ?: mutableListOf<Part.Reasoning>().also { thinking = it }).add(part)
            }
            is Part.Tool -> {
                flushThinking()
                flushImages()
                (tools ?: mutableListOf<Part.Tool>().also { tools = it }).add(part)
            }
            is Part.Image -> {
                flushThinking()
                flushTools()
                (images ?: mutableListOf<ImageRef>().also { images = it }).add(part.ref)
            }
        }
    }
    flushThinking()
    flushTools()
    flushImages()
    return segments
}

/**
 * 展示块：消息列表压平后的渲染单元（纯逻辑）。
 * Claude Code 一个 turn 常产出连续多条「纯工具」assistant 消息——
 * 连续消息里的工具段跨消息合成一组（用户拍板：多个工具合并成一个块，点开展开）；
 * text 段独立成块，user 消息原样保留（气泡），并打断工具合并。
 */
sealed interface DisplayBlock {
    val key: String

    data class User(val message: UiMessage) : DisplayBlock {
        override val key: String get() = message.id
    }

    data class Rich(override val key: String, val messageId: String, val text: String) : DisplayBlock

    /** 思考块（连续 reasoning 合并，跨消息也合并；text/tool/user 打断。05 票）。
     *  messageId=首条（saveable 锚）、lastMessageId=末条（07 票 turn 耗时锚）。 */
    data class Reasoning(
        override val key: String,
        val messageId: String,
        val text: String,
        val lastMessageId: String = "",
    ) : DisplayBlock

    /** 图片（message-model 08）：工具看的图，独占一块、打断前后工具组的合并。 */
    data class Images(override val key: String, val messageId: String, val refs: List<ImageRef>) : DisplayBlock

    /** 提示行（message-model 06：已压缩上下文 / 打断 / API 出错）：独占一块，打断前后的合并。 */
    data class Notice(override val key: String, val notice: NoticeValue) : DisplayBlock

    /** 工具日志的一组（跨消息合并）。firstMessageId=第一个工具所在的来源消息（message-time 时间签的锚）、
     *  lastMessageId=最后加入工具的来源消息（07 票 turn 耗时锚）。 */
    data class Tools(
        override val key: String,
        val tools: List<Part.Tool>,
        val firstMessageId: String = "",
        val lastMessageId: String = "",
    ) : DisplayBlock
}

/** 这一块开启新的一轮：你说的话，或别的会话 / 队友发来的消息（它同样让 agent 开始干活）。 */
val DisplayBlock.startsTurn: Boolean
    get() = this is DisplayBlock.User || (this is DisplayBlock.Notice && notice.kind == NoticeValue.Kind.PeerMessage)

fun displayBlocks(messages: List<UiMessage>): List<DisplayBlock> {
    val blocks = mutableListOf<DisplayBlock>()
    var pendingTools: MutableList<Part.Tool>? = null
    var pendingToolsFirstMsg: String? = null
    var pendingToolsLastMsg: String? = null
    var pendingThinking: MutableList<Segment.Reasoning>? = null
    var pendingThinkingFirstMsg: String? = null
    var pendingThinkingFirstSeg: Int = 0
    var pendingThinkingLastMsg: String? = null

    fun flushTools() {
        val firstMsg = pendingToolsFirstMsg
        val lastMsg = pendingToolsLastMsg
        pendingTools?.takeIf { it.isNotEmpty() }?.let {
            blocks += DisplayBlock.Tools(
                key = "tools:" + it.joinToString(",") { t -> t.toolUseId },
                tools = it.toList(),
                firstMessageId = firstMsg ?: "",
                lastMessageId = lastMsg ?: "",
            )
        }
        pendingTools = null
        pendingToolsFirstMsg = null
        pendingToolsLastMsg = null
    }

    fun flushThinking() {
        val first = pendingThinkingFirstMsg
        val firstSeg = pendingThinkingFirstSeg
        val last = pendingThinkingLastMsg
        pendingThinking?.takeIf { it.isNotEmpty() }?.let {
            blocks += DisplayBlock.Reasoning(
                // 按首条消息 id + 消息内段序号定 key：前插更早思考消息时不漂移，同消息多段也不撞 key
                key = "reasoning:${first ?: ""}:$firstSeg",
                messageId = first ?: "",
                text = it.joinToString("\n\n") { s -> s.text },
                lastMessageId = last ?: "",
            )
        }
        pendingThinking = null
        pendingThinkingFirstMsg = null
        pendingThinkingFirstSeg = 0
        pendingThinkingLastMsg = null
    }

    for (message in messages) {
        val notice = message.notice
        if (notice != null) {
            flushThinking()
            flushTools()
            blocks += DisplayBlock.Notice(key = message.id, notice = notice)
            continue
        }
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
                    if (pendingThinkingFirstMsg == null) {
                        pendingThinkingFirstMsg = message.id
                        pendingThinkingFirstSeg = segIndex
                    }
                    pendingThinkingLastMsg = message.id
                    (pendingThinking ?: mutableListOf<Segment.Reasoning>().also { pendingThinking = it }).add(segment)
                }
                is Segment.Images -> {
                    flushThinking()
                    flushTools()
                    blocks += DisplayBlock.Images(key = "${message.id}:$segIndex", messageId = message.id, refs = segment.refs)
                }
                is Segment.Tools -> {
                    flushThinking()
                    if (pendingToolsFirstMsg == null) pendingToolsFirstMsg = message.id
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
