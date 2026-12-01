package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.chat.isUnread
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.ui.theme.C

/**
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成(默认折叠)。
 * 顶部看板筛选 chips 已随看板分类删除（2026-12-01）。
 */
@Composable
fun InboxScreen(snapshot: Snapshot, onOpen: (String) -> Unit) {
    val groups = inboxGroups(snapshot.agents)

    Column(Modifier.fillMaxSize()) {
        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        ScreenHeader("Inbox") { ConnState(conn) }

        if (snapshot.agents.isEmpty()) {
            val text = when {
                snapshot.connState == BridgeState.Ready && snapshot.bridgeStatus?.hcConnected == false ->
                    "hc 未连接（到 Mac 上检查 Herdr 是否在运行）"
                snapshot.connState == BridgeState.Ready -> "暂无 agent（Herdr 里没有在跑的 Claude）"
                else -> "未连接"
            }
            EmptyState(text)
        } else {
            // 列表渐隐（android-pad 03 票）：上下缘真 alpha mask，token 刻度见 DESIGN.md
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊留隙（glass.list-clearance，pad 05 票）
                contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 88.dp),
            ) {
                for (group in groups) {
                    val shown = group.agents
                    item(key = "h:${group.title}") {
                        SectionHeader(group.title)
                    }
                    items(shown, key = { it.terminal }) { agent ->
                        Row {
                            AgentRow(agent, emphasized = group.title == "需要你" || group.title == "回复中" || group.title == "置顶", onClick = { onOpen(agent.terminal) })
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ConnState(conn: ConnIndicator) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(Modifier.size(7.dp).background(conn.tone.color(), RoundedCornerShape(4.dp)))
        Text(conn.label, fontSize = 11.5.sp, color = C.T2)
    }
}

/** 会话行（Inbox 与空间详情共用）：RowCard 壳 + 标题 / 位置，右侧相对时间与状态点；未读会话头像角带白点。 */
@Composable
fun AgentRow(agent: Agent, emphasized: Boolean = false, onClick: () -> Unit) {
    RowCard(
        avatarText = agent.where.substringBefore(" /"),
        avatarColor = spaceIdentityColor(agent.where.substringBefore(" /")),
        onClick = onClick,
        unread = isUnread(agent),
        trailing = {
            Column(horizontalAlignment = Alignment.End) {
                Text(relTime(agent.stateSince), fontSize = 11.sp, color = C.T3)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(top = 3.dp)) {
                    Box(Modifier.size(6.5.dp).background(stateColor(agent.state), RoundedCornerShape(4.dp)))
                    Text(stateShort(agent.state), fontSize = 10.5.sp, color = C.T3)
                }
            }
        },
    ) {
        Text(
            agent.title.ifBlank { agent.cwd },
            fontSize = 14.5.sp,
            fontWeight = FontWeight.Medium,
            color = C.T1,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp), modifier = Modifier.padding(top = 3.dp)) {
            Text(agent.where, fontSize = 12.sp, color = C.T2)
            if (agent.helpers > 0) Tag("${agent.helpers} helper")
        }
    }
}
