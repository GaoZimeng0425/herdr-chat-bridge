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
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.net.BridgeClient
import dev.local.herdrchat.ui.theme.C

/** 设置（定稿 B ⑧）：无线分组、开放行；断开 = 浅底红字行。 */
@Composable
fun SettingsScreen(snapshot: Snapshot, onConnect: (String, String) -> Unit, onDisconnect: () -> Unit) {
    Column(Modifier.fillMaxSize()) {
        Text("设置", fontSize = 19.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp))

        SetRow {
            Box(Modifier.size(8.dp).background(when (snapshot.connState) {
                BridgeClient.State.Authed -> C.Ok
                BridgeClient.State.Connecting -> C.Warn
                BridgeClient.State.Disconnected -> C.Err
            }, RoundedCornerShape(4.dp)))
            Text("连接状态", fontSize = 14.5.sp, color = C.T1, modifier = Modifier.padding(start = 12.dp))
            Box(Modifier.weight(1f))
            Text(
                when (snapshot.connState) {
                    BridgeClient.State.Authed -> "已连接"
                    BridgeClient.State.Connecting -> "连接中…"
                    BridgeClient.State.Disconnected -> "未连接"
                },
                fontSize = 12.5.sp, color = C.T2,
            )
        }
        SetRow {
            Text("地址", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(snapshot.url.ifBlank { "—" }, fontSize = 10.5.sp, color = C.T2)
        }
        SetRow {
            Text("token", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text("●●●●●●●●", fontSize = 12.5.sp, color = C.T2)
        }

        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                .background(C.Surf, RoundedCornerShape(16.dp))
                .clickable { onDisconnect() }
                .padding(vertical = 15.dp),
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("断开连接", fontSize = 14.5.sp, color = C.Err)
        }

        Text("关于", fontSize = 11.5.sp, color = C.T3, modifier = Modifier.padding(start = 34.dp, top = 24.dp, bottom = 8.dp))
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text("herdr chat · 协议 v1.1", fontSize = 12.5.sp, color = C.T2)
        }
    }
}

@Composable
private fun SetRow(content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 30.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}
