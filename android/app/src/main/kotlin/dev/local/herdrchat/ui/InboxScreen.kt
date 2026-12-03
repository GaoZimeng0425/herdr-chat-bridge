package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionCardGroup
import dev.local.herdrchat.chat.UsageChipModel
import dev.local.herdrchat.chat.inboxSessionGroups
import dev.local.herdrchat.chat.usageChipFor
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/**
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成。
 * session-card-v2：顶层卡带单层子会话（子会话不另占卡；父会话不在列表里时独立成卡）。
 */
@Composable
fun InboxScreen(
    snapshot: Snapshot,
    onOpen: (Agent) -> Unit,
    onOpenSearch: () -> Unit = {},
    onOpenUsage: () -> Unit = {},
) {
    val groups = inboxSessionGroups(snapshot.agents)

    Column(Modifier.fillMaxSize()) {
        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        // 账户用量小条（session-info 03）：bridge 给过读数才出，点开进用量页
        val usageChip = usageChipFor(snapshot.accountUsage, System.currentTimeMillis())
        ScreenHeader("Inbox") {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                if (usageChip != null) UsageChip(usageChip, onClick = onOpenUsage)
                ConnState(conn)
            }
        }
        // 搜索入口常驻标题下（parity-1-discover 04），列表空也在
        SearchEntry(onClick = onOpenSearch)

        if (groups.isEmpty()) {
            NoSessionsState(snapshot)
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

/**
 * Inbox 标题行的账户用量小条（session-info 03）：全圆可点（按压裁进胶囊，总规矩 7），
 * 左 46×5dp 进度条（按用量分档上色）+「5h 47%」+ ›。
 */
@Composable
internal fun UsageChip(chip: UsageChipModel, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .clip(S.pill)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            Modifier
                .size(S.usageChipBarWidth, S.usageChipBarHeight)
                .clip(S.pill)
                .background(C.ContextBarTrack),
        ) {
            if (chip.ratio > 0f) Box(Modifier.fillMaxHeight().fillMaxWidth(chip.ratio).background(chip.tone.color()))
        }
        Text(chip.label, fontSize = 11.5.sp, color = C.T2)
        Text("›", fontSize = 11.5.sp, color = C.T3)
    }
}
