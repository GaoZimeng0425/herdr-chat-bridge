package dev.local.herdrchat

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import dev.local.herdrchat.ui.ListView
import androidx.compose.ui.Modifier
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import dev.local.herdrchat.ui.AgentsScreen
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.ChatScreen
import dev.local.herdrchat.ui.SettingsScreen

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                Surface(Modifier.fillMaxSize()) {
                    val vm: AppViewModel = viewModel(factory = object : ViewModelProvider.Factory {
                        @Suppress("UNCHECKED_CAST")
                        override fun <T : ViewModel> create(modelClass: Class<T>): T =
                            AppViewModel(applicationContext) as T
                    })
                    // adb 配置直通：am start -n dev.local/herdrchat.MainActivity
                    //   --es url ws://… --es token …（免手机手敲 token）
                    intent.getStringExtra("url")?.let { url ->
                        intent.getStringExtra("token")?.let { token ->
                            vm.connect(url, token)
                            intent.removeExtra("url"); intent.removeExtra("token")
                        }
                    }
                    HerdrChatNav(vm)
                }
            }
        }
    }
}

@Composable
fun HerdrChatNav(vm: AppViewModel) {
    val snapshot by vm.snapshot.collectAsState()
    val nav = rememberNavController()
    var listView by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(ListView.Inbox) }
    NavHost(navController = nav, startDestination = "agents") {
        composable("agents") {
            AgentsScreen(
                snapshot = snapshot,
                view = listView,
                onView = { listView = it },
                onOpen = { terminal ->
                    vm.openChat(terminal)
                    nav.navigate("chat")
                },
                onSettings = { nav.navigate("settings") },
                onSetIndex = vm::setIndex,
            )
        }
        composable("chat") {
            ChatScreen(
                snapshot = snapshot,
                onBack = { nav.popBackStack() },
                onSend = vm::sendText,
                onRetry = vm::retrySend,
                onInterrupt = vm::interrupt,
                onAnswer = vm::answerPrompt,
            )
        }
        composable("settings") {
            SettingsScreen(
                snapshot = snapshot,
                onBack = { nav.navigate("agents") { popUpTo("agents") } },
                onConnect = vm::connect,
                onDisconnect = vm::disconnect,
            )
        }
    }
}
