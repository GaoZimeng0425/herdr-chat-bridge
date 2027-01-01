package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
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
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成→已归档（最后一组默认收起，
 * 点标题展开，moshi-parity 05）。
 * session-card-v2：顶层卡带单层子会话（子会话不另占卡；父会话不在列表里时独立成卡）。
 */
@Composable
fun InboxScreen(
    snapshot: Snapshot,
    onOpen: (Agent) -> Unit,
    onOpenSearch: () -> Unit = {},
    onOpenUsage: () -> Unit = {},
    usageRefreshMs: Long = 30_000,
    clock: () -> Long = System::currentTimeMillis,
) {
    Column(Modifier.fillMaxSize()) {
        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        // 账户用量小条（session-info 03）：bridge 给过读数才出，点开进用量页；本地钟走着，过了重置时刻自己翻成 0%
        val nowMs = rememberTickingNow(usageRefreshMs, clock)
        val usageChip = usageChipFor(snapshot.accountUsage, nowMs)
        // 归档的 10 分钟线跟着同一只本地钟走（否则要等下一次会话变化才会沉下去）
        val groups = inboxSessionGroups(snapshot.agents, nowMs)
        // 「已归档」这类可折叠分组的展开状态（默认全收起）
        val (expandedGroups, toggleGroup) = rememberExpandedGroups()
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
                // 悬浮胶囊 + 浮动「+」留隙（spacing.list-clearance-with-fab，new-space-and-session 03）
                contentPadding = PaddingValues(bottom = S.listClearanceWithFab),
            ) {
                sessionCardItems(groups, onOpen, expandedGroups, toggleGroup)
            }
        }
    }
}

/**
 * 分组卡片列表的 LazyListScope 扩展（Inbox 与空间详情共用）。可折叠的组（[SessionCardGroup.collapsible]，
 * 「已归档」）：标题行带条数与箭头、点一下切换，收起时不放卡片。
 */
fun LazyListScope.sessionCardItems(
    groups: List<SessionCardGroup>,
    onOpen: (Agent) -> Unit,
    expandedGroups: Set<String> = emptySet(),
    onToggleGroup: (String) -> Unit = {},
) {
    for (group in groups) {
        item(key = "h:${group.title}") {
            if (group.collapsible) {
                CollapsibleGroupHeader(
                    title = group.title,
                    count = group.cards.size,
                    expanded = group.title in expandedGroups,
                    onToggle = { onToggleGroup(group.title) },
                )
            } else {
                SectionHeader(group.title)
            }
        }
        if (group.collapsible && group.title !in expandedGroups) continue
        items(group.cards, key = { it.agent.terminal }) { card ->
            SessionCard(item = card, onOpen = onOpen)
        }
    }
}

/** 可折叠分组的展开状态：默认全收起，页面存活期内记着（旋转不丢）。返回展开着的组名与切换函数。 */
@Composable
internal fun rememberExpandedGroups(): Pair<Set<String>, (String) -> Unit> {
    var expanded by rememberSaveable { mutableStateOf(emptySet<String>()) }
    return expanded to { title: String -> expanded = if (title in expanded) expanded - title else expanded + title }
}

/**
 * 可折叠分组的标题行（moshi-parity 05，照 Moshi 的 WORKING / DONE / ARCHIVED 段头）：分组小标题的刻度与缩进
 * （SectionHeader 同款），右端条数 + 展开箭头；整行可点，按压裁进行圆角（总规矩 7）。无动画：展开收起瞬切。
 */
@Composable
private fun CollapsibleGroupHeader(title: String, count: Int, expanded: Boolean, onToggle: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(S.childRow)
            .clickable(onClickLabel = if (expanded) "收起$title" else "展开$title", onClick = onToggle)
            .padding(start = 34.dp, end = 16.dp, top = 18.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 11.5.sp, color = C.T3)
        Text("$count", fontSize = 11.5.sp, color = C.T3, modifier = Modifier.padding(start = 8.dp))
        Box(Modifier.weight(1f))
        Icon(
            if (expanded) HerdrIcons.ExpandLess else HerdrIcons.ExpandMore,
            contentDescription = null,
            tint = C.T3,
            modifier = Modifier.size(16.dp),
        )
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
        UsageBar(chip.ratio, chip.tone, Modifier.size(S.usageChipBarWidth, S.usageChipBarHeight).clip(S.pill))
        Text(chip.label, fontSize = 11.5.sp, color = C.T2)
        Icon(HerdrIcons.Forward, contentDescription = null, tint = C.T3, modifier = Modifier.size(14.dp))
    }
}
