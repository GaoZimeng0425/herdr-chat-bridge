package dev.local.herdrchat

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.viewModels
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Inbox
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.ChatScreen
import dev.local.herdrchat.ui.InboxScreen
import dev.local.herdrchat.ui.OnboardingScreen
import dev.local.herdrchat.ui.SettingsScreen
import dev.local.herdrchat.ui.SpaceInnerScreen
import dev.local.herdrchat.ui.Snapshot
import dev.local.herdrchat.ui.SpacesScreen
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

class MainActivity : ComponentActivity() {

    private val vmFactory = object : ViewModelProvider.Factory {
        @Suppress("UNCHECKED_CAST")
        override fun <T : ViewModel> create(modelClass: Class<T>): T = AppViewModel(applicationContext) as T
    }

    private val vm: AppViewModel by viewModels { vmFactory }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleDeepLink(intent)
        setContent {
            HerdrTheme {
                // adb 配置直通：am start --es url … --es token …（免手机手输）
                intent.getStringExtra("url")?.let { url ->
                    intent.getStringExtra("token")?.let { token ->
                        vm.connect(url, token)
                        intent.removeExtra("url"); intent.removeExtra("token")
                    }
                }
                RootNav(vm)
            }
        }
    }

    /** widget 行点击（singleTop 下已运行也会走这里）。 */
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleDeepLink(intent)
    }

    private fun handleDeepLink(intent: android.content.Intent) {
        intent.getStringExtra("terminal")?.let {
            vm.pendingTerminal.value = it
            intent.removeExtra("terminal")
        }
    }
}

/** 主 Tab（同时是主路由名）。 */
enum class MainTab(val route: String, val label: String) {
    Inbox("inbox", "Inbox"),
    Spaces("spaces", "Spaces"),
    Settings("settings", "设置"),
}

// 用户拍板：不要任何动画——所有转场 None（瞬切）
private val noEnter: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.EnterTransition?) =
    { androidx.compose.animation.EnterTransition.None }
private val noExit: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.ExitTransition?) =
    { androidx.compose.animation.ExitTransition.None }

@Composable
fun RootNav(vm: AppViewModel) {
    val snapshot by vm.snapshot.collectAsState()
    val nav = rememberNavController()
    val configured = snapshot.url.isNotBlank() && snapshot.token.isNotBlank()
    val start = if (configured) "main" else "onboarding"

    // 全局黑底：window 主题是 Light（白），Tab 页有 Scaffold 画底但 chat/space 路由没有，
    // 在 NavHost 外统一画一层，避免未画背景的路由透出白底
    Box(Modifier.fillMaxSize().background(C.Bg)) {
        // widget deep link：collectAsState 让 pending 变化触发重组+effect 重跑（后台点行是主场景），
        // 未配对先攒着（不消费），配好后 url/token key 变化补消费
        val pending by vm.pendingTerminal.collectAsState()
        LaunchedEffect(pending, snapshot.url, snapshot.token) {
            if (!pending.isNullOrBlank() && snapshot.url.isNotBlank() && snapshot.token.isNotBlank()) {
                vm.pendingTerminal.value = null
                nav.navigate("chat/$pending")
            }
        }
        NavHost(navController = nav, startDestination = start) {
        composable("onboarding") {
            OnboardingScreen(snapshot = snapshot, onConnect = vm::connect)
        }
        composable("main", enterTransition = noEnter, exitTransition = noExit) {
            MainTabs(vm, snapshot, nav)
        }
        composable("space/{name}", enterTransition = noEnter, exitTransition = noExit, popEnterTransition = noEnter, popExitTransition = noExit) { entry ->
            val name = entry.arguments?.getString("name") ?: return@composable
            Box(Modifier.fillMaxSize()) {
                SpaceInnerScreen(snapshot, space = name, onBack = { nav.popBackStack() }, onOpen = { nav.navigate("chat/$it") })
            }
        }
        composable("chat/{terminal}", enterTransition = noEnter, exitTransition = noExit, popEnterTransition = noEnter, popExitTransition = noExit) { entry ->
            val terminal = entry.arguments?.getString("terminal") ?: return@composable
            // 只在进入/换会话时开一次：直接写在组合体里会随每次 snapshot 变化重跑，
            // open() 清空 messages → 桥回新快照 → 又重组又重开，消息永远被清（曾表现为点开 session 空白）
            LaunchedEffect(terminal) { vm.openChat(terminal) }
            ChatScreen(
                snapshot = snapshot,
                onBack = { nav.popBackStack() },
                onSend = vm::sendText,
                onRetry = vm::retrySend,
                onReopen = vm::reopenChat,
                onInterrupt = vm::interrupt,
                onAnswer = vm::answerPrompt,
                onSetIndex = vm::setIndex,
                onLoadEarlier = vm::loadEarlier,
            )
        }
        }
    }
}

/** 底部三 Tab = HorizontalPager（跟手滑动切换，标准），与 NavigationBar 双向同步。 */
@Composable
private fun MainTabs(vm: AppViewModel, snapshot: Snapshot, nav: NavHostController) {
    val pagerState = rememberPagerState { MainTab.entries.size } // userScrollEnabled=false：禁横滑（用户拍板无动画）
    val scope = rememberCoroutineScope()
    Scaffold(
        containerColor = C.Bg,
        bottomBar = {
            NavigationBar(containerColor = C.Bg, tonalElevation = 0.dp) {
                for ((index, t) in MainTab.entries.withIndex()) {
                    val selected = pagerState.currentPage == index
                    NavigationBarItem(
                        selected = selected,
                        onClick = { scope.launch { pagerState.scrollToPage(index) } },
                        icon = { Icon(if (selected) t.filledIcon else t.outlinedIcon, contentDescription = t.label) },
                        label = { Text(t.label) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = C.T1,
                            unselectedIconColor = C.T3,
                            selectedTextColor = C.T1,
                            unselectedTextColor = C.T3,
                            indicatorColor = Color.Transparent,
                        ),
                    )
                }
            }
        },
    ) { padding ->
        HorizontalPager(state = pagerState, userScrollEnabled = false, modifier = Modifier.fillMaxSize().padding(padding)) { page ->
            when (MainTab.entries[page]) {
                MainTab.Inbox -> InboxScreen(snapshot, onOpen = { nav.navigate("chat/$it") })
                MainTab.Spaces -> SpacesScreen(snapshot, onOpen = { nav.navigate("chat/$it") }, onOpenSpace = { nav.navigate("space/$it") })
                MainTab.Settings -> SettingsScreen(snapshot, onConnect = vm::connect, onDisconnect = vm::disconnect)
            }
        }
    }
}

private val MainTab.filledIcon
    get() = when (this) {
        MainTab.Inbox -> Icons.Filled.Inbox
        MainTab.Spaces -> Icons.Filled.GridView
        MainTab.Settings -> Icons.Filled.Settings
    }

private val MainTab.outlinedIcon
    get() = when (this) {
        MainTab.Inbox -> Icons.Outlined.Inbox
        MainTab.Spaces -> Icons.Outlined.GridView
        MainTab.Settings -> Icons.Outlined.Settings
    }
