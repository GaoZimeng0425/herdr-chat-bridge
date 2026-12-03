package dev.local.herdrchat.chat

import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.Part

/**
 * 进行中的块里哪些上屏（mods-live-channel 03、05），按开始的先后：
 * - 正文：出了字才占位（还没出字的块多出一条块间距）；
 * - 思考：一开始就占位——按现有折叠样式显示「思考中」，逐段变长（本机 Opus 5.5 / Sonnet 5.5 的思考正文
 *   是空的，只有那一行「思考中」）；
 * - 你发的话：立刻显示为用户消息。手机上刚发的那句已经有本地占位（发送中 / 已发出），同文本的用户输入块
 *   不再出第二条——一个占位只挡一句；落盘后由既有规则（同文本替换最早一条占位）换成正式的；
 * - 工具：不在这里画，见 [liveToolMessage]（票 06）。
 */
fun shownLiveBlocks(liveBlocks: List<LiveBlock>, messages: List<UiMessage>): List<LiveBlock> {
    // 还没被挡掉的占位正文；挡掉一句就从这里划掉一份（按块的先后逐个判，所以 filter 里带这个副作用是有意的）
    val unmatched = messages
        .filter { it.role == "user" && it.sendState != null }
        .map { saidText(it.parts) }
        .toMutableList()
    return liveBlocks.filter { block ->
        when (block.kind) {
            BlockKind.TEXT -> block.text.isNotEmpty()
            BlockKind.THINKING -> true
            BlockKind.USER_INPUT -> block.text.isNotBlank() && !unmatched.remove(block.text.trim())
            BlockKind.TOOL -> false
        }
    }
}

/** 进行中区域按画的位置分两段：Claude 的进行中块（光标贴着它们）与你说的话的占位。 */
data class LiveSplit(val reply: List<LiveBlock>, val placeholders: List<LiveBlock>)

/**
 * 新消息模型（message-model 05）：你说的话的占位（发送中 / 等待中）永远画在最后——Claude 正在写的块、单独一行的光标之后
 * （DESIGN.md `user-bubble-waiting`）。旧路的用户输入块照开始的先后，不拆。
 */
fun splitPlaceholders(live: List<LiveBlock>, projected: Boolean): LiveSplit {
    if (!projected) return LiveSplit(live, emptyList())
    val (placeholders, reply) = live.partition { it.kind == BlockKind.USER_INPUT }
    return LiveSplit(reply, placeholders)
}

/** 进行中的工具调用的调用号前缀：临时块 id 前面加上它，与正式调用号（`toolu_…` / `repl_…`）分开。 */
private const val LIVE_TOOL_PREFIX = "live:"

/** 进行中的工具卡拼成的那条消息的编号（只用于分组，不进消息列表）。 */
private const val LIVE_TOOLS_MESSAGE_ID = "live:tools"

/**
 * 进行中的工具卡（mods-live-channel 06）：按开始的先后拼成一条「还没落盘」的助手消息，接在正式消息后面一起分组——
 * 同一次回复里连续的工具调用照「跨消息合成一簇」规则与已落盘的并成一组（[displayBlocks]）；正文隔开就另起一组。
 * 卡片上是名称与一句话说明、没有结果（进行中）；落盘后由 commit 撤块、正式的那张接上，结果随工具结果那一行回填。
 * 没有工具块时为 null。
 */
fun liveToolMessage(liveBlocks: List<LiveBlock>): UiMessage? {
    val tools = liveBlocks.filter { it.kind == BlockKind.TOOL }.map {
        Part.Tool(toolUseId = LIVE_TOOL_PREFIX + it.id, name = it.toolName, summary = it.summary)
    }
    return if (tools.isEmpty()) null else UiMessage(id = LIVE_TOOLS_MESSAGE_ID, role = "assistant", ts = "", parts = tools)
}

/** 这次工具调用还在跑（来自 [liveToolMessage]，不是已落盘的）。 */
fun isLiveTool(tool: Part.Tool): Boolean = tool.toolUseId.startsWith(LIVE_TOOL_PREFIX)

/**
 * 一条用户消息说的话：文字段拼起来、去掉首尾空白。「同文本」一律按它比——挡住重复的用户输入块（这里）与
 * 正式消息替换本地占位（[ChatStore]）用同一个口径；服务端的正文按历史口径剥过、去了首尾空白。
 */
internal fun saidText(parts: List<Part>): String =
    parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }.trim()

/**
 * 是否在消息列表末尾展示统一的「等待回复…」微光行。
 *
 * 「优先光标」（用户 2026-12-02 定）：打字光标（mods-live-channel 07）是「Claude 在回复」的主表达——
 * 只要光标在画（[cursorShown]），这一行一律不出现。装了 Mods 的会话光标靠 Mods 的「说完了」亮灭，
 * 所以这种会话里「还在不在回复」以 [replying] 为准（一轮结束 / 被打断后即使会话状态还没翻回 idle，
 * 也不再挂等待行）；没装 Mods（[modsConnected] 非 true）没有这个信号、光标也永远不会亮，退回按会话
 * 状态 [working] 推断——这一行就是那条会话唯一的等待表达。
 *
 * 其余规则：
 * - 有挂起确认卡（此时在等用户操作）→ 否；
 * - 已有进行中的实时反馈（思考中 / 正在跑的工具 / 已出字的进行中正文）→ 否；
 * - 末条用户消息发送失败（气泡已有红色重试提示）→ 否；
 * - 发送在途（Sending）、已发出等回声（Sent）、刚收到用户输入块（USER_INPUT）→ 是，不看会话状态：
 *   刚点发送那一刻 hc 的状态还没翻成 working，这一两秒的空档正是要靠这一行填上；
 * - 以上都不是：这条会话仍在回复（见上）且末块不是刚落盘的 AI 正文 → 是。
 */
fun showWaitingReply(
    working: Boolean,
    replying: Boolean,
    cursorShown: Boolean,
    hasPendingPrompt: Boolean,
    blocks: List<DisplayBlock>,
    liveBlocks: List<LiveBlock>,
    modsConnected: Boolean?,
): Boolean {
    if (cursorShown) return false
    if (hasPendingPrompt) return false
    if (liveBlocks.any { it.kind == BlockKind.THINKING || it.kind == BlockKind.TOOL }) return false
    if (liveBlocks.any { it.kind == BlockKind.TEXT && it.text.isNotEmpty() }) return false
    val lastBlock = blocks.lastOrNull()
    if (lastBlock is DisplayBlock.Tools && lastBlock.tools.any { it.result == null }) return false
    if (lastBlock is DisplayBlock.Reasoning) return false
    if (lastBlock is DisplayBlock.User && lastBlock.message.sendState == SendState.Failed) return false
    if (blocks.any { it is DisplayBlock.User && it.message.sendState == SendState.Sending }) return true
    // 已发出、等流上的正式消息来替换：装了 Mods 才等得到（没装 Mods 的会话不会有回声，不能一直挂着）
    if (modsConnected != false && blocks.any { it is DisplayBlock.User && it.message.sendState == SendState.Sent }) return true
    if (liveBlocks.any { it.kind == BlockKind.USER_INPUT && it.text.isNotBlank() }) return true
    // 装了 Mods：以 Mods 的信号为准；没装 / 未知：没有信号，按会话状态推断
    val replyingNow = if (modsConnected == true) replying else working
    return replyingNow && lastBlock !is DisplayBlock.Rich
}
