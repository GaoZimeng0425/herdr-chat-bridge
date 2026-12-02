package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionCardGroup
import dev.local.herdrchat.chat.inboxSessionGroups
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/**
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成。
 * session-card-v2：顶层卡带单层子会话（子会话不另占卡；父会话不在列表里时独立成卡）。
 */
@Composable
fun InboxScreen(snapshot: Snapshot, onOpen: (Agent) -> Unit, onOpenSearch: () -> Unit = {}) {
    val groups = inboxSessionGroups(snapshot.agents)

    Column(Modifier.fillMaxSize()) {
        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        ScreenHeader("Inbox") { ConnState(conn) }
        // 搜索入口常驻标题下（parity-1-discover 04），列表空也在
        SearchEntry(onClick = onOpenSearch)

        if (groups.isEmpty()) {
            EmptyState(noSessionsText(snapshot))
        } else {
            // 列表渐隐（android-pad 03 票）：上下缘真 alpha mask，token 刻度见 DESIGN.md
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊留隙（glass.list-clearance，pad 05 票）
                contentPadding = PaddingValues(bottom = S.listClearance),
            ) {
                sessionCardItems(groups, onOpen)
            }
        }
    }
}

/** 一个会话都没有时的空态文案（Inbox 与空词搜索页共用）：说清是没连上、hc 没通，还是真没有会话。 */
fun noSessionsText(snapshot: Snapshot): String = when {
    snapshot.connState == BridgeState.Ready && snapshot.bridgeStatus?.hcConnected == false ->
        "hc 未连接（到 Mac 上检查 Herdr 是否在运行）"
    snapshot.connState == BridgeState.Ready -> "暂无 agent（Herdr 里没有在跑的 Claude）"
    else -> "未连接"
}

/** 分组卡片列表的 LazyListScope 扩展（Inbox 与空间详情共用）。 */
fun LazyListScope.sessionCardItems(
    groups: List<SessionCardGroup>,
    onOpen: (Agent) -> Unit,
) {
    for (group in groups) {
        item(key = "h:${group.title}") { SectionHeader(group.title) }
        items(group.cards, key = { it.agent.terminal }) { card ->
            SessionCard(item = card, onOpen = onOpen)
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
