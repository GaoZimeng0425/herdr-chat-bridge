package dev.local.herdrchat.net

import herdr.chat.v1.Bridge
import herdr.chat.v1.appendOrNull
import herdr.chat.v1.promptOrNull
import herdr.chat.v1.resetOrNull
import herdr.chat.v1.snapshotOrNull
import herdr.chat.v1.updateOrNull
import herdr.chat.v1.updatedOrNull

/**
 * proto ↔ 渲染模型的唯一换算点（06 票）。纯函数、无 Android 依赖，单测直接钉。
 * 枚举一律转 UI 既有的字符串语义（Grouping/Common 按 "idle"/"working"/… 匹配）：
 * AgentState.UNSPECIFIED → null（无状态，WS 时代同语义）。
 */
object ProtoMapping {

    fun agent(a: Bridge.Agent): Agent = Agent(
        terminal = a.terminal,
        title = a.title,
        where = a.where,
        space = a.space,
        cwd = a.cwd,
        app = a.app,
        source = if (a.source == Bridge.Source.SOURCE_ZCODE) "zcode" else "claude",
        state = agentState(a.state),
        stateSince = a.stateSince,
        turn = a.turn.toLong(),
        hasTranscript = a.withTranscript,
        pinned = a.pinned,
        helpers = a.helpers.toLong(),
        seen = a.seen.toLong(),
        index = if (a.hasIndex()) a.index else null,
    )

    fun space(s: Bridge.Space): Space = Space(
        name = s.name,
        terminals = s.terminals.toLong(),
        agents = s.agents.toLong(),
        hottest = agentState(s.hottest),
    )

    fun chatMessage(m: Bridge.ChatMessage): ChatMessage = ChatMessage(
        id = m.id,
        terminal = m.terminal,
        role = if (m.role == Bridge.Role.ROLE_ASSISTANT) "assistant" else "user",
        ts = m.ts,
        parts = m.partsList.mapNotNull { p ->
            when (p.kindCase) {
                Bridge.Part.KindCase.TEXT -> Part.Text(p.text)
                Bridge.Part.KindCase.TOOL -> Part.Tool(
                    toolUseId = p.tool.toolUseId,
                    name = p.tool.name,
                    summary = p.tool.summary,
                    result = if (p.tool.hasResult()) ToolResult(p.tool.result.ok, p.tool.result.preview) else null,
                    providerExecuted = p.tool.hasProviderExecuted() && p.tool.providerExecuted,
                )
                Bridge.Part.KindCase.REASONING -> Part.Reasoning(
                    text = p.reasoning.text,
                    durationMs = if (p.reasoning.hasDurationMs()) p.reasoning.durationMs else null,
                )
                else -> null // 未知形态跳过不崩（易碎逻辑纪律）
            }
        },
        // optional：缺省与显式 false 都归 false（00 票）
        queued = m.hasQueued() && m.queued,
    )

    fun prompt(p: Bridge.ChatPrompt, terminal: String): Prompt = Prompt(
        terminal = terminal,
        screen = p.screen,
        options = p.optionsList.map { PromptOption(it.label, it.keysList) },
    )

    /** Watch 流事件；形状不认识的事件返回 null（上层记日志跳过——易碎逻辑跳不崩）。 */
    fun watchEvent(ev: Bridge.AgentEvent): BridgeEvent? = when {
        ev.snapshotOrNull != null -> BridgeEvent.AgentsSnapshot(
            agents = ev.snapshot.agentsList.map(::agent),
            spaces = ev.snapshot.spacesList.map(::space),
        )
        ev.updatedOrNull != null -> BridgeEvent.AgentUpdated(agent(ev.updated))
        ev.hasGone() -> BridgeEvent.AgentGone(ev.gone)
        else -> null
    }

    /** Open 流事件（terminal 由流上下文提供，proto 事件里不带）。 */
    fun chatEvent(ev: Bridge.ChatEvent, terminal: String): BridgeEvent? = when {
        ev.snapshotOrNull != null -> BridgeEvent.ChatSnapshot(
            terminal = terminal,
            messages = ev.snapshot.messagesList.map(::chatMessage),
            more = ev.snapshot.more,
        )
        ev.appendOrNull != null -> BridgeEvent.ChatAppended(terminal, chatMessage(ev.append))
        ev.updateOrNull != null -> BridgeEvent.ChatUpdated(terminal, chatMessage(ev.update))
        ev.resetOrNull != null -> BridgeEvent.ChatReset(terminal)
        ev.promptOrNull != null -> BridgeEvent.PromptShown(prompt(ev.prompt, terminal))
        else -> null
    }

    private fun agentState(s: Bridge.AgentState): String? = when (s) {
        Bridge.AgentState.AGENT_STATE_IDLE -> "idle"
        Bridge.AgentState.AGENT_STATE_WORKING -> "working"
        Bridge.AgentState.AGENT_STATE_DONE -> "done"
        Bridge.AgentState.AGENT_STATE_BLOCKED -> "blocked"
        Bridge.AgentState.AGENT_STATE_ERROR -> "error"
        Bridge.AgentState.AGENT_STATE_UNSPECIFIED,
        Bridge.AgentState.UNRECOGNIZED,
        -> null
    }
}
