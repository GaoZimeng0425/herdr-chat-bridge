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
 * 排队的用户输入（[LiveBlock.queued]，回复进行中说的那句）不算末项：Claude 还在写这一轮，光标跟着这一轮走。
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
    return when (val last = blocks.lastOrNull()) {
        null, is DisplayBlock.User -> CursorAt.Alone
        is DisplayBlock.Rich -> CursorAt.Message(last.key)
        is DisplayBlock.Reasoning, is DisplayBlock.Tools -> CursorAt.None
    }
}
