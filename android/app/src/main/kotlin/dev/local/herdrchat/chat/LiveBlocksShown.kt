package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part

/**
 * 进行中的块里哪些上屏（mods-live-channel 03、05），按投影层给的先后：
 * - 正文：出了字才占位（还没出字的块多出一条块间距）；
 * - 思考：一开始就占位——按现有折叠样式显示「思考中」，逐段变长（本机 Opus 5.5 / Sonnet 5.5 的思考正文
 *   是空的，只有那一行「思考中」）；
 * - 你说的话的占位（message-model 05）：显示为用户消息。手机上刚发、发送请求还没返回的那句还有本地占位，
 *   这期间投影层同文的「发送中」占位先到时不出第二条——一个本地占位只挡一句；请求返回即撤本地占位，之后照投影层的画；
 *   发送失败留着的那句（带重试提示）不挡；
 * - 工具：不在这里画，见 [liveToolMessage]（票 06）。
 */
fun shownLiveBlocks(liveBlocks: List<LiveBlock>, messages: List<UiMessage>): List<LiveBlock> {
    // 还没被挡掉的占位正文；挡掉一句就从这里划掉一份（按块的先后逐个判，所以 filter 里带这个副作用是有意的）
    val unmatched = messages
        .filter { it.role == "user" && it.sendState == SendState.Sending }
        .map { saidText(it.parts) }
        .toMutableList()
    return liveBlocks.filter { block ->
        when (block.kind) {
            LiveBlockKind.TEXT -> block.text.isNotEmpty()
            LiveBlockKind.THINKING -> true
            LiveBlockKind.USER_INPUT -> block.text.isNotBlank() && !unmatched.remove(block.text.trim())
            LiveBlockKind.TOOL -> false
        }
    }
}

/** 进行中区域按画的位置分两段：Claude 的进行中块（光标贴着它们）与你说的话的占位。 */
data class LiveSplit(val reply: List<LiveBlock>, val placeholders: List<LiveBlock>)

/**
 * 你说的话的占位（message-model 05，发送中 / 等待中）永远画在最后——Claude 正在写的块、单独一行的光标之后
 * （DESIGN.md `user-bubble-waiting`）。
 */
fun splitPlaceholders(live: List<LiveBlock>): LiveSplit {
    val (placeholders, reply) = live.partition { it.kind == LiveBlockKind.USER_INPUT }
    return LiveSplit(reply, placeholders)
}

/** 进行中的工具调用的调用号前缀：临时块 id 前面加上它，与正式调用号（`toolu_…` / `repl_…`）分开。 */
private const val LIVE_TOOL_PREFIX = "live:"

/** 进行中的工具卡拼成的那条消息的编号（只用于分组，不进消息列表）。 */
private const val LIVE_TOOLS_MESSAGE_ID = "live:tools"

/**
 * 进行中的工具卡（mods-live-channel 06）：按开始的先后拼成一条「还没落盘」的助手消息，接在正式消息后面一起分组——
 * 同一次回复里连续的工具调用照「跨消息合成一簇」规则与已落盘的并成一组（[displayBlocks]）；正文隔开就另起一组。
 * 卡片上是名称与一句话说明、没有结果（进行中）；落盘后投影层整段重设撤块、历史追加正式的那张，结果随按编号改一条回填。
 * 没有工具块时为 null。
 */
fun liveToolMessage(liveBlocks: List<LiveBlock>): UiMessage? {
    val tools = liveBlocks.filter { it.kind == LiveBlockKind.TOOL }.map {
        Part.Tool(toolUseId = LIVE_TOOL_PREFIX + it.id, name = it.toolName, summary = it.summary)
    }
    return if (tools.isEmpty()) null else UiMessage(id = LIVE_TOOLS_MESSAGE_ID, role = "assistant", ts = "", parts = tools)
}

/** 这次工具调用还在跑（来自 [liveToolMessage]，不是已落盘的）。 */
fun isLiveTool(tool: Part.Tool): Boolean = tool.toolUseId.startsWith(LIVE_TOOL_PREFIX)

/** 一条用户消息说的话：文字段拼起来、去掉首尾空白（挡重复的占位按它比；服务端的正文按历史口径剥过、去了首尾空白）。 */
internal fun saidText(parts: List<Part>): String =
    parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }.trim()

/**
 * 是否在消息列表末尾展示统一的「等待回复…」微光行。
 *
 * 「优先光标」（用户 2026-12-02 定）：打字光标（mods-live-channel 07）是「Claude 在回复」的主表达——
 * 只要光标在画（[cursorShown]），这一行一律不出现。「还在不在回复」以投影层给的 [replying] 为准（一轮结束 /
 * 被打断后即使会话状态还没翻回 idle，也不再挂等待行）。
 *
 * 其余规则：
 * - 有挂起确认卡（此时在等用户操作）→ 否；
 * - 已有进行中的实时反馈（思考中 / 正在跑的工具 / 已出字的进行中正文）→ 否；
 * - 末条用户消息发送失败（气泡已有红色重试提示）→ 否；
 * - 发送在途（Sending）、你说的话的占位（USER_INPUT）→ 是，不看 [replying]：
 *   刚点发送那一刻投影层还没报在回复，这一两秒的空档正是要靠这一行填上；
 * - 以上都不是：仍在回复（光标没地方贴，例如锚定还没落到屏幕上）且末块不是刚落盘的 AI 正文 → 是。
 */
fun showWaitingReply(
    replying: Boolean,
    cursorShown: Boolean,
    hasPendingPrompt: Boolean,
    blocks: List<DisplayBlock>,
    liveBlocks: List<LiveBlock>,
): Boolean {
    if (cursorShown) return false
    if (hasPendingPrompt) return false
    if (liveBlocks.any { it.kind == LiveBlockKind.THINKING || it.kind == LiveBlockKind.TOOL }) return false
    if (liveBlocks.any { it.kind == LiveBlockKind.TEXT && it.text.isNotEmpty() }) return false
    val lastBlock = blocks.lastOrNull()
    if (lastBlock is DisplayBlock.Tools && lastBlock.tools.any { it.result == null }) return false
    if (lastBlock is DisplayBlock.Reasoning) return false
    if (lastBlock is DisplayBlock.User && lastBlock.message.sendState == SendState.Failed) return false
    if (blocks.any { it is DisplayBlock.User && it.message.sendState == SendState.Sending }) return true
    if (liveBlocks.any { it.kind == LiveBlockKind.USER_INPUT && it.text.isNotBlank() }) return true
    return replying && lastBlock !is DisplayBlock.Rich
}
