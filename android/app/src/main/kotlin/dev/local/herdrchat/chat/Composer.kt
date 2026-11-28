package dev.local.herdrchat.chat

/**
 * Composer 语义（chatv2 01 票）：发送键三态 + 占位符文案 + 已工作计时。
 * 纯函数无 Android 依赖，单测直接钉（对齐 Grouping/Segments 的模块惯例）。
 * zcode 门控参数已随 zcode 支持移除（2026-11-23）。
 */

/** 发送键形态：Stop=打断（working 且无草稿可发）；Send=发送（idle，或
 *  working+有草稿=入队——harness 自带排队，协议零改动）。 */
sealed interface ComposerButton {
    data object Stop : ComposerButton
    data object Send : ComposerButton
}

/** showStop = working && 空草稿。挂起确认时输入栏被确认卡盖住不显示（stateless-bridge 11
 *  用户拍板），所以这里没有 blocked 分支。 */
fun composerButton(working: Boolean, draftBlank: Boolean): ComposerButton =
    if (working && draftBlank) ComposerButton.Stop else ComposerButton.Send

/** 占位符：发送失败 > working（计时 + 排队提示合一，决策 2/8）> 默认。
 *  elapsed=null（锚缺失）只显排队提示。默认文案带 `/` 命令入口——输入栏上方的
 *  引导胶囊已撤（2026-11-28 真机反馈），这是入口的唯一常驻提示。 */
fun composerPlaceholder(failed: Boolean, working: Boolean, elapsed: String?): String = when {
    failed -> "发送失败，点发送重试"
    working -> if (elapsed != null) "已工作 $elapsed · 继续输入将排队" else "继续输入将排队…"
    else -> "发一句话 · 输入 / 选命令"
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
