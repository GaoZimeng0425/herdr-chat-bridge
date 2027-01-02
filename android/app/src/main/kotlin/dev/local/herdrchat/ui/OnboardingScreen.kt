package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C

/** 首启引导（定稿 B ①）：未配置时的第一屏。扫码是主路径，手输留 fallback。 */
@Composable
fun OnboardingScreen(snapshot: Snapshot, onConnect: (String, String) -> Unit, onScanPair: () -> Unit) {
    var url by remember { mutableStateOf(snapshot.url) }
    var token by remember { mutableStateOf(snapshot.token) }

    Column(Modifier.fillMaxSize().padding(horizontal = 30.dp)) {
        Spacer(Modifier.height(72.dp))
        Text("连接你的 Mac", fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Text(
            "手机和 Mac 连同一个网络（Tailscale 同账号，或同一个飞连 / 局域网），\nMac 菜单栏 HerdrChatBridge → 显示配对二维码，\n扫码即可连接。",
            fontSize = 13.5.sp,
            color = C.T2,
            lineHeight = 24.sp,
            modifier = Modifier.padding(top = 10.dp),
        )
        Spacer(Modifier.height(28.dp))
        Text(
            "扫码配对",
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            color = C.OnLight,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .background(C.Light)
                .clickable { onScanPair() }
                .padding(vertical = 15.dp),
        )
        Spacer(Modifier.height(36.dp))
        Text("或手动输入", fontSize = 11.5.sp, color = C.T3)
        Spacer(Modifier.height(10.dp))
        GhostField(url, "host:port（Mac 菜单栏里的地址）", onChange = { url = it })
        Spacer(Modifier.height(12.dp))
        GhostField(
            token,
            "token（Mac: cat ~/.config/herdr-chat-bridge/token）",
            keyboardType = KeyboardType.Password,
            onChange = { token = it },
        )
        Spacer(Modifier.height(18.dp))
        Text(
            "连接",
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            color = C.T1,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .pillGlass() // 次按钮 = 玻璃胶囊；总规矩 7：裁形在 clickable 之前
                .clickable { onConnect(url, token) }
                .padding(vertical = 13.dp),
        )
        Spacer(Modifier.height(14.dp))
        if (snapshot.connState == dev.local.herdrchat.net.BridgeState.Disconnected && snapshot.url.isNotBlank()) {
            ErrorCard(
                "连接失败",
                detail = "检查手机和 Mac 是否在同一个网络（Tailscale 或飞连 / 局域网）、地址与 token 是否正确",
                compact = true,
            )
        }
    }
}
