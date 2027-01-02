package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import dev.local.herdrchat.chat.ListFolders
import dev.local.herdrchat.chat.NewSessionDraft
import dev.local.herdrchat.chat.ToolVisibility
import dev.local.herdrchat.chat.needsYouCount
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.ui.theme.HerdrTheme

/** 主 Tab（页序即 pager 下标）。手机三 Tab；pad 双栏只有 Inbox/Spaces 两 tab + ⚙。 */
internal enum class MainTab(val label: String) {
    Inbox("Inbox"),
    Spaces("Spaces"),
    Settings("设置"),
}

private val MainTab.icon
    get() = when (this) {
        MainTab.Inbox -> HerdrIcons.Inbox
        MainTab.Spaces -> HerdrIcons.Spaces
        MainTab.Settings -> HerdrIcons.Settings
    }

/**
 * Main 路由壳（android-pad 02 票）：padLayoutMode 分流——TwoPane（≥840dp）走
 * PadShell 双栏；Phone 一切照旧（含 600——spec 拍板，零回归）。
 * shell 状态由 RootNav 持有传参（saveable，旋转/跨断点不丢），本组件无状态。
 */
@Composable
internal fun MainShell(
    snapshot: Snapshot,
    vm: AppViewModel,
    selected: String?,
    onSelect: (Agent) -> Unit,
    leftTab: Int,
    onSelectTab: (Int) -> Unit,
    settingsOpen: Boolean,
    onSetSettings: (Boolean) -> Unit,
    drilledSpace: String?,
    onDrill: (String?) -> Unit,
    onOpen: (Agent) -> Unit,
    onOpenSpace: (String) -> Unit,
    onScanPair: () -> Unit,
    searchOpen: Boolean,
    onSetSearch: (Boolean) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenUsage: () -> Unit = {},
) {
    val info = currentWindowAdaptiveInfo()
    val createSheet by vm.createSheet.collectAsStateWithLifecycle()
    if (padLayoutMode(info.windowSizeClass.minWidthDp) == PadLayoutMode.TwoPane) {
        val hazeState = rememberHazeState()
        // 双栏选中即开会话（恰开一次纪律，同 Chat 路由的 LaunchedEffect(terminal)——
        // 写在组合体里会随 snapshot 变化重跑 → 无限重开清空消息，HANDOFF 历史坑）。
        // openTerminal 已等于 selected 时跳过（手机 push 展开、重进 Main 的回写不重开）
        LaunchedEffect(selected) {
            // 读最新的：界面手里的 snapshot 可能晚一步，连点 A→B→A 时会误以为 A 还开着
            if (selected != null && vm.snapshot.value.openTerminal != selected) vm.openChat(selected, entering = true)
        }
        PadShell(
            snapshot = snapshot,
            info = info,
            selected = selected,
            onSelect = onSelect,
            leftTab = leftTab,
            onSelectTab = onSelectTab,
            settingsOpen = settingsOpen,
            onToggleSettings = { onSetSettings(!settingsOpen) },
            drilledSpace = drilledSpace,
            onDrill = onDrill,
            searchOpen = searchOpen,
            onSetSearch = onSetSearch,
            onOpenUsage = onOpenUsage,
            createSheet = createSheet,
            // 左栏正停在某个空间里时，「+」默认就建在这个空间
            onOpenCreate = { vm.openCreateSheet(drilledSpace) },
            listFolders = vm::listFolders,
            onCreateSession = vm::createSession,
            onDismissCreate = vm::closeCreateSheet,
            hazeState = hazeState,
            detail = { sel, settingsShown ->
                when {
                    settingsShown -> Box(Modifier.fillMaxSize().verticalSafeDrawingPadding()) {
                        SettingsScreen(
                            snapshot,
                            onConnect = vm::connect,
                            onDisconnect = vm::disconnect,
                            onScanPair = onScanPair,
                            toolVisibility = snapshot.toolVisibility,
                            onToolVisibilityChange = vm::setToolVisibility,
                            fontScale = snapshot.fontScale,
                            onFontScaleChange = vm::setFontScale,
                            keepScreenOn = snapshot.keepScreenOn,
                            onKeepScreenOnChange = vm::setKeepScreenOn,
                        )
                    }
                    sel == null -> Box(Modifier.fillMaxSize().verticalSafeDrawingPadding()) {
                        CardArea { EmptyCard("从左侧选择一个会话") }
                    }
                    else -> {
                        val chatSnapshot = snapshot.forChat(sel)
                        ChatScreen(
                            snapshot = chatSnapshot,
                            draft = chatSnapshot.draft,
                            onDraftChange = vm::updateDraft,
                            onBack = {},
                            onSend = vm::sendText,
                            onRetry = vm::retrySend,
                            onReopen = vm::reopenChat,
                            onInterrupt = { report -> vm.interrupt(onFail = report) },
                            onAnswer = vm::answerPermission,
                            onAnswerQuestion = vm::answerQuestion,
                            onLoadEarlier = { report -> vm.loadEarlier(onExpired = report) },
                            onLoadThrough = vm::loadThrough,
                            // 双栏：左列列表常显，返回箭头无意义
                            showBack = false,
                            onRetryCommands = vm::retryCommands,
                            loadSessionInfo = vm::sessionInfo,
                            loadImage = vm::projectedImage,
                            loadToolDetail = vm::toolDetail,
                            // 活动 pill 的面板里点子会话（moshi-parity 07）：双栏 = 选中它（普通程序子会话由 onSelect 整页推终端画面）
                            onOpenAgent = onSelect,
                        )
                        // 右栏显示这个会话时才算「在眼前」（切到设置就不算）：写已读只认真可见
                        ChatVisibility(sel, onVisibleChange = vm::setChatVisible)
                    }
                }
            },
        )
    } else {
        PhoneTabs(
            snapshot = snapshot,
            tab = if (settingsOpen) 2 else leftTab,
            onSelectTab = { index ->
                when (index) {
                    2 -> onSetSettings(true)
                    else -> {
                        onSelectTab(index)
                        onSetSettings(false)
                    }
                }
            },
            onOpen = onOpen,
            onToolVisibilityChange = vm::setToolVisibility,
            onFontScaleChange = vm::setFontScale,
            onKeepScreenOnChange = vm::setKeepScreenOn,
            onOpenSpace = onOpenSpace,
            onOpenSearch = onOpenSearch,
            onOpenUsage = onOpenUsage,
            onScanPair = onScanPair,
            onConnect = vm::connect,
            onDisconnect = vm::disconnect,
            createSheet = createSheet,
            onOpenCreate = { vm.openCreateSheet() },
            listFolders = vm::listFolders,
            onCreateSession = vm::createSession,
            onDismissCreate = vm::closeCreateSheet,
        )
    }
}

