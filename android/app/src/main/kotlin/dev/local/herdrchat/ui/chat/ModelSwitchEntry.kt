package dev.local.herdrchat.ui.chat

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.chat.ModelSwitchController
import dev.local.herdrchat.net.Agent

/**
 * 会话页上的切换入口（model-effort-picker 03 / 04）：返回状态行左边点开弹窗的动作；不能切的会话（不是 Claude Code、
 * 没接切换）为 null。弹窗开着时在这里画。
 */
@Composable
fun modelSwitchEntry(controller: ModelSwitchController?, agent: Agent?, cardWaiting: Boolean): (() -> Unit)? {
    var open by remember(agent?.terminal) { mutableStateOf(false) }
    if (controller == null || agent == null || AgentKind.of(agent.app) != AgentKind.ClaudeCode) return null
    val state = controller.state(agent.terminal)
    LaunchedEffect(state, agent.effort, agent.effortReportedAt, state.unconfirmed) {
        state.effortIs(agent.effort, agent.effortReportedAt)
    }
    if (open) {
        ModelSwitchDrawer(
            controller = controller,
            agent = agent,
            state = state,
            blocked = if (cardWaiting) "有确认卡等着，先处理它再切换。" else null,
            onDismiss = { open = false },
        )
    }
    return { open = true }
}
