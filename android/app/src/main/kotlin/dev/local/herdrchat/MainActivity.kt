package dev.local.herdrchat

import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeChild
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.ChatScreen
import dev.local.herdrchat.ui.FloatingTabBar
import dev.local.herdrchat.ui.InboxScreen
import dev.local.herdrchat.ui.OnboardingScreen
import dev.local.herdrchat.ui.ScanPairScreen
import dev.local.herdrchat.ui.SettingsScreen
import dev.local.herdrchat.ui.Snapshot
import dev.local.herdrchat.ui.SpaceInnerScreen
import dev.local.herdrchat.ui.SpacesScreen
import dev.local.herdrchat.ui.TabSpec
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            HerdrTheme {
                val vm: AppViewModel = viewModel(
                    factory = object : ViewModelProvider.Factory {
                        @Suppress("UNCHECKED_CAST")
                        override fun <T : ViewModel> create(modelClass: Class<T>): T =
                            AppViewModel(applicationContext) as T
                    },
                )
                // adb 配置直通：am start --es url … --es token …（免手机手输）
                intent.getStringExtra("url")?.let { url ->
                    intent.getStringExtra("token")?.let { token ->
                        vm.connect(url, token)
                        intent.removeExtra("url")
                        intent.removeExtra("token")
                    }
                }
                // widget 行点击直达：terminal extra（配置就绪后导航，否则丢弃）
                var pendingTerminal by androidx.compose.runtime.remember {
                    androidx.compose.runtime.mutableStateOf(intent.getStringExtra("terminal"))
                }
                intent.removeExtra("terminal")
                RootNav(vm, pendingTerminal, onTerminalOpened = { pendingTerminal = null })
            }
        }
    }
}

/** 主 Tab（页序即 pager 下标）。 */
enum class MainTab(val label: String) {
    Inbox("Inbox"),
    Spaces("Spaces"),
    Settings("设置"),
}

// 用户拍板：不要任何动画——所有转场 None（瞬切）
private val noEnter: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.EnterTransition?) =
    { androidx.compose.animation.EnterTransition.None }
private val noExit: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.ExitTransition?) =
    { androidx.compose.animation.ExitTransition.None }

@Composable
fun RootNav(vm: AppViewModel, pendingTerminal: String? = null, onTerminalOpened: () -> Unit = {}) {
    val snapshot by vm.snapshot.collectAsStateWithLifecycle()
    val nav = rememberNavController()
    val configured = snapshot.url.isNotBlank() && snapshot.token.isNotBlank()
    val start = if (configured) Main else Onboarding

    if (pendingTerminal != null && configured) {
        androidx.compose.runtime.LaunchedEffect(pendingTerminal) {
            vm.openChat(pendingTerminal)
            nav.navigate(Chat(pendingTerminal))
            onTerminalOpened()
        }
    }

    // 全局黑底：window 主题是 Light（白），Tab 页有 Scaffold 画底但 chat/space 路由没有，
    // 在 NavHost 外统一画一层，避免未画背景的路由透出白底
    Box(Modifier.fillMaxSize().background(C.Bg)) {
        NavHost(navController = nav, startDestination = start) {
            composable<Onboarding> {
                OnboardingScreen(
                    snapshot = snapshot,
                    onConnect = vm::connect,
                    onScanPair = { nav.navigate(ScanPair) },
                )
            }
            composable<ScanPair>(enterTransition = noEnter, exitTransition = noExit, popEnterTransition = noEnter, popExitTransition = noExit) {
                ScanPairScreen(onBack = { nav.popBackStack() }, onConnect = vm::connect)
            }
            composable<Main>(enterTransition = noEnter, exitTransition = noExit) {
                MainTabs(vm, snapshot, nav)
            }
            composable<Space>(enterTransition = noEnter, exitTransition = noExit, popEnterTransition = noEnter, popExitTransition = noExit) { entry ->
                val space = entry.toRoute<Space>()
                Box(Modifier.fillMaxSize()) {
                    SpaceInnerScreen(snapshot, space = space.name, onBack = { nav.popBackStack() }, onOpen = { nav.navigate(Chat(it)) })
                }
            }
            composable<Chat>(enterTransition = noEnter, exitTransition = noExit, popEnterTransition = noEnter, popExitTransition = noExit) { entry ->
                val chat = entry.toRoute<Chat>()
                // 只在进入/换会话时开一次：直接写在组合体里会随每次 snapshot 变化重跑，
                // open() 清空 messages → 桥回新快照 → 又重组又重开，消息永远被清（曾表现为点开 session 空白）
                LaunchedEffect(chat.terminal) { vm.openChat(chat.terminal) }
                ChatScreen(
                    snapshot = snapshot,
                    draft = snapshot.draft,
                    onDraftChange = vm::updateDraft,
                    onBack = { nav.popBackStack() },
                    onSend = vm::sendText,
                    onRetry = vm::retrySend,
                    onReopen = vm::reopenChat,
                    onInterrupt = { report -> vm.interrupt(onFail = report) },
                    onAnswer = vm::answerPrompt,
                    onLoadEarlier = vm::loadEarlier,
                )
            }
        }
    }
}

