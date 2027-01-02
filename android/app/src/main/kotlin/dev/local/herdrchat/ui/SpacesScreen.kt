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
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.spaceByKey
import dev.local.herdrchat.chat.spaceKey
import dev.local.herdrchat.chat.spaceSessionGroups
import dev.local.herdrchat.chat.spacesInDisplayOrder
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** Spaces 一列（定稿 B）：空间行 = 首字母 + 名 + 会话数/最热状态 + ›；点行交给 [onOpenSpace] 的是空间的身份。 */
@Composable
fun SpacesScreen(snapshot: Snapshot, onOpenSpace: (String) -> Unit) {
    val spaces = spacesInDisplayOrder(snapshot.spaces)
    Column(Modifier.fillMaxSize()) {
        ScreenHeader("Spaces") { Text("macbook-pro", fontSize = 11.5.sp, color = C.T2) }
        if (spaces.isEmpty()) {
            NoSpacesState(snapshot)
        } else {
            // 列表渐隐（pad 03 票真机反馈补挂：所有会话/空间列表统一，不只 Inbox）
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊 + 浮动「+」留隙（spacing.list-clearance-with-fab，new-space-and-session 03）
                contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = S.listClearanceWithFab),
            ) {
                // key 用空间的身份：重名的空间是两行，按名字做 key 会撞
                items(spaces, key = { spaceKey(it) }) { space ->
                    SpaceRow(space, onClick = { onOpenSpace(spaceKey(space)) })
                }
            }
        }
    }
}

/** 空间行（Spaces 页与搜索页空间组共用）：首字母头像 + 名 + 会话数/终端数/最热状态 + ›；空空间置灰。 */
@Composable
fun SpaceRow(space: Space, onClick: () -> Unit) {
    val dim = space.agents == 0L
    RowCard(
        avatarText = space.name,
        avatarColor = spaceIdentityColor(space.name),
        onClick = onClick,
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

/**
 * 空间内会话列表：复用 Inbox 分组（+ tab 号序），顶层卡带单层子会话。
 * `space` 是空间的身份（见 chat 包的 `spaceKey`）；空间已经不在列表里、或里面没有会话时是空白卡。
 */
@Composable
fun SpaceInnerScreen(snapshot: Snapshot, space: String, onBack: () -> Unit, onOpen: (Agent) -> Unit) {
    val target = spaceByKey(snapshot.spaces, space)
    // 归档的 10 分钟线跟 Inbox 同一只本地钟走
    val nowMs = rememberTickingNow(30_000, System::currentTimeMillis)
    val groups = if (target != null) spaceSessionGroups(snapshot.agents, target, nowMs) else emptyList()
    // 「已归档」可折叠分组的展开状态（moshi-parity 05，与 Inbox 同一件）
    val (expandedGroups, toggleGroup) = rememberExpandedGroups()
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
            IconButton(onClick = onBack) {
                Icon(HerdrIcons.Back, contentDescription = "返回", tint = C.T2)
            }
            Text(target?.name ?: "空间", fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
        }
        if (groups.isEmpty()) {
            // 进程被回收后直接恢复到这一页时列表还没来；断着线时手上的列表是旧的，也不能说「不在了」
            NoSessionsState(snapshot) {
                if (target == null && snapshot.spaces.isNotEmpty()) {
                    EmptyCard("这个空间已经不在了", icon = HerdrIcons.Spaces)
                } else {
                    EmptyCard("这个空间里没有会话", detail = "点右下角的 + 新建一个")
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊 + 浮动「+」留隙（spacing.list-clearance-with-fab，new-space-and-session 03）
                contentPadding = androidx.compose.foundation.layout.PaddingValues(bottom = S.listClearanceWithFab),
            ) {
                sessionCardItems(groups, onOpen, expandedGroups, toggleGroup)
            }
        }
    }
}
