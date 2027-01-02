package dev.local.herdrchat

import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.keepScreenOn
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.AppViewModel
import dev.local.herdrchat.ui.ChatScreen
import dev.local.herdrchat.ui.ChatVisibility
import dev.local.herdrchat.ui.CreateSessionEntry
import dev.local.herdrchat.ui.LocalSessionMenu
import dev.local.herdrchat.ui.MainShell
import dev.local.herdrchat.ui.OnboardingScreen
import dev.local.herdrchat.ui.PadLayoutMode
import dev.local.herdrchat.ui.ScanPairScreen
import dev.local.herdrchat.ui.SearchScreen
import dev.local.herdrchat.ui.SessionActionSheet
import dev.local.herdrchat.ui.Snapshot
import dev.local.herdrchat.ui.SpaceInnerScreen
import dev.local.herdrchat.ui.TerminalScreenUi
import dev.local.herdrchat.ui.TerminalScreenView
import dev.local.herdrchat.ui.TopSlotHost
import dev.local.herdrchat.ui.UsageScreen
import dev.local.herdrchat.ui.forChat
import dev.local.herdrchat.ui.padLayoutMode
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

class MainActivity : ComponentActivity() {
    /**
     * widget 行点击直达的 terminal 落点。launchMode=singleTop + CLEAR_TOP：
     * activity 已存活时系统走 [onNewIntent] 复用实例——只读首帧 intent 会静默丢
     * extra（gRPC 06 重写弄丢过 onNewIntent 处理，pad 04 票回归补回；症状=
     * app 活着时点 widget 毫无反应，只有冷启动生效）。
     */
    private val pendingTerminal = mutableStateOf<String?>(null)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        consumeTerminal(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 全屏绘制（frosted-chat）：内容铺到状态栏、导航栏底下，两条系统栏透明；要不要让开由各页自己定——
        // 会话页滚到底下，其余页面用 safeDrawingPadding 留在里面
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )
        // Android 12+ 系统启动页默认退场带 fade / 下沉动画，直接移除以避免和首帧纯黑底之间闪烁
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener { splashView ->
                splashView.remove()
            }
        }
        setContent {
            val vm: AppViewModel = viewModel(
                factory = object : ViewModelProvider.Factory {
                    @Suppress("UNCHECKED_CAST")
                    override fun <T : ViewModel> create(modelClass: Class<T>): T =
                        AppViewModel(applicationContext) as T
                },
            )
            // adb 配置直通：am start --es url … --es token …（免手机手输；冷启动语义）
            intent.getStringExtra("url")?.let { url ->
                intent.getStringExtra("token")?.let { token ->
                    vm.connect(url, token)
                    intent.removeExtra("url")
                    intent.removeExtra("token")
                }
            }
            // widget 直达首帧（冷启动）：SideEffect 落地后消费（不在组合期写状态），
            // removeExtra 保证重组幂等；后续新 intent 走 onNewIntent。
            // 未配置时 extra 留在状态里待配置，配置就绪即直达（RootNav gate）
            SideEffect { consumeTerminal(intent) }
            // 字体档位取自 app 状态，改设置立刻全 app 生效。初值同步取快照里的当前值：转屏重建 Activity 时
            // ViewModel 还活着，非标准档位不会先闪一帧标准字号
            val fontScaleFlow = remember(vm) { vm.snapshot.map { it.fontScale }.distinctUntilChanged() }
            val fontScale by fontScaleFlow.collectAsStateWithLifecycle(initialValue = vm.snapshot.value.fontScale)
            HerdrTheme(fontScale = fontScale) {
                RootNav(
                    vm,
                    pendingTerminal.value,
                    onTerminalOpened = { pendingTerminal.value = null },
                    onRequestTerminal = { pendingTerminal.value = it },
                )
            }
        }
    }

    /** 首帧（冷启动）/新 intent（onNewIntent）的 terminal 消费单点。 */
    private fun consumeTerminal(intent: Intent) {
        intent.getStringExtra(EXTRA_TERMINAL)?.let {
            pendingTerminal.value = it
            intent.removeExtra(EXTRA_TERMINAL)
        }
    }

    companion object {
        /** widget 行点击直达的 extra 键（StatusWidget PendingIntent 同键，改名两端同 commit）。 */
        const val EXTRA_TERMINAL = "terminal"
    }
}

/** 会话页之外的整页：留在系统栏、刘海与软键盘之内。 */
@Composable
private fun InsideBars(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize().safeDrawingPadding()) { content() }
}

