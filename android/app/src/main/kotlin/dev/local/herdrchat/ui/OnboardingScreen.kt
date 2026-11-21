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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C

/** 首启引导（定稿 B ①）：未配置时的第一屏。扫码是主路径，手输留 fallback。 */
@Composable
fun OnboardingScreen(snapshot: Snapshot, onConnect: (String, String) -> Unit, onScanPair: () -> Unit) {
    var url by remember { mutableStateOf(snapshot.url.ifBlank { "ws://100.119.43.15:7790/v1" }) }
    var token by remember { mutableStateOf(snapshot.token) }

    Column(Modifier.fillMaxSize().padding(horizontal = 30.dp)) {
        Spacer(Modifier.height(72.dp))
        Text("连接你的 Mac", fontSize = 25.sp, fontWeight = FontWeight.Bold)
        Text(
            "手机装 Tailscale 登录同账号，\nMac 菜单栏 HerdrChatBridge → 显示配对二维码，\n扫码即可连接。",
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
        GhostField(url, "ws://…") { url = it }
        Spacer(Modifier.height(12.dp))
        GhostField(token, "token（Mac: cat ~/.config/herdr-chat-bridge/token）", secret = true) { token = it }
        Spacer(Modifier.height(18.dp))
        Text(
            "连接",
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            color = C.T1,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .background(C.Surf)
                .clickable { onConnect(url, token) }
                .padding(vertical = 13.dp),
        )
        Spacer(Modifier.height(14.dp))
        if (snapshot.connState == dev.local.herdrchat.net.BridgeState.Disconnected && snapshot.url.isNotBlank()) {
            Text("连接失败：检查 Tailscale VPN 是否开启、token 是否正确", fontSize = 12.sp, color = C.Err)
        }
    }
}

@Composable
private fun GhostField(value: String, hint: String, secret: Boolean = false, onChange: (String) -> Unit) {
    TextField(
        value = value,
        onValueChange = onChange,
        singleLine = true,
        textStyle = androidx.compose.ui.text.TextStyle(fontSize = 13.sp, color = C.T1),
        placeholder = { Text(hint, fontSize = 12.sp, color = C.T3, maxLines = 1) },
        keyboardOptions = KeyboardOptions(keyboardType = if (secret) KeyboardType.Password else KeyboardType.Uri),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = C.Surf,
            unfocusedContainerColor = C.Surf,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent,
            cursorColor = C.Tint,
        ),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth(),
    )
}
