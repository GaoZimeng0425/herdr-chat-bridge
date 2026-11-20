package dev.local.herdrchat.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Badge
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.net.Agent

/** agent 列表页：状态徽章 + 标题 + 位置。 */
@Composable
fun AgentsScreen(snapshot: Snapshot, onOpen: (String) -> Unit, onSettings: () -> Unit) {
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Agents", style = MaterialTheme.typography.titleLarge)
            Text(
                when (snapshot.connState) {
                    dev.local.herdrchat.net.BridgeClient.State.Authed -> "已连接"
                    dev.local.herdrchat.net.BridgeClient.State.Connecting -> "连接中…"
                    dev.local.herdrchat.net.BridgeClient.State.Disconnected -> "未连接"
                },
                color = if (snapshot.connState == dev.local.herdrchat.net.BridgeClient.State.Authed)
                    MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
                modifier = Modifier.clickable { onSettings() },
            )
        }
        if (snapshot.agents.isEmpty()) {
            Column(
                Modifier.fillMaxSize().padding(32.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Text(
                    if (snapshot.connState == dev.local.herdrchat.net.BridgeClient.State.Authed) "暂无 agent（Herdr 里没有在跑的 Claude）"
                    else "未连接 bridge，点右上角配置",
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        } else {
            LazyColumn {
                items(snapshot.agents, key = { it.terminal }) { agent ->
                    AgentRow(agent, onClick = { onOpen(agent.terminal) })
                }
            }
        }
    }
}

@Composable
private fun AgentRow(agent: Agent, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Surface(color = stateColor(agent.state).copy(alpha = 0.15f), shape = CircleShape) {
            Text(
                stateLabel(agent.state),
                Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                color = stateColor(agent.state),
                style = MaterialTheme.typography.labelSmall,
            )
        }
        Spacer(Modifier.height(0.dp))
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(agent.title.ifBlank { agent.cwd }, style = MaterialTheme.typography.bodyLarge, maxLines = 1)
            Text(
                listOfNotNull(agent.where.ifBlank { null }, "turn ${agent.turn}").joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (!agent.hasTranscript) {
            Badge { Text("无会话") }
        }
    }
}

fun stateLabel(state: String?): String = when (state) {
    "working" -> "回复中"
    "idle" -> "空闲"
    "done" -> "完成"
    "blocked" -> "待确认"
    "error" -> "出错"
    else -> "—"
}

fun stateColor(state: String?): Color = when (state) {
    "working" -> Color(0xFF1976D2)
    "idle", "done" -> Color(0xFF388E3C)
    "blocked" -> Color(0xFFF57C00)
    "error" -> Color(0xFFD32F2F)
    else -> Color(0xFF9E9E9E)
}