// 用户拍板：不要任何动画——所有转场 None（瞬切）
private val noEnter: (AnimatedContentTransitionScope<NavBackStackEntry>.() -> EnterTransition) =
    { EnterTransition.None }
private val noExit: (AnimatedContentTransitionScope<NavBackStackEntry>.() -> ExitTransition) =
    { ExitTransition.None }

/** 冷启动路由闸门：配对偏好首帧未读完前停在 Pending（纯黑底），避免先闪引导页再切主界面。 */
internal enum class StartGate { Pending, Onboarding, Main }

internal fun startGateFor(snapshot: Snapshot): StartGate = when {
    !snapshot.prefsLoaded -> StartGate.Pending
    snapshot.url.isNotBlank() && snapshot.token.isNotBlank() -> StartGate.Main
    else -> StartGate.Onboarding
}

@Composable
fun RootNav(
    vm: AppViewModel,
    pendingTerminal: String? = null,
    onTerminalOpened: () -> Unit = {},
    /** 根导航内部产生的「打开这条会话」需求写回给外层的 pendingTerminal（新建成之后的跳转）。 */
    onRequestTerminal: (String?) -> Unit = {},
) {
    val snapshot by vm.snapshot.collectAsStateWithLifecycle()
    val createSheet by vm.createSheet.collectAsStateWithLifecycle()
    val nav = rememberNavController()
    val gate = startGateFor(snapshot)
    val configured = gate == StartGate.Main

    // —— pad 双栏 shell 状态（android-pad 02 票）：根级持有 + saveable——旋转/跨 840
    // 断点不丢；手机 push 的 Chat/Space 路由也回写 selected/drill，展开时双栏无缝接管 ——
    var shellSelected by rememberSaveable { mutableStateOf<String?>(null) }
    var leftTab by rememberSaveable { mutableIntStateOf(0) } // 0=Inbox 1=Spaces；设置是 settingsOpen（手机=第 3 tab）
    var settingsOpen by rememberSaveable { mutableStateOf(false) }
    var drilledSpace by rememberSaveable { mutableStateOf<String?>(null) }
    var searchOpen by rememberSaveable { mutableStateOf(false) } // pad 左栏的搜索页（手机走 Search 路由）

    val twoPane = padLayoutMode(currentWindowAdaptiveInfo().windowSizeClass.minWidthDp) == PadLayoutMode.TwoPane

    // 从外部直达某个会话（widget 行点击、顶部横幅点击共用）
    val jumpToTerminal: (String) -> Unit = { terminal ->
        if (twoPane) {
            // 双栏直达 = shell 选中（流由 MainShell 的 LaunchedEffect(selected) 恰开一次）
            shellSelected = terminal
            settingsOpen = false
            nav.navigate(Main) {
                launchSingleTop = true
                popUpTo<Main> { inclusive = false } // 手机 push 残流（Chat/Space）一并回壳
            }
        } else {
            vm.openChat(terminal)
            nav.navigate(Chat(terminal))
        }
    }

    // 新建成的会话直接打开（new-space-and-session 03）：并进 deep-link 的同一个入口
    val createdTerminal by vm.createdTerminal.collectAsStateWithLifecycle()
    if (createdTerminal != null && configured) {
        LaunchedEffect(createdTerminal) {
            onRequestTerminal(createdTerminal)
            vm.consumeCreatedTerminal()
        }
    }

    if (pendingTerminal != null && configured) {
        LaunchedEffect(pendingTerminal, twoPane) {
            jumpToTerminal(pendingTerminal)
            onTerminalOpened()
        }
    }

    // 标签页关掉了：开着那条会话的页面退回列表
    val closedTerminals by vm.closedTerminals.collectAsStateWithLifecycle()
    if (closedTerminals.isNotEmpty()) {
        LaunchedEffect(closedTerminals) {
            if (shellSelected in closedTerminals) shellSelected = null
            if (nav.currentBackStackEntry?.destination?.hasRoute<Chat>() == true) {
                val route = nav.currentBackStackEntry?.toRoute<Chat>()
                if (route?.terminal in closedTerminals) nav.popBackStack()
            }
            vm.consumeClosedTerminals()
        }
    }
    val sessionMenu by vm.sessionActions.menu.collectAsStateWithLifecycle()

    // app 前后台如实报告给横幅抑制闸（parity-1-discover 05；同 ChatVisibility 的生命周期收集方式）
    LifecycleStartEffect(Unit) {
        vm.setForeground(true)
        onStopOrDispose { vm.setForeground(false) }
    }

    // 全局纯黑底（与 Theme.HerdrChat 一致）：偏好首帧读盘期间不挂载 NavHost，
    // 既不闪引导页，也在所有路由下兜住背景色。
    // 设置页「保持屏幕常亮」开着（moshi-parity 01）：配对后的整棵树挂 keepScreenOn——列表页与会话页都不熄屏；
    // 引导 / 扫码期间不挂（没连上 Mac，看板没东西可看）
    Box(
        Modifier
            .fillMaxSize()
            .background(C.Bg)
            .then(if (snapshot.keepScreenOn && gate == StartGate.Main) Modifier.keepScreenOn() else Modifier),
    ) {
        CompositionLocalProvider(LocalSessionMenu provides { agent: Agent -> vm.sessionActions.open(agent.terminal) }) {
            if (gate != StartGate.Pending) {
                val start: Any = if (gate == StartGate.Main) Main else Onboarding
                NavHost(
                    navController = nav,
                    startDestination = start,
                    enterTransition = noEnter,
                    exitTransition = noExit,
                    popEnterTransition = noEnter,
                    popExitTransition = noExit,
                ) {
                    composable<Onboarding> {
                        InsideBars {
                            OnboardingScreen(
                                snapshot = snapshot,
                                onConnect = vm::connect,
                                onScanPair = { nav.navigate(ScanPair) },
                            )
                        }
                    }
                    composable<ScanPair> {
                        InsideBars {
                            ScanPairScreen(
                                onBack = { nav.popBackStack() },
                                onConnect = { pairing -> vm.connect(pairing) },
                            )
                        }
                    }
                    composable<Main> {
                        // 收窄（跨断点回到手机）时左栏开着搜索：改由 Search 路由接管（同 Space / Chat 的跨断点衔接）
                        LaunchedEffect(twoPane) {
                            if (!twoPane && searchOpen && leftTab == 0) {
                                searchOpen = false
                                nav.navigate(Search)
                            }
                        }
                        MainShell(
                            snapshot = snapshot,
                            vm = vm,
                            selected = shellSelected,
                            onSelect = { agent ->
                                if (agent.isAgent) {
                                    shellSelected = agent.terminal
                                    settingsOpen = false // ⚙ 让位回聊天（02 票）
                                } else {
                                    // 普通程序子会话：双栏右栏是聊天 pane，装不了终端画面——整页推只读终端画面
                                    nav.navigate(TerminalScreen(agent.terminal))
                                }
                            },
                            leftTab = leftTab,
                            onSelectTab = { leftTab = it },
                            settingsOpen = settingsOpen,
                            onSetSettings = { settingsOpen = it },
                            drilledSpace = drilledSpace,
                            onDrill = { drilledSpace = it },
                            onOpen = { agent ->
                                nav.navigate(agentRoute(agent))
                            },
                            onOpenSpace = { nav.navigate(Space(it)) },
                            onScanPair = { nav.navigate(ScanPair) },
                            searchOpen = searchOpen,
                            onSetSearch = { searchOpen = it },
                            onOpenSearch = { nav.navigate(Search) },
                            onOpenUsage = { nav.navigate(Usage) },
                        )
                    }
                    composable<Usage> {
                        InsideBars {
                            UsageScreen(
                                usage = snapshot.accountUsage,
                                reminder = snapshot.usageReminder,
                                onReminderChange = vm::setUsageReminder,
                                onBack = { nav.popBackStack() },
                            )
                        }
                    }
                    composable<Search> {
                        // 展开（跨断点）时的 push 残流：记回 shell 状态后由双栏左栏接管（同 Space / Chat 路由）
                        LaunchedEffect(twoPane) {
                            if (twoPane) {
                                leftTab = 0
                                searchOpen = true
                                nav.popBackStack()
                            }
                        }
                        InsideBars {
                            SearchScreen(
                                snapshot = snapshot,
                                onBack = { nav.popBackStack() },
                                onOpen = { agent -> nav.navigate(agentRoute(agent)) },
                                onOpenSpace = { nav.navigate(Space(it)) },
                            )
                        }
                    }
                    composable<Space> { entry ->
                        val space = entry.toRoute<Space>()
                        // 展开（跨断点）时的 push 残流：下钻记回 shell 状态后双栏接管（02 票）
                        LaunchedEffect(space.key, twoPane) {
                            if (twoPane) {
                                drilledSpace = space.key
                                nav.popBackStack()
                            }
                        }
                        Box(Modifier.fillMaxSize().safeDrawingPadding()) {
                            SpaceInnerScreen(snapshot, space = space.key, onBack = { nav.popBackStack() }, onOpen = { agent ->
                                nav.navigate(agentRoute(agent))
                            })
                            // 空间内页的浮动「+」：默认就建在这个空间里
                            CreateSessionEntry(
                                createSheet,
                                snapshot.spaces,
                                listFolders = vm::listFolders,
                                onOpen = { vm.openCreateSheet(space.key) },
                                onDismiss = vm::closeCreateSheet,
                                onCreate = vm::createSession,
                            )
                        }
                    }
                    composable<Chat> { entry ->
                        val chat = entry.toRoute<Chat>()
                        // 只在进入/换会话时开一次：直接写在组合体里会随每次 snapshot 变化重跑，
                        // open() 清空 messages → 桥回新快照 → 又重组又重开，消息永远被清（曾表现为点开 session 空白）。
                        // twoPane 入 key：跨 840 断点即重跑（重开流+双栏接管），不依赖 activity 必然重建
                        var opened by remember(chat.terminal) { mutableStateOf(false) }
                        LaunchedEffect(chat.terminal, twoPane) {
                            vm.openChat(chat.terminal, entering = true)
                            opened = true
                            shellSelected = chat.terminal // 记给双栏：展开时右 pane 无缝接管
                            if (twoPane) nav.popBackStack()
                        }
                        val chatSnapshot = snapshot.forChat(chat.terminal, entering = !opened)
                        ChatScreen(
                            snapshot = chatSnapshot,
                            draft = chatSnapshot.draft,
                            onDraftChange = vm::updateDraft,
                            onBack = { nav.popBackStack() },
                            onSend = vm::sendText,
                            onRetry = vm::retrySend,
                            onReopen = vm::reopenChat,
                            onInterrupt = { report -> vm.interrupt(onFail = report) },
                            onAnswer = vm::answerPermission,
                            onAnswerQuestion = vm::answerQuestion,
                            onLoadEarlier = { report -> vm.loadEarlier(onExpired = report) },
                            onLoadThrough = vm::loadThrough,
                            loadSessionInfo = vm::sessionInfo,
                            loadImage = vm::projectedImage,
                            loadToolDetail = vm::toolDetail,
                            showBack = !twoPane,
                            onRetryCommands = vm::retryCommands,
                            // 活动 pill 的面板里点子会话：同列表卡片的分法进会话页 / 只读终端画面
                            onOpenAgent = { nav.navigate(agentRoute(it)) },
                        )
                        // 会话页在返回栈顶且 app 在前台才算「在眼前」：写已读只认真可见。
                        // 双栏下这个路由马上会被弹掉、由右栏接管（上面的 LaunchedEffect）——可见性只由右栏那份报告，
                        // 否则同一会话两份报告，路由的「不可见」可能晚到一步，把右栏的「可见」清掉
                        if (!twoPane) ChatVisibility(chat.terminal, onVisibleChange = vm::setChatVisible)
                    }
                    composable<TerminalScreen> { entry ->
                        val route = entry.toRoute<TerminalScreen>()
                        // 进入页面时读一次屏；之后只由「刷新」钮触发（不自动轮询）
                        LaunchedEffect(route.terminal) { vm.loadTerminalScreen(route.terminal) }
                        InsideBars {
                            TerminalScreenView(
                                title = snapshot.agents.firstOrNull { it.terminal == route.terminal }?.title?.ifBlank { null } ?: route.terminal,
                                state = if (snapshot.terminalScreenTerminal == route.terminal) snapshot.terminalScreen else TerminalScreenUi.Loading,
                                onRefresh = { vm.loadTerminalScreen(route.terminal) },
                                onBack = { nav.popBackStack() },
                            )
                        }
                    }
                }
            }
        }
        SessionActionSheet(
            menu = sessionMenu,
            agents = snapshot.agents,
            onPin = vm.sessionActions::setPinned,
            onAskClose = vm.sessionActions::askClose,
            onConfirmClose = vm.sessionActions::confirmClose,
            onDismiss = vm.sessionActions::dismiss,
        )
        // 根布局顶部全局插槽：悬浮于所有页面之上、不挤压内容（pad 横跨两栏）
        TopSlotHost(
            slot = snapshot.topSlot,
            onOpenBanner = { jumpToTerminal(it.terminal) },
            onDismissBanner = vm::dismissBanner,
            modifier = Modifier.align(Alignment.TopCenter),
        )
    }
}
