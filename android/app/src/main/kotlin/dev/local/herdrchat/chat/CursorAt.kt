package dev.local.herdrchat.chat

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
 * 光标落点（message-model 04，DESIGN.md `streaming-cursor`）：由投影层直接给出是否在回复与锚定目标，手机不自行推断，
 * 只把目标编号对应到屏幕上的渲染项；目标不在屏幕上时不画。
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
