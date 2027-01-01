package dev.local.herdrchat.chat

/**
 * 手机认得的三种 agent（agent-adapters 02）：hc 上报的种类名（`Agent.app` 原值）↔ 显示名。
 * 认得出的种类在手机上有自己的小角标、副标题里出显示名、确认卡标题用显示名；认不出的一律不叠、不出。
 *
 * [reconnectHint] = 这条会话「没报到」时会话页提示要做的事（按种类给）；[unavailableHint] = 「不可用」时要做的事
 * （缺省与没报到同一句）。Claude Code 的内容不靠适配器对号，没有这两句。
 */
enum class AgentKind(
    val app: String,
    val label: String,
    val reconnectHint: String?,
    val unavailableHint: String? = reconnectHint,
) {
    ClaudeCode("claude-code", "Claude Code", null),
    Omp("omp", "omp", "这条 omp 会话还没接上：在它的终端里重启 omp 后自动接入"),
    Opencode(
        "opencode", "opencode",
        "这条 opencode 会话还没接上：在 Mac 菜单栏确认装着 opencode 插件（装上后不用重启 opencode、自动接入）",
        // 不可用 = 插件报到了，但 opencode 的本机服务用不了（没开、连不上、口令不对；agent-adapters 11），这条会话的历史拿不到。
        // 服务恢复后 bridge 会自己把这条流收掉让手机重开，所以「重新打开」只是兜底
        "确认 opencode 的本机服务在运行，或重新打开这条会话",
    ),
    ;

    companion object {
        /** 按种类名认；认不出（没上报、或别的 agent）= null。 */
        fun of(app: String?): AgentKind? = entries.firstOrNull { it.app == app }
    }
}
