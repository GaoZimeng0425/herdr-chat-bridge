package dev.local.herdrchat

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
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
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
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
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            HerdrTheme {
                val vm: AppViewModel = viewModel(factory = object : ViewModelProvider.Factory {
                    @Suppress("UNCHECKED_CAST")
                    override fun <T : ViewModel> create(modelClass: Class<T>): T =
                        AppViewModel(applicationContext) as T
                })
                RootNav(vm)
            }
        }
    }
}

/** 主 Tab（同时是主路由名）。 */
enum class MainTab(val route: String, val label: String) {
    Inbox("inbox", "Inbox"),
    Spaces("spaces", "Spaces"),
    Settings("settings", "设置"),
}

// Tab 平级：短 fade（默认 700ms 是「怪」的根源）
private val tabEnter: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.EnterTransition?) =
    { fadeIn(tween(120)) }
private val tabExit: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.ExitTransition?) =
    { fadeOut(tween(90)) }

// 二级页 push：右滑入（平台惯例）；pop 反向
private val pushEnter: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.EnterTransition?) =
    { slideInHorizontally(tween(240)) { it / 3 } + fadeIn(tween(240)) }
private val pushExit: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.ExitTransition?) =
    { fadeOut(tween(180)) }
private val pushPopEnter: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.EnterTransition?) =
    { fadeIn(tween(180)) }
private val pushPopExit: (androidx.compose.animation.AnimatedContentTransitionScope<NavBackStackEntry>.() -> androidx.compose.animation.ExitTransition?) =
    { slideOutHorizontally(tween(220)) { it / 3 } + fadeOut(tween(220)) }

@Composable
fun RootNav(vm: AppViewModel) {
    val snapshot by vm.snapshot.collectAsState()
    val nav = rememberNavController()
    val configured = snapshot.url.isNotBlank() && snapshot.token.isNotBlank()
    val start = if (configured) "inbox" else "onboarding"

    NavHost(navController = nav, startDestination = start) {
        composable("onboarding") {
            OnboardingScreen(snapshot = snapshot, onConnect = vm::connect)
        }
        composable(MainTab.Inbox.route, enterTransition = tabEnter, exitTransition = tabExit, popEnterTransition = tabEnter, popExitTransition = tabExit) { TabScaffold(MainTab.Inbox, nav) { InboxScreen(snapshot, onOpen = { nav.navigate("chat/$it") }) } }
        composable(MainTab.Spaces.route, enterTransition = tabEnter, exitTransition = tabExit, popEnterTransition = tabEnter, popExitTransition = tabExit) { TabScaffold(MainTab.Spaces, nav) { SpacesScreen(snapshot, onOpen = { nav.navigate("chat/$it") }, onOpenSpace = { nav.navigate("space/$it") }) } }
        composable(MainTab.Settings.route, enterTransition = tabEnter, exitTransition = tabExit, popEnterTransition = tabEnter, popExitTransition = tabExit) { TabScaffold(MainTab.Settings, nav) { SettingsScreen(snapshot, onConnect = vm::connect, onDisconnect = vm::disconnect) } }
        composable("space/{name}", enterTransition = pushEnter, exitTransition = pushExit, popEnterTransition = pushPopEnter, popExitTransition = pushPopExit) { entry ->
            val name = entry.arguments?.getString("name") ?: return@composable
            TabScaffold(MainTab.Spaces, nav) {
                SpaceInnerScreen(snapshot, space = name, onBack = { nav.popBackStack() }, onOpen = { nav.navigate("chat/$it") })
            }
        }
        composable("chat/{terminal}", enterTransition = pushEnter, exitTransition = pushExit, popEnterTransition = pushPopEnter, popExitTransition = pushPopExit) { entry ->
            val terminal = entry.arguments?.getString("terminal") ?: return@composable
            vm.openChat(terminal)
            ChatScreen(
                snapshot = snapshot,
                onBack = { nav.popBackStack() },
                onSend = vm::sendText,
                onRetry = vm::retrySend,
                onInterrupt = vm::interrupt,
                onAnswer = vm::answerPrompt,
                onSetIndex = vm::setIndex,
                onLoadEarlier = vm::loadEarlier,
            )
        }
    }
}

@Composable
private fun TabScaffold(tab: MainTab, nav: NavHostController, content: @Composable () -> Unit) {
    Scaffold(
        containerColor = C.Bg,
        bottomBar = {
            NavigationBar(containerColor = C.Bg, tonalElevation = 0.dp) {
                for (t in MainTab.entries) {
                    val selected = t == tab
                    NavigationBarItem(
                        selected = selected,
                        onClick = {
                            nav.navigate(t.route) {
                                popUpTo(MainTab.Inbox.route) { saveState = true }
                                launchSingleTop = true
                                restoreState = true
                            }
                        },
                        icon = {
                            Icon(
                                if (selected) t.filledIcon else t.outlinedIcon,
                                contentDescription = t.label,
                            )
                        },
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
        androidx.compose.foundation.layout.Box(Modifier.fillMaxSize().padding(padding)) { content() }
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
