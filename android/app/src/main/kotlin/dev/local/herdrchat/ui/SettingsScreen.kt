package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.ToolVisibility
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 设置（定稿 B ⑧）：无线分组、开放行；断开 = 浅底红字行。 */
@Composable
fun SettingsScreen(
    snapshot: Snapshot,
    onConnect: (String, String) -> Unit,
    onDisconnect: () -> Unit,
    onScanPair: () -> Unit,
    toolVisibility: ToolVisibility = ToolVisibility.ShowAll,
    onToolVisibilityChange: (ToolVisibility) -> Unit = {},
) {
    Column(Modifier.fillMaxSize()) {
        ScreenHeader("设置")

        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        SetRow {
            Box(Modifier.size(8.dp).background(conn.tone.color(), RoundedCornerShape(4.dp)))
            Text("连接状态", fontSize = 14.5.sp, color = C.T1, modifier = Modifier.padding(start = 12.dp))
            Box(Modifier.weight(1f))
            Text(conn.label, fontSize = 12.5.sp, color = C.T2)
        }
        SetRow {
            Text("地址", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(snapshot.url.ifBlank { "—" }, fontSize = 10.5.sp, color = C.T2)
        }
        SetRow {
            Text("版本", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(versionsLine(snapshot.bridgeStatus), fontSize = 12.5.sp, color = C.T2)
        }
        SetRow {
            Text("token", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text("●●●●●●●●", fontSize = 12.5.sp, color = C.T2)
        }
        // 换 Mac / token 变更时重新走扫码；trailing 可点文字反馈裁进圆角（总规矩 7）
        SetRow {
            Text("重新配对", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(
                "扫码 ›",
                fontSize = 12.5.sp,
                color = C.T2,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { onScanPair() }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }

        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                .clip(S.rowCard) // 总规矩 7：clip 先于 background/clickable（同 row-card 壳语言）
                .background(C.Surf, S.rowCard)
                .clickable { onDisconnect() }
                .padding(vertical = 15.dp),
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("断开连接", fontSize = 14.5.sp, color = C.Err)
        }

        // 聊天里的工具调用（对齐 T3 Code）：四档单选；审批、提问、错误始终显示
        SectionHeader("聊天里的工具调用")
        ToolVisibility.entries.forEach { visibility ->
            SetRow(onClick = { onToolVisibilityChange(visibility) }) {
                Text(visibility.label, fontSize = 14.5.sp, color = C.T1)
                Box(Modifier.weight(1f))
                Text(visibility.hint, fontSize = 12.5.sp, color = C.T2, modifier = Modifier.padding(end = 10.dp))
                if (visibility == toolVisibility) {
                    Icon(HerdrIcons.Check, contentDescription = "已选中", tint = C.Tint, modifier = Modifier.size(18.dp))
                }
            }
        }
        Box(Modifier.fillMaxWidth().padding(horizontal = 30.dp)) {
            Text("隐藏 agent 执行的命令、修改与搜索；审批、提问与失败提示始终显示。", fontSize = 12.5.sp, color = C.T3)
        }

        SectionHeader("关于")
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text("herdr chat · 协议 bridge.v1（gRPC）", fontSize = 12.5.sp, color = C.T2)
        }
    }
}

@Composable
private fun SetRow(onClick: (() -> Unit)? = null, content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 2.dp)
            // 可点的行（单选项）：反馈裁进行卡圆角（总规矩 7）；纵向内距留在裁形内让按压底包住整行
            .then(if (onClick != null) Modifier.clip(S.rowCard).clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}
