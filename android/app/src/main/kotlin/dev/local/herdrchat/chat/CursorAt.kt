package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.ProjectedCursor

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
 */
fun cursorPlacement(replying: Boolean, blocks: List<DisplayBlock>, live: List<LiveBlock>): CursorAt {
    if (!replying) return CursorAt.None
    val lastLive = live.lastOrNull()
    if (lastLive != null) {
        return when (lastLive.kind) {
            BlockKind.TEXT -> CursorAt.LiveText(lastLive.id)
            BlockKind.USER_INPUT -> CursorAt.Alone
            BlockKind.THINKING, BlockKind.TOOL -> CursorAt.None
        }
    }
    return when (val last = blocks.lastOrNull()) {
        // 末块是工具看的图（message-model 08）：图后面没有字可贴，单独一行
        null, is DisplayBlock.User, is DisplayBlock.Notice, is DisplayBlock.Images -> CursorAt.Alone
        is DisplayBlock.Rich -> CursorAt.Message(last.key)
        is DisplayBlock.Reasoning, is DisplayBlock.Tools -> CursorAt.None
    }
}

/**
 * 新消息模型（message-model 04）光标翻译：由投影层直接给出是否在回复与锚定目标，手机不再自行推断，
 * 只把目标编号对应到屏幕上的渲染项。
 */
fun projectedCursorAt(cursor: ProjectedCursor, blocks: List<DisplayBlock>, live: List<LiveBlock>): CursorAt {
    if (!cursor.replying) return CursorAt.None
    return when (val anchor = cursor.anchor) {
        ProjectedCursor.Anchor.None -> CursorAt.None
        ProjectedCursor.Anchor.Standalone -> CursorAt.Alone
        is ProjectedCursor.Anchor.LiveBlock ->
            if (live.any { it.id == anchor.blockId }) CursorAt.LiveText(anchor.blockId) else CursorAt.None
        is ProjectedCursor.Anchor.Entry ->
            blocks.lastOrNull { it is DisplayBlock.Rich && it.messageId == anchor.entryId }
                ?.let { CursorAt.Message(it.key) }
                ?: CursorAt.None
    }
}
