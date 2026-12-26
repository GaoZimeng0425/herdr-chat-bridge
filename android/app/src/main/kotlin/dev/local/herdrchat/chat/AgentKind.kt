package dev.local.herdrchat.chat

/**
 * 手机认得的三种 agent（agent-adapters 02）：hc 上报的种类名（`Agent.app` 原值）↔ 显示名。
 * 认得出的种类在手机上有自己的小角标、副标题里出显示名、确认卡标题用显示名；认不出的一律不叠、不出。
 *
 * [reconnectHint] = 这条会话「没报到 / 不可用」时会话页提示要做的事（按种类给）；Claude Code 的内容不靠适配器对号，没有这一句。
 */
enum class AgentKind(val app: String, val label: String, val reconnectHint: String?) {
    ClaudeCode("claude-code", "Claude Code", null),
    Omp("omp", "omp", "这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入"),
    Opencode(
        "opencode",
        "opencode",
        "这条 opencode 会话还没接上：在 Mac 菜单栏确认装着 opencode 插件（装上后不用重启 opencode、自动接入）；仍没接上就确认 opencode 的本机服务在运行",
    ),
    ;

    companion object {
        /** 按种类名认；认不出（没上报、或别的 agent）= null。 */
        fun of(app: String?): AgentKind? = entries.firstOrNull { it.app == app }
    }
}