/** 胶囊 Inbox 格（手机与 pad 左栏共用）：角标 = Inbox「需要你」组条数（parity-1-discover 05）。 */
internal fun inboxTabSpec(agents: List<Agent>): TabSpec {
    val count = needsYouCount(agents)
    return TabSpec(MainTab.Inbox.label, HerdrIcons.Inbox, badge = count, badgeDescription = "$count 个需要你")
}

/**
 * 手机三 Tab = HorizontalPager + 悬浮玻璃胶囊（<840dp 形态，与现状一致零回归）。
 * tab 为受控状态（RootNav 持有 saveable，旋转/跨断点不丢）；userScrollEnabled=false
 * 禁横滑（用户拍板无动画），pager 仅作状态保持容器。
 */
@Composable
private fun PhoneTabs(
    snapshot: Snapshot,
    tab: Int,
    onSelectTab: (Int) -> Unit,
    onOpen: (Agent) -> Unit,
    onOpenSpace: (String) -> Unit,
    onScanPair: () -> Unit,
    onConnect: (String, String) -> Unit,
    onOpenSearch: () -> Unit,
    onDisconnect: () -> Unit,
    onOpenUsage: () -> Unit = {},
    onToolVisibilityChange: (ToolVisibility) -> Unit = {},
    onFontScaleChange: (FontScale) -> Unit = {},
    onKeepScreenOnChange: (Boolean) -> Unit = {},
    createSheet: CreateSheetUi = CreateSheetUi(),
    onOpenCreate: () -> Unit = {},
    listFolders: ListFolders?,
    onCreateSession: (NewSessionDraft) -> Unit = {},
    onDismissCreate: () -> Unit = {},
) {
    val pagerState = rememberPagerState { MainTab.entries.size }
    LaunchedEffect(tab) { pagerState.scrollToPage(tab) } // 受控：状态只从 hoisted tab 来（瞬切无动画）
    val hazeState = rememberHazeState()
    Box(Modifier.fillMaxSize().background(C.Bg).safeDrawingPadding()) {
        HorizontalPager(
            state = pagerState,
            userScrollEnabled = false,
            modifier = Modifier.fillMaxSize().hazeSource(hazeState),
        ) { page ->
            when (MainTab.entries[page]) {
                MainTab.Inbox -> InboxScreen(snapshot, onOpen = onOpen, onOpenSearch = onOpenSearch, onOpenUsage = onOpenUsage)
                MainTab.Spaces -> SpacesScreen(snapshot, onOpenSpace = onOpenSpace)
                MainTab.Settings -> SettingsScreen(
                    snapshot,
                    onConnect = onConnect,
                    onDisconnect = onDisconnect,
                    onScanPair = onScanPair,
                    toolVisibility = snapshot.toolVisibility,
                    onToolVisibilityChange = onToolVisibilityChange,
                    fontScale = snapshot.fontScale,
                    onFontScaleChange = onFontScaleChange,
                    keepScreenOn = snapshot.keepScreenOn,
                    onKeepScreenOnChange = onKeepScreenOnChange,
                )
            }
        }
        // 浮动「+」与新建面板（new-space-and-session 03）：Inbox / Spaces 页有，设置页不放
        CreateSessionEntry(
            ui = createSheet,
            spaces = snapshot.spaces,
            listFolders = listFolders,
            onOpen = onOpenCreate,
            onDismiss = onDismissCreate,
            onCreate = onCreateSession,
            showFab = tab != MainTab.Settings.ordinal,
        )
        FloatingTabBar(
            tabs = MainTab.entries.map { tab ->
                if (tab == MainTab.Inbox) inboxTabSpec(snapshot.agents) else TabSpec(tab.label, tab.icon)
            },
            selected = tab,
            onSelect = onSelectTab,
            hazeState = hazeState,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                // glass.tab-bottom
                .padding(bottom = 14.dp),
        )
    }
}

// —— 600 手机回归基线（02 票：<840 与现状一致；tab 由受控参数驱动）——

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun PhoneTabsInbox600() = phoneTabsPreview(tab = 0)

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun PhoneTabsEmpty600() = phoneTabsPreview(tab = 0, empty = true)

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun PhoneTabsSpaces600() = phoneTabsPreview(tab = 1)

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun PhoneTabsSettings600() = phoneTabsPreview(tab = 2)

/** 整页设置：moshi-parity 01 加的「屏幕」分区排在「工具调用」之后，一屏装不下，这张拉高把它拍进来。 */
@Preview(widthDp = 390, heightDp = 1500)
@Composable
internal fun PhoneTabsSettingsTall390() = phoneTabsPreview(tab = 2)

@Composable
private fun phoneTabsPreview(tab: Int, empty: Boolean = false) {
    HerdrTheme {
        PhoneTabs(
            snapshot = if (empty) {
                padPreviewEmptySnapshot()
            } else {
                padPreviewSnapshot()
            },
            tab = tab,
            onSelectTab = {},
            onOpen = {},
            onOpenSpace = {},
            onOpenSearch = {},
            onScanPair = {},
            onConnect = { _, _ -> },
            onDisconnect = {},
            listFolders = null,
        )
    }
}
