package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent

/**
 * 会话页上这条会话的状态：harness（头部的 logo）、模型、effort、上下文用量（输入框下面的状态行，composer-status）四样，
 * 缺哪项为 null / 空串。四样都没有时 [sessionStatusFor] 回 null。
 */
data class SessionStatus(
    val kind: AgentKind? = null,
    val model: String = "",
    val effort: String = "",
    val usage: ContextUsage? = null,
)

/** 从一条 agent 算状态行要显示的内容：认不出的 harness 没有 logo（[AgentKind.of]），上下文取不到就没有条（同会话卡的规矩）。 */
fun sessionStatusFor(agent: Agent): SessionStatus? {
    val status = SessionStatus(
        kind = AgentKind.of(agent.app),
        model = agent.model.trim(),
        effort = agent.effort.trim(),
        usage = contextUsageFor(agent.contextUsedTokens, agent.contextWindowTokens),
    )
    return status.takeIf { it.kind != null || it.model.isNotEmpty() || it.effort.isNotEmpty() || it.usage != null }
}
