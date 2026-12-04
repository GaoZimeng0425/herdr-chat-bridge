package dev.local.herdrchat.chat

/**
 * 会话页空列表时中间那一句（agent-adapters 01 / 02）：这条会话的内容为什么看不到、要做什么。按适配器状态分三种——
 * 缺省：bridge 里没有这种 agent 的适配器（还没接入）；
 * 没报到 / 不可用：有适配器，但这条会话没对上——要做的事按 agent 种类给（omp 重启 omp；opencode 确认本机服务在运行或重开会话）。
 *
 * 返回 null = 不属于这几种：内容有人提供（正常），或认不出种类，或是 Claude Code——它的内容不靠适配器状态，旧 bridge 也不带这个字段。
 */
fun adapterNotice(app: String?, adapterState: String?): String? {
    val kind = AgentKind.of(app) ?: return null
    if (kind == AgentKind.ClaudeCode || adapterState == "ok") return null
    if (adapterState == null) return "${kind.label} 还没接入：手机上看不到这条会话的内容"
    return when (kind) {
        AgentKind.Omp -> "这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入"
        AgentKind.Opencode -> "这条 opencode 会话还没接上：确认 opencode 的本机服务在运行，或重开这条会话"
        AgentKind.ClaudeCode -> null
    }
}
