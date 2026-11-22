package dev.local.herdrchat.chat

/**
 * Composer 语义（chatv2 01 票）：发送键三态 + 占位符文案 + 已工作计时。
 * 纯函数无 Android 依赖，单测直接钉（对齐 Grouping/Segments 的模块惯例）。
 */

/** 发送键形态：Stop=打断（working 且无草稿可发，或 zcode 进行中）；Send=发送（idle，
 *  或 claude working+有草稿=入队——两端 harness 自带排队，协议零改动）。 */
sealed interface ComposerButton {
    data object Stop : ComposerButton
    data object Send : ComposerButton
}

/** showStop = blocked（禁发但可打断，04 票停靠式）|| working && (zcode || 空草稿)
 * （ZCode 原式 canStop && !hasDraftToSubmit，ConversationComposer.tsx:1453；
 * zcode 首期仅空闲可发，working 恒 Stop）。 */
fun composerButton(
    working: Boolean,
    isZcode: Boolean,
    draftBlank: Boolean,
    blocked: Boolean = false,
): ComposerButton =
    if (blocked || (working && (isZcode || draftBlank))) ComposerButton.Stop else ComposerButton.Send

/** 占位符：zcode 围观最前 > blocked（等待确认，04 票；仍可打字备好下一条；让位
 * failed——按钮是 Stop 打断，重试文案会误导，重试入口在消息列表 Failed 占位上）>
 * 发送失败 > working（计时 + 排队提示合一，决策 2/8）> 默认。elapsed=null（锚缺失）
 * 只显排队提示。 */
fun composerPlaceholder(
    zcodeBusy: Boolean,
    failed: Boolean,
    working: Boolean,
    elapsed: String?,
    blocked: Boolean = false,
): String = when {
    zcodeBusy -> "ZCode 会话进行中…"
    blocked -> "等待确认中…"
    failed -> "发送失败，点发送重试"
    working -> if (elapsed != null) "已工作 $elapsed · 继续输入将排队" else "继续输入将排队…"
    else -> "发一句话…"
}

/** 已工作时长文案：42s / 3m05s / 1h07m。锚缺失（stateSince=0，旧 bridge）→ null；
 * 时钟偏移的未来差夹到 0（服务端锚与手机钟独立）。 */
fun workingElapsed(nowMs: Long, sinceMs: Long): String? {
    if (sinceMs <= 0) return null
    val s = ((nowMs - sinceMs).coerceAtLeast(0)) / 1000
    return when {
        s < 60 -> "${s}s"
        s < 3600 -> "${s / 60}m%02ds".format(s % 60)
        else -> "${s / 3600}h%02dm".format((s % 3600) / 60)
    }
}
