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
 * - 工具：票 06 再画。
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

/**
 * 一条用户消息说的话：文字段拼起来、去掉首尾空白。「同文本」一律按它比——挡住重复的用户输入块（这里）与
 * 正式消息替换本地占位（[ChatStore]）用同一个口径；服务端的正文按历史口径剥过、去了首尾空白。
 */
internal fun saidText(parts: List<Part>): String =
    parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }.trim()
