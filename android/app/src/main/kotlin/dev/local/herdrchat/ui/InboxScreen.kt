package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.filterByIndex
import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.chat.indexFilterOptions
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.ui.theme.C

/**
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成(默认折叠)；
 * chips 单行横滚（看板只读筛选：全部+置顶+现存 index label，动态——没有的不出）。
 */
@Composable
fun InboxScreen(snapshot: Snapshot, onOpen: (String) -> Unit) {
    var filter by remember { mutableStateOf<String?>(null) }
    val filterOptions = indexFilterOptions(snapshot.agents)
    // 自愈：当前 filter 的 label 从数据消失（会话退出/label 删除）时回落「全部」，不留在死筛选上
    val active = if (filter != null && filterOptions.none { it.first == filter }) null else filter
    val filtered = filterByIndex(snapshot.agents, active)
    val groups = inboxGroups(filtered)

    Column(Modifier.fillMaxSize()) {
        ScreenHeader("Inbox") { ConnState(snapshot.connState) }

        // 看板筛选：单行横向滚动 + 右缘渐隐
        Box(Modifier.padding(bottom = 4.dp)) {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 20.dp),
            ) {
                items(filterOptions, key = { it.first ?: "__all__" }) { (value, label) ->
                    val on = active == value
                    Text(
                        label,
                        fontSize = 12.5.sp,
                        color = if (on) C.OnLight else C.T2,
                        modifier = Modifier
                            .clip(RoundedCornerShape(18.dp)) // 总规矩 7：clip 先于 background/clickable
                            .background(if (on) C.Light else C.Surf, RoundedCornerShape(18.dp))
                            .clickable { filter = value }
                            .padding(horizontal = 15.dp, vertical = 7.dp),
                    )
                }
            }
            Box(
                Modifier
                    .align(Alignment.CenterEnd)
                    .width(26.dp)
                    .height(32.dp)
                    .background(Brush.horizontalGradient(listOf(Color.Transparent, C.Bg))),
            )
        }

        if (filtered.isEmpty()) {
            // 筛选下空 ≠ 没有 agent：chips 是动态的，只有筛选瞬间的竞态才会到这
            val text = when {
                active != null -> "「${filterOptions.firstOrNull { it.first == active }?.second ?: active}」下暂无会话"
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
private fun ConnState(state: BridgeState) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(
            Modifier.size(7.dp).background(
                when (state) {
                    BridgeState.Ready -> C.Ok
                    BridgeState.Connecting -> C.Warn
                    BridgeState.Disconnected -> C.Err
                },
                RoundedCornerShape(4.dp),
            ),
        )
        Text(
            when (state) {
                BridgeState.Ready -> "已连接"
                BridgeState.Connecting -> "连接中"
                BridgeState.Disconnected -> "未连接"
            },
            fontSize = 11.5.sp,
            color = C.T2,
        )
    }
}

/** 开放式行（无卡片框）；强调组给浅底。 */
@Composable
fun AgentRow(agent: Agent, emphasized: Boolean = false, onClick: () -> Unit) {
    RowCard(
        avatarText = agent.where.substringBefore(" /"),
        avatarColor = spaceIdentityColor(agent.where.substringBefore(" /")),
        onClick = onClick,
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
            SourceBadge(agent.source)
            if (agent.helpers > 0) Tag("${agent.helpers} helper")
            agent.index?.let { Tag(it) }
        }
    }
}
