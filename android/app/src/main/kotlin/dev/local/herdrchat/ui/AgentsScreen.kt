package dev.local.herdrchat.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.AgentGroup
import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.chat.indexGroups
import dev.local.herdrchat.chat.spaceGroups
import dev.local.herdrchat.net.Agent

enum class ListView { Inbox, Index, Spaces }

/** agent 列表页：三视图（Inbox=Pinned+状态分组 / Index=看板 / Spaces=空间）+ 长按分类。 */
@Composable
fun AgentsScreen(
    snapshot: Snapshot,
    view: ListView,
    onView: (ListView) -> Unit,
    onOpen: (String) -> Unit,
    onSettings: () -> Unit,
    onSetIndex: (String, String?) -> Unit,
) {
    var classifyTarget by remember { mutableStateOf<String?>(null) }
    val groups: List<AgentGroup> = when (view) {
        ListView.Inbox -> inboxGroups(snapshot.agents)
        ListView.Index -> indexGroups(snapshot.agents)
        ListView.Spaces -> spaceGroups(snapshot.agents)
    }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(view.name, style = MaterialTheme.typography.titleLarge)
            Text(
                when (snapshot.connState) {
                    dev.local.herdrchat.net.BridgeClient.State.Authed -> "已连接"
                    dev.local.herdrchat.net.BridgeClient.State.Connecting -> "连接中…"
                    dev.local.herdrchat.net.BridgeClient.State.Disconnected -> "未连接"
                },
                color = if (snapshot.connState == dev.local.herdrchat.net.BridgeClient.State.Authed)
                    MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
                modifier = Modifier.combinedClickableX { onSettings() },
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
            LazyColumn(Modifier.weight(1f)) {
                for (group in groups) {
                    item(key = "h:${view}:${group.title}") {
                        Text(
                            group.title,
                            style = MaterialTheme.typography.labelMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(start = 16.dp, top = 12.dp, bottom = 4.dp),
                        )
                    }
                    items(group.agents, key = { "${view}:${it.terminal}" }) { agent ->
                        AgentRow(agent, onClick = { onOpen(agent.terminal) }, onLongClick = { classifyTarget = agent.terminal })
                    }
                }
            }
        }
        NavigationBar {
            NavigationBarItem(
                selected = view == ListView.Inbox,
                onClick = { onView(ListView.Inbox) },
                icon = { Icon(Icons.Outlined.Inbox, contentDescription = null) },
                label = { Text("Inbox") },
            )
            NavigationBarItem(
                selected = view == ListView.Index,
                onClick = { onView(ListView.Index) },
                icon = { Icon(Icons.Outlined.GridView, contentDescription = null) },
                label = { Text("Index") },
            )
            NavigationBarItem(
                selected = view == ListView.Spaces,
                onClick = { onView(ListView.Spaces) },
                icon = { Icon(Icons.Outlined.GridView, contentDescription = null) },
                label = { Text("Spaces") },
            )
        }
    }

    classifyTarget?.let { terminal ->
        AlertDialog(
            onDismissRequest = { classifyTarget = null },
            title = { Text("看板分类") },
            text = { Text("设置这个会话的 index（自定义 label，herdr 里 hc label 也能看到）") },
            confirmButton = {
                Column {
                    listOf("idea", "waiting", "done").forEach { option ->
                        TextButton(onClick = {
                            onSetIndex(terminal, option)
                            classifyTarget = null
                        }) { Text(option) }
                    }
                    TextButton(onClick = {
                        onSetIndex(terminal, null)
                        classifyTarget = null
                    }) { Text("清除分类") }
                }
            },
            dismissButton = { TextButton(onClick = { classifyTarget = null }) { Text("取消") } },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
private fun Modifier.combinedClickableX(onClick: () -> Unit): Modifier =
    this.combinedClickable(onClick = onClick)

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AgentRow(agent: Agent, onClick: () -> Unit, onLongClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().combinedClickable(onClick = onClick, onLongClick = onLongClick).padding(horizontal = 16.dp, vertical = 8.dp),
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
        if (agent.pinned) {
            Spacer(Modifier.width(6.dp))
            Icon(Icons.Filled.PushPin, contentDescription = "置顶", tint = MaterialTheme.colorScheme.outline, modifier = Modifier.size(14.dp))
        }
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(agent.title.ifBlank { agent.cwd }, style = MaterialTheme.typography.bodyLarge, maxLines = 1)
            Text(
                listOfNotNull(agent.where.ifBlank { null }, "turn ${agent.turn}").joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        if (agent.index != null) {
            Badge(containerColor = MaterialTheme.colorScheme.tertiaryContainer) { Text(agent.index!!, maxLines = 1) }
            Spacer(Modifier.width(6.dp))
        }
        if (agent.helpers > 0) {
            Badge { Text("${agent.helpers} helpers") }
            Spacer(Modifier.width(6.dp))
        }
        if (!agent.hasTranscript) {
            Badge(containerColor = MaterialTheme.colorScheme.surfaceVariant) { Text("无会话") }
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
