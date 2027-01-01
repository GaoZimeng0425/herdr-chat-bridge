package dev.local.herdrchat.chat

/**
 * 会话页空列表时中间那一句（agent-adapters 01 / 02）：这条会话的内容为什么看不到、要做什么。按适配器状态分——
 * 缺省：bridge 里没有这种 agent 的适配器（还没接入）。认得出的种类用显示名，认不出的照 hc 上报的原名点名（它同样没有适配器）；
 * 没报到 / 不可用：有适配器，但这会儿拿不到这条会话的内容——要做的事按 agent 种类、按这两种状态分别给
 * （[AgentKind.reconnectHint] / [AgentKind.unavailableHint]；不可用目前只有 opencode 出 = 它的本机服务用不了）。
 *
 * 返回 null = 不属于这几种：内容有人提供（正常）、没上报种类、是 Claude Code（它的内容不靠适配器状态，旧 bridge
 * 也不带这个字段），或「版本旧」（[outdatedModsNotice]——那种会话历史照常、实时不完整，不走居中提示，走 Toast）。
 */
fun adapterNotice(app: String?, adapterState: String?): String? {
    if (adapterState == null) {
        if (app.isNullOrEmpty() || app == AgentKind.ClaudeCode.app) return null
        return "${AgentKind.of(app)?.label ?: app} 还没接入：手机上看不到这条会话的内容"
    }
    // 认不出的种类没有适配器，不会有「没报到 / 不可用」；「版本旧」不走居中提示（见 outdatedModsNotice）
    val kind = AgentKind.of(app) ?: return null
    return when (adapterState) {
        "ok", "outdated" -> null
        "unavailable" -> kind.unavailableHint
        else -> kind.reconnectHint
    }
}

/**
 * 「版本旧」的一次性提示（mods-outdated，ChatScreen 进入这类会话时 Toast 一声）：bridge 报到这条会话里的
 * Mods 不是它配套的版本（Mac app 升级 Mods 之前就开着的 Claude 会话）——落盘的行不会实时出现，要用户在那条
 * 会话的终端里 /reload-plugins。只有 Claude Code 出（别的 agent 没有版本问题）；返回 null = 不提示。
 */
fun outdatedModsNotice(app: String?, adapterState: String?): String? {
    if (adapterState != "outdated") return null
    if (app != AgentKind.ClaudeCode.app) return null
    return "这条会话里的 Mods 是旧版，实时内容不完整：在它的终端里敲 /reload-plugins，敲完自动恢复"
}