/** 主三 Tab = HorizontalPager + 悬浮玻璃胶囊（pad 05 票用户拍板 liquid glass 形态）：
 *  胶囊悬浮列表之上（穿行），列表自留 glass.list-clearance 底部余量保末项可点。
 *  Haze 1.x：API 31+ 走 hazeSource/hazeChild 真背景模糊（blur 20dp + veil tint）；
 *  API 30（本机）Haze 的回退会把 tint 涂成方块底（实锤截图），故不走 hazeChild，
 *  FloatingTabBar 自带的圆角内 GlassVeil 即为效果。 */
@Composable
private fun MainTabs(vm: AppViewModel, snapshot: Snapshot, nav: NavHostController) {
    val pagerState = rememberPagerState { MainTab.entries.size } // userScrollEnabled=false：禁横滑（用户拍板无动画）
    val scope = rememberCoroutineScope()
    val hazeState = rememberHazeState()
    Box(Modifier.fillMaxSize().background(C.Bg)) {
        HorizontalPager(
            state = pagerState,
            userScrollEnabled = false,
            modifier = Modifier.fillMaxSize().hazeSource(hazeState),
        ) { page ->
            when (MainTab.entries[page]) {
                MainTab.Inbox -> InboxScreen(snapshot, onOpen = { nav.navigate(Chat(it)) })
                MainTab.Spaces -> SpacesScreen(snapshot, onOpen = { nav.navigate(Chat(it)) }, onOpenSpace = { nav.navigate(Space(it)) })
                MainTab.Settings -> SettingsScreen(
                    snapshot,
                    onConnect = vm::connect,
                    onDisconnect = vm::disconnect,
                    onScanPair = { nav.navigate(ScanPair) },
                )
            }
        }
        FloatingTabBar(
            tabs = MainTab.entries.map { TabSpec(it.label, it.filledIcon) },
            selected = pagerState.currentPage,
            onSelect = { index -> scope.launch { pagerState.scrollToPage(index) } },
            modifier = if (Build.VERSION.SDK_INT >= 31) {
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 14.dp)
                    .hazeChild(
                        hazeState,
                        // API 31+ 真背景模糊：veil tint（用户拍板 ≈90% 透）+ 20dp blur
                        style = HazeStyle(
                            backgroundColor = C.Bg,
                            tints = listOf(HazeTint(Color.Black.copy(alpha = 0.10f))),
                            blurRadius = 20.dp,
                            noiseFactor = 0.04f,
                        ),
                    )
            } else {
                // API 30：Haze 回退会把 tint 涂成方块底——只用圆角内 GlassVeil
                Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 14.dp)
            },
        )
    }
}

private val MainTab.filledIcon
    get() = when (this) {
        MainTab.Inbox -> Icons.Filled.Inbox
        MainTab.Spaces -> Icons.Filled.GridView
        MainTab.Settings -> Icons.Filled.Settings
    }
