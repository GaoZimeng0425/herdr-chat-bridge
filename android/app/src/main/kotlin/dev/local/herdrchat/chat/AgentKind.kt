package dev.local.herdrchat.chat

/**
 * 手机认得的三种 agent（agent-adapters 02）：hc 上报的种类名（`Agent.app` 原值）↔ 显示名。
 * 认得出的种类在手机上有自己的小角标、副标题里出显示名、确认卡标题用显示名；认不出的一律不叠、不出。
 */
enum class AgentKind(val app: String, val label: String) {
    ClaudeCode("claude-code", "Claude Code"),
    Omp("omp", "omp"),
    Opencode("opencode", "opencode"),
    ;

    companion object {
        /** 按种类名认；认不出（没上报、或别的 agent）= null。 */
        fun of(app: String?): AgentKind? = entries.firstOrNull { it.app == app }
    }
}
