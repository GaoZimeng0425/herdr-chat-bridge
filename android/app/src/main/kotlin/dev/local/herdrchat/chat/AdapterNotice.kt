package dev.local.herdrchat.chat

/**
 * 会话页空列表时中间那一句（agent-adapters 01 / 02）：这条会话的内容为什么看不到、要做什么。按适配器状态分三种——
 * 缺省：bridge 里没有这种 agent 的适配器（还没接入）。认得出的种类用显示名，认不出的照 hc 上报的原名点名（它同样没有适配器）；
 * 没报到 / 不可用：有适配器，但这条会话没对上——要做的事按 agent 种类给（[AgentKind.reconnectHint]）。
 *
 * 返回 null = 不属于这几种：内容有人提供（正常），或没上报种类，或是 Claude Code——它的内容不靠适配器状态，旧 bridge 也不带这个字段。
 */
fun adapterNotice(app: String?, adapterState: String?): String? {
    if (adapterState == null) {
        if (app.isNullOrEmpty() || app == AgentKind.ClaudeCode.app) return null
        return "${AgentKind.of(app)?.label ?: app} 还没接入：手机上看不到这条会话的内容"
    }
    // 认不出的种类没有适配器，不会有「没报到 / 不可用」
    val kind = AgentKind.of(app) ?: return null
    return if (adapterState == "ok") null else kind.reconnectHint
}
