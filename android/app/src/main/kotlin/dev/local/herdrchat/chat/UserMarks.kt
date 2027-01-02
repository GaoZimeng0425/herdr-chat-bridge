package dev.local.herdrchat.chat

import dev.local.herdrchat.net.BridgeEvent
import kotlin.math.min

/**
 * 指示条上的一条：一句你说过的话。[index] = 它在消息列表里的下标，会随翻页挪动，认它用 [key]；
 * null = 还没载入（排在已载入的之前），要先把历史补到它才跳得过去。
 */
data class UserMark(val index: Int?, val key: String, val text: String)

/** 浮出来与读屏最多带这么多字：只是认出是哪一句，界面上还按一行截断。 */
private const val MARK_TEXT_LIMIT = 60

/** 只从话的前这么多字里压出开头：流式写着回复时整列每来一段重算一次。 */
private const val MARK_TEXT_SOURCE = MARK_TEXT_LIMIT * 4

private val Blanks = Regex("\\s+")

/** 消息列表里真正是你说的话（打字、语音）。队友消息、任务结果、定时、系统提示在投影层就不是用户气泡。 */
fun userMarks(blocks: List<DisplayBlock>): List<UserMark> = blocks.mapIndexedNotNull { index, block ->
    (block as? DisplayBlock.User)?.let { UserMark(index, block.key, opening(saidText(it.message.parts))) }
}

/** 更早、还没载入的那些话（打开会话时 Mac 给的目录），排在 [userMarks] 之前。 */
fun earlierMarks(said: List<BridgeEvent.SaidMark>): List<UserMark> = said.map { UserMark(null, it.id, opening(it.opening)) }

/** 还没落盘的那几句（发送中 / 等待中的占位）：排在列表末尾，从 [firstIndex] 起。[keyOf] = 它们在列表里的 key。 */
fun placeholderMarks(placeholders: List<LiveBlock>, firstIndex: Int, keyOf: (LiveBlock) -> String): List<UserMark> =
    placeholders.mapIndexed { offset, block -> UserMark(firstIndex + offset, keyOf(block), opening(block.text.trim())) }

private fun opening(said: String): String {
    val line = said.trimStart().take(MARK_TEXT_SOURCE).replace(Blanks, " ").trimEnd()
    return line.take(MARK_TEXT_LIMIT).ifEmpty { "图片" }
}

/** 可视范围顶上那一行（列表第 [topIndex] 项）属于第几句话；开头那段没有问话的（翻页只载到半轮）算给还没载入的最后一句，没有就算给第一句。 */
fun markAt(marks: List<UserMark>, topIndex: Int): Int =
    marks.indexOfLast { it.index == null || it.index <= topIndex }.coerceAtLeast(0)

/** 摆法：每条占 [spacing] 高（整像素：带小数的逐条进位，排满时最后一条会被挤没），一次摆 [shown] 条。 */
data class RailFit(val spacing: Int, val shown: Int)

/**
 * [count] 条摆进 [available] 这么高：先按 [preferred] 排，放不下就压，压到 [tightest] 还放不下就只摆一段。
 * 不到两条、或地方小得摆不下两条，不摆（null）。单位都是像素。
 */
fun railFit(count: Int, available: Float, preferred: Int, tightest: Int): RailFit? {
    val capacity = (available / tightest).toInt()
    return when {
        count < 2 || capacity < 2 -> null
        count > capacity -> RailFit(tightest, capacity)
        else -> RailFit(min(preferred, (available / count).toInt()), count)
    }
}

/** 只摆得下一段时从第几条摆起：[current] 尽量在中间。 */
fun railStart(current: Int, count: Int, shown: Int): Int = (current - shown / 2).coerceIn(0, count - shown)

/** 按着滑的时候从第几条摆起：停在按下时的 [from]，手指滑出带外（[at] 不在这一段里）才跟着挪。 */
fun railStartHeld(from: Int, at: Int, count: Int, shown: Int): Int =
    from.coerceIn((at - shown + 1).coerceAtLeast(0), at).coerceAtMost(count - shown)

/** 两头由淡到实的那几条。 */
private const val RAIL_FADE_STEPS = 4

/** 摆着的第 [position] 条有多实：外面还有没摆出来的那一头，越靠边越淡。 */
fun railFade(position: Int, start: Int, shown: Int, count: Int): Float {
    val fromTop = if (start > 0) position + 1 else RAIL_FADE_STEPS
    val fromBottom = if (start + shown < count) shown - position else RAIL_FADE_STEPS
    return minOf(fromTop, fromBottom, RAIL_FADE_STEPS) / RAIL_FADE_STEPS.toFloat()
}
