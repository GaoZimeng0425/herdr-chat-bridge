package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.spaceInnerGroups
import dev.local.herdrchat.ui.theme.C

/** Spaces 一列（定稿 B）：空间行 = 首字母 + 名 + 会话数/最热状态 + ›。 */
@Composable
fun SpacesScreen(snapshot: Snapshot, onOpen: (String) -> Unit, onOpenSpace: (String) -> Unit) {
    val spaces = snapshot.spaces.sortedByDescending { it.agents }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader("Spaces") { Text("macbook-pro", fontSize = 11.5.sp, color = C.T2) }
        if (spaces.isEmpty()) {
            EmptyState("暂无空间")
        } else {
            // 列表渐隐（pad 03 票真机反馈补挂：所有会话/空间列表统一，不只 Inbox）
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊留隙（glass.list-clearance，pad 05 票）
                contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 88.dp),
            ) {
                items(spaces, key = { it.name }) { space ->
                    val dim = space.agents == 0L
                    androidx.compose.foundation.layout.Row {
                        RowCard(
                            avatarText = space.name,
                            avatarColor = spaceIdentityColor(space.name),
                            onClick = { onOpenSpace(space.name) },
                            dim = dim,
                            trailing = {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (space.hottest != null) {
                                        Box(Modifier.size(7.dp).background(stateColor(space.hottest), RoundedCornerShape(4.dp)))
                                    }
                                    Text("›", fontSize = 15.sp, color = C.T3)
                                }
                            },
                        ) {
                            Text(space.name, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, color = if (dim) C.T2 else C.T1)
                            Text(
                                if (space.agents == 0L) {
                                    "${space.terminals} 个终端 · 没有在跑的会话"
                                } else {
                                    "${space.agents} 个会话 · ${space.terminals} 个终端" + (space.hottest?.let { " · ${stateShort(it)}" } ?: "")
                                },
                                fontSize = 12.sp,
                                color = C.T2,
                                modifier = Modifier.padding(top = 3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 空间内会话列表：复用 Inbox 分组（+ tab 号序）。 */
@Composable
fun SpaceInnerScreen(snapshot: Snapshot, space: String, onBack: () -> Unit, onOpen: (String) -> Unit) {
    val groups = spaceInnerGroups(snapshot.agents, space)
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = C.T2)
            }
            Text(space, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        }
        LazyColumn(
            modifier = Modifier.fadingEdges(),
            // 悬浮胶囊留隙（glass.list-clearance，pad 05 票）
            contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = 88.dp),
        ) {
            for (group in groups) {
                item(key = "h:${group.title}") {
                    SectionHeader(group.title)
                }
                items(group.agents, key = { it.terminal }) { agent ->
                    AgentRow(agent, emphasized = group.title == "需要你" || group.title == "回复中" || group.title == "置顶", onClick = { onOpen(agent.terminal) })
                }
            }
        }
    }
}
