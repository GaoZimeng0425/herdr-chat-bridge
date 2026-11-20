package dev.local.herdrchat.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

/** 设置页：bridge 地址 + token（datastore 持久化，手机上配置一次）。 */
@Composable
fun SettingsScreen(
    snapshot: Snapshot,
    onBack: () -> Unit,
    onConnect: (url: String, token: String) -> Unit,
    onDisconnect: () -> Unit,
) {
    var url by remember(snapshot.url) { mutableStateOf(snapshot.url.ifBlank { "ws://100.119.43.15:7790/v1" }) }
    var token by remember(snapshot.token) { mutableStateOf(snapshot.token) }

    Column(Modifier.fillMaxSize().padding(16.dp)) {
        IconButton(onClick = onBack) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
        }
        Text("连接 bridge", style = MaterialTheme.typography.titleLarge)
        Spacer(Modifier.padding(8.dp))
        OutlinedTextField(
            value = url,
            onValueChange = { url = it },
            label = { Text("WebSocket 地址") },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
        )
        Spacer(Modifier.padding(8.dp))
        OutlinedTextField(
            value = token,
            onValueChange = { token = it },
            label = { Text("token（Mac 上 ~/.config/herdr-chat-bridge/token）") },
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.padding(12.dp))
        Button(onClick = { onConnect(url, token) }, modifier = Modifier.fillMaxWidth()) {
            Text("连接")
        }
        Spacer(Modifier.padding(8.dp))
        Button(onClick = onDisconnect, modifier = Modifier.fillMaxWidth()) {
            Text("断开")
        }
        Spacer(Modifier.padding(16.dp))
        Text(
            "提示：手机需先加入 tailnet（Tailscale app）才能连上 100.x 地址。",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
}
