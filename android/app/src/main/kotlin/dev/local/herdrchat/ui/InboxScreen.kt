package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.AgentGroup
import dev.local.herdrchat.chat.filterByIndex
import dev.local.herdrchat.chat.inboxGroups
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeClient
import dev.local.herdrchat.ui.theme.C

/**
 * Inbox（定稿 B · Grok 风）：开放列表无分割线；分组 需要你→置顶→回复中→空闲→完成(默认折叠)；
 * chips 单行横滚（看板筛选）；需要你/回复中的行给浅底强调。
 */
@Composable
fun InboxScreen(snapshot: Snapshot, onOpen: (String) -> Unit) {
    var filter by remember { mutableStateOf<String?>(null) }
    var doneExpanded by remember { mutableStateOf(false) }
    val filtered = filterByIndex(snapshot.agents, filter)
    val groups = inboxGroups(filtered)

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Inbox", fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
            ConnState(snapshot.connState)
        }

        // 看板筛选：单行横向滚动 + 右缘渐隐
        Box {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 20.dp),
            ) {
                val options = listOf<Pair<String?, String>>(null to "全部") + listOf("idea", "waiting", "done", "pinned").map { it to it }
                items(options, key = { it.second }) { (value, label) ->
                    val on = filter == value
                    Text(
                        label,
                        fontSize = 12.5.sp,
                        color = if (on) C.OnLight else C.T2,
                        modifier = Modifier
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
            Column(Modifier.fillMaxSize().padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                Text(
                    if (snapshot.connState == BridgeClient.State.Authed) "暂无 agent（Herdr 里没有在跑的 Claude）"
                    else "未连接",
                    fontSize = 13.sp, color = C.T2,
                )
            }
        } else {
            LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 16.dp)) {
                for (group in groups) {
                    val isDone = group.title == "完成"
                    val shown = if (isDone && !doneExpanded) group.agents.take(0) else group.agents
                    item(key = "h:${group.title}") {
                        Text(
                            group.title,
                            fontSize = 11.5.sp,
                            color = C.T3,
                            modifier = Modifier.padding(start = 34.dp, top = 20.dp, bottom = 8.dp),
                        )
                    }
                    items(shown, key = { it.terminal }) { agent ->
                        AgentRow(agent, emphasized = group.title == "需要你" || group.title == "回复中" || group.title == "置顶", onClick = { onOpen(agent.terminal) })
                    }
                    if (isDone && !doneExpanded && group.agents.isNotEmpty()) {
                        item(key = "done-expand") {
                            Text(
                                "显示已完成的 ${group.agents.size} 个",
                                fontSize = 13.sp, color = C.T2,
                                modifier = Modifier.fillMaxWidth().clickable { doneExpanded = true }.padding(vertical = 12.dp),
                                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ConnState(state: BridgeClient.State) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Box(Modifier.size(7.dp).background(when (state) {
            BridgeClient.State.Authed -> C.Ok
            BridgeClient.State.Connecting -> C.Warn
            BridgeClient.State.Disconnected -> C.Err
        }, RoundedCornerShape(4.dp)))
        Text(
            when (state) { BridgeClient.State.Authed -> "已连接"; BridgeClient.State.Connecting -> "连接中"; BridgeClient.State.Disconnected -> "未连接" },
            fontSize = 11.5.sp, color = C.T2,
        )
    }
}

/** 开放式行（无卡片框）；强调组给浅底。 */
@Composable
fun AgentRow(agent: Agent, emphasized: Boolean = false, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp)
            .background(if (emphasized) C.Surf else Color.Transparent, RoundedCornerShape(16.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(13.dp),
    ) {
        Box(
            Modifier.size(36.dp).background(C.Surf2, RoundedCornerShape(12.dp)),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                (agent.where.substringBefore(" /").ifBlank { "·" }).take(1).uppercase(),
                fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = C.T2,
            )
        }
        Column(Modifier.weight(1f)) {
            Text(agent.title.ifBlank { agent.cwd }, fontSize = 14.5.sp, fontWeight = FontWeight.Medium,
                color = C.T1, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp), modifier = Modifier.padding(top = 3.dp)) {
                Text(agent.where, fontSize = 12.sp, color = C.T2)
                if (agent.pinned) Tag("📌 置顶")
                if (agent.helpers > 0) Tag("${agent.helpers} helper")
                agent.index?.let { Tag(it) }
            }
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(relTime(agent.stateSince), fontSize = 11.sp, color = C.T3)
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(top = 3.dp)) {
                Box(Modifier.size(6.5.dp).background(stateColor(agent.state), RoundedCornerShape(4.dp)))
                Text(stateShort(agent.state), fontSize = 10.5.sp, color = C.T3)
            }
        }
    }
}

@Composable
private fun Tag(text: String) {
    Text(
        text, fontSize = 10.5.sp, color = C.T2,
        modifier = Modifier
            .border(1.dp, Color(0xFF303036), RoundedCornerShape(7.dp))
            .padding(horizontal = 6.dp, vertical = 1.dp),
    )
}

fun stateShort(state: String?): String = when (state) {
    "working" -> "回复中"; "idle" -> "空闲"; "done" -> "完成"
    "blocked" -> "待确认"; "error" -> "出错"; else -> "—"
}

fun stateColor(state: String?): Color = when (state) {
    "working" -> C.Tint; "idle", "done" -> C.Ok; "blocked", "error" -> C.Warn; else -> C.T3
}

fun relTime(ms: Long): String {
    if (ms <= 0) return ""
    val diff = System.currentTimeMillis() - ms
    return when {
        diff < 60_000 -> "刚刚"
        diff < 3_600_000 -> "${diff / 60_000} 分钟前"
        diff < 86_400_000 -> "${diff / 3_600_000} 小时前"
        else -> "${diff / 86_400_000} 天前"
    }
}
