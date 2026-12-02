package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveEvent.BlockKind

/** 打字光标画在哪（mods-live-channel 07）。 */
sealed interface CursorAt {
    /** 不画：不在回复，或末项是自带微光的工具卡 / 思考块。 */
    data object None : CursorAt

    /** 贴在这块进行中的正文最后一个字后面。 */
    data class LiveText(val blockId: String) : CursorAt

    /** 贴在这块已落盘的 AI 正文（[DisplayBlock.Rich] 的 key）最后一个字后面。 */
    data class Message(val key: String) : CursorAt

    /** Claude 还没出字（末项是你的话、或列表是空的）：在 AI 的位置单独一行。 */
    data object Alone : CursorAt
}

/**
 * 光标落点（用户 2026-12-02 定「贴正文末尾」，DESIGN.md `streaming-cursor`）：只在回复进行中画；看列表末项——
 * 进行中的块（[shownLiveBlocks] 之后的，排在正式消息之后）有就看它，没有就看正式消息的最后一块。
 *
 * 排队的那句（回复进行中说的：[LiveBlock.queued] 的用户输入块、或 queued 的本地占位）不算末项——Claude 还在写
 * 这一轮，光标跟着这一轮走；跳过它们后若只剩「你的话」可跟（这一轮的正文还没出字），宁可不画，也不把
 * 单独一行的光标画到排队那句下面（2026-12-02 用户报）。
 */
fun cursorPlacement(replying: Boolean, blocks: List<DisplayBlock>, live: List<LiveBlock>): CursorAt {
    if (!replying) return CursorAt.None
    val lastLive = live.lastOrNull { !it.queued }
    if (lastLive != null) {
        return when (lastLive.kind) {
            BlockKind.TEXT -> CursorAt.LiveText(lastLive.id)
            BlockKind.USER_INPUT -> CursorAt.Alone
            BlockKind.THINKING, BlockKind.TOOL -> CursorAt.None
        }
    }
    val settled = blocks.dropLastWhile { it.isQueuedPlaceholder() }
    val queuedAtTail = live.isNotEmpty() || settled.size < blocks.size
    return when (val last = settled.lastOrNull()) {
        null, is DisplayBlock.User -> if (queuedAtTail) CursorAt.None else CursorAt.Alone
        is DisplayBlock.Rich -> CursorAt.Message(last.key)
        is DisplayBlock.Reasoning, is DisplayBlock.Tools -> CursorAt.None
    }
}

/** 回复进行中手机上发出、还没落盘的那句（本地占位带 queued）。 */
private fun DisplayBlock.isQueuedPlaceholder(): Boolean =
    this is DisplayBlock.User && message.queued && message.sendState != null
