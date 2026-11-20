package dev.local.herdrchat

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { HerdrChatApp() }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HerdrChatApp() {
    MaterialTheme {
        Surface(Modifier.fillMaxSize()) {
            Scaffold(
                topBar = { TopAppBar(title = { Text("Herdr Chat") }) },
            ) { padding ->
                // 骨架占位：接上 BridgeRepository 后这里显示 agent 列表
                Text(
                    "未连接 bridge",
                    modifier = Modifier.padding(padding),
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
        }
    }
}
