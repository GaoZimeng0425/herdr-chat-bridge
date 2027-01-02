package dev.local.herdrchat.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.WindowAdaptiveInfo
import androidx.compose.material3.adaptive.layout.AnimatedPane
import androidx.compose.material3.adaptive.layout.ListDetailPaneScaffold
import androidx.compose.material3.adaptive.navigation.rememberListDetailPaneScaffoldNavigator
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import dev.local.herdrchat.chat.ListFolders
import dev.local.herdrchat.chat.NewSessionDraft
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.spaceKey
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * pad 双栏 shell（android-pad 02 票，Expanded ≥840dp）：ListDetailPaneScaffold——
 * 左列 = tab 内容（Inbox 分组列表 / Spaces 列表→空间内下钻）+ 底部 [Inbox|Spaces]
 * 胶囊 + ⚙ 行（floating-tab-bar 同件复用；列表穿行其下、glass.list-clearance 底隙）；
 * 右 pane = 选中会话聊天常驻（blocked 确认面板照常停靠 Composer 上方）/ ⚙ 设置 /
 * 未选中空态。
 *
 * 选中会话是 shell 内部状态而非路由 push：状态由调用方持有（saveable——旋转/跨
 * 840 断点不丢），本组件不碰 navigator 的导航——双栏常显列表，无「返回列表」概念，
 * 系统返回键语义不被污染；navigator 只供 directive（paneScaffoldDirectiveFor，01 票
 * 纯函数）与 scaffoldState。
 *
 * info 参数注入保 Preview 确定性（不依赖 Robolectric 窗口测量）；hazeState=null
 * 跳过 blur 通道（Robolectric 基线走 veil 形，真机 blur 眼验）。
 */
@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
fun PadShell(
    snapshot: Snapshot,
    info: WindowAdaptiveInfo,
    selected: String?,
    onSelect: (Agent) -> Unit,
    leftTab: Int,
    onSelectTab: (Int) -> Unit,
    settingsOpen: Boolean,
    onToggleSettings: () -> Unit,
    drilledSpace: String?,
    onDrill: (String?) -> Unit,
    detail: @Composable (selected: String?, settingsOpen: Boolean) -> Unit,
    searchOpen: Boolean,
    onSetSearch: (Boolean) -> Unit,
    hazeState: HazeState? = null,
    autoFocusSearch: Boolean = true,
    onOpenUsage: () -> Unit = {},
    /** 新建面板（new-space-and-session 03）：左栏的列表页都能点「+」。 */
    createSheet: CreateSheetUi = CreateSheetUi(),
    onOpenCreate: () -> Unit = {},
    listFolders: ListFolders?,
    onCreateSession: (NewSessionDraft) -> Unit = {},
    onDismissCreate: () -> Unit = {},
) {
    val navigator = rememberListDetailPaneScaffoldNavigator(
        scaffoldDirective = paneScaffoldDirectiveFor(info),
    )
    ListDetailPaneScaffold(
        // 左右两侧的系统栏 / 刘海在整个双栏外面让掉；上下由两栏各自处理（会话页要铺到系统栏底下）
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
        directive = navigator.scaffoldDirective,
        scaffoldState = navigator.scaffoldState,
        listPane = {
            AnimatedPane {
                PadListPane(
                    snapshot = snapshot,
                    leftTab = leftTab,
                    onSelectTab = onSelectTab,
                    drilledSpace = drilledSpace,
                    onDrill = onDrill,
                    onSelect = onSelect,
                    settingsOpen = settingsOpen,
                    onToggleSettings = onToggleSettings,
                    searchOpen = searchOpen,
                    onSetSearch = onSetSearch,
                    hazeState = hazeState,
                    autoFocusSearch = autoFocusSearch,
                    onOpenUsage = onOpenUsage,
                    createSheet = createSheet,
                    onOpenCreate = onOpenCreate,
                    listFolders = listFolders,
                    onCreateSession = onCreateSession,
                    onDismissCreate = onDismissCreate,
                )
            }
        },
        detailPane = {
            AnimatedPane {
                Box(Modifier.fillMaxSize().background(C.Bg)) {
                    detail(selected, settingsOpen)
                }
            }
        },
    )
}

/**
 * 左列：tab 内容 + 底部悬浮胶囊行（[Inbox|Spaces] + ⚙，floating-tab-bar 同件）。
 * 胶囊不占布局位，列表穿行其下——底部余量由各列表自带 glass.list-clearance 承担。
 */
@Composable
private fun PadListPane(
    snapshot: Snapshot,
    leftTab: Int,
    onSelectTab: (Int) -> Unit,
    drilledSpace: String?,
    onDrill: (String?) -> Unit,
    onSelect: (Agent) -> Unit,
    settingsOpen: Boolean,
    onToggleSettings: () -> Unit,
    searchOpen: Boolean,
    onSetSearch: (Boolean) -> Unit,
    hazeState: HazeState?,
    autoFocusSearch: Boolean,
    onOpenUsage: () -> Unit,
    createSheet: CreateSheetUi,
    onOpenCreate: () -> Unit,
    listFolders: ListFolders?,
    onCreateSession: (NewSessionDraft) -> Unit,
    onDismissCreate: () -> Unit,
) {
    // 系统返回键先收起左栏搜索（回到 Inbox），不越级退出
    BackHandler(enabled = searchOpen && leftTab == 0) { onSetSearch(false) }
    // 搜索页显示时左栏不挂「按下即失焦」：它有自己的输入框（进页自动聚焦），
    // 而 clearFocus 清的是整个窗口的焦点，挂着会把搜索框自己清掉
    val searchShowing = searchOpen && leftTab == 0
    Box(Modifier.fillMaxSize().verticalSafeDrawingPadding().blurOnPress(enabled = !searchShowing)) {
        Column(
            Modifier
                .fillMaxSize()
                .then(if (hazeState != null) Modifier.hazeSource(hazeState) else Modifier),
        ) {
            Box(Modifier.weight(1f)) {
                when (leftTab) {
                    // 搜索占左栏（parity-1-discover 04）：点会话 = 选中并在右栏打开；点空间 = 左栏切 Spaces 并下钻
                    0 -> if (searchOpen) {
                        SearchScreen(
                            snapshot,
                            onBack = { onSetSearch(false) },
                            onOpen = onSelect,
                            onOpenSpace = { key ->
                                onSetSearch(false)
                                onSelectTab(1)
                                onDrill(key)
                            },
                            autoFocus = autoFocusSearch,
                        )
                    } else {
                        InboxScreen(snapshot, onOpen = onSelect, onOpenSearch = { onSetSearch(true) }, onOpenUsage = onOpenUsage)
                    }
                    else ->
                        if (drilledSpace == null) {
                            SpacesScreen(snapshot, onOpenSpace = onDrill)
                        } else {
                            SpaceInnerScreen(
                                snapshot,
                                space = drilledSpace,
                                onBack = { onDrill(null) },
                                onOpen = onSelect,
                            )
                        }
                }
            }
        }
        // 浮动「+」与新建面板（new-space-and-session 03）：左栏的列表页都能新建；搜索占左栏时不放按钮
        // （搜索列表没给它留位，放了会挡住末行）
        CreateSessionEntry(
            ui = createSheet,
            spaces = snapshot.spaces,
            listFolders = listFolders,
            onOpen = onOpenCreate,
            onDismiss = onDismissCreate,
            onCreate = onCreateSession,
            showFab = !searchShowing,
        )
        FloatingTabBar(
            tabs = listOf(
                inboxTabSpec(snapshot.agents),
                TabSpec("Spaces", HerdrIcons.Spaces),
            ),
            selected = leftTab,
            onSelect = onSelectTab,
            hazeState = hazeState,
            trailing = { PadSettingsCog(settingsOpen, onToggleSettings) },
            modifier = Modifier
                .align(Alignment.BottomCenter)
                // glass.tab-bottom
                .padding(bottom = 14.dp),
        )
    }
}

/**
 * ⚙ 设置钮（02 票）：floating-tab-bar 同款玻璃语言的 trailing 槽项——进同一胶囊，
 * 选中=chip 语言浅底黑字；设置进右 pane，点任一会话让位回聊天（调用方语义）。
 * 触达分层：外层 minimumInteractiveComponentSize（48dp 最小触达，Composer 先例；
 * 胶囊 Row 的 CircleShape clip 裁住涟漪），内层维持 35dp 视觉与 tab 小胶囊一致。
 */
@Composable
private fun PadSettingsCog(selected: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .minimumInteractiveComponentSize()
            .clip(CircleShape) // 总规矩 7：clip 先于 clickable（外层透明触达层）
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .clip(CircleShape)
                .background(if (selected) C.Light else Color.Transparent, CircleShape)
                .padding(horizontal = 14.dp, vertical = 8.dp),
        ) {
            Icon(
                HerdrIcons.Settings,
                contentDescription = "设置",
                tint = if (selected) C.OnLight else C.T2,
                modifier = Modifier.size(19.dp),
            )
        }
    }
}

// —— Roborazzi 基线（02 票缝二）：假 WindowAdaptiveInfo 注入保确定性；hazeState
// 缺省 null（基线=veil 形）；840/1280 双栏 × 常态/空态/Spaces/下钻/设置 ——

/** 预览夹具里的空间没有 id（旧 bridge 的形态）：空间的身份退回「name:名字」，下钻的状态要用它而不是裸名字。 */
private val previewLabSpace = spaceKey(Space(name = "LAB"))

/** 预览共用 detail 槽（Preview 无 vm 环境，回调全空；生产装配在 MainShell）。 */
private fun padDetailStub(): @Composable (String?, Boolean) -> Unit = { sel, settingsOpen ->
    when {
        settingsOpen -> SettingsScreen(
            padPreviewSnapshot(),
            onConnect = { _, _ -> },
            onDisconnect = {},
            onScanPair = {},
        )
        sel == null -> CardArea { EmptyCard("从左侧选择一个会话") }
        else -> ChatScreen(
            snapshot = padPreviewSnapshot(selected = sel),
            draft = "",
            onDraftChange = {},
            onBack = {},
            onSend = {},
            onRetry = {},
            onReopen = {},
            onInterrupt = {},
            onAnswer = { _, _ -> },
            onAnswerQuestion = { _, _ -> },
            onLoadEarlier = {},
            onLoadThrough = { _, _ -> false },
            loadSessionInfo = null,
            loadImage = null,
            loadToolDetail = previewToolDetail,
            showBack = false,
        )
    }
}

@Composable
private fun padShellPreview(
    selected: String?,
    leftTab: Int = 0,
    settingsOpen: Boolean = false,
    drilledSpace: String? = null,
    searchOpen: Boolean = false,
    snapshot: Snapshot = padPreviewSnapshot(selected = selected),
    width: Int,
) {
    HerdrTheme {
        PadShell(
            snapshot = snapshot,
            info = padWindowInfo(width.toFloat(), 832f),
            selected = selected,
            onSelect = {},
            leftTab = leftTab,
            onSelectTab = {},
            settingsOpen = settingsOpen,
            onToggleSettings = {},
            drilledSpace = drilledSpace,
            onDrill = {},
            detail = padDetailStub(),
            listFolders = null,
            searchOpen = searchOpen,
            onSetSearch = {},
            // 基线免光标闪烁
            autoFocusSearch = false,
        )
    }
}

@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellSelected840() = padShellPreview(selected = "t1", width = 840)

/** 没有会话需要你：胶囊 Inbox 格不出角标（parity-1-discover 05「角标有 / 无」的 840 档）。 */
@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellNoBadge840() = padShellPreview(
    selected = null,
    snapshot = padPreviewSnapshot().let { s ->
        s.copy(agents = s.agents.map { if (it.state == "blocked") it.copy(state = "working") else it })
    },
    width = 840,
)

@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellEmpty840() = padShellPreview(selected = null, width = 840)

@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellSpaces840() = padShellPreview(selected = null, leftTab = 1, width = 840)

@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellDrilled840() = padShellPreview(selected = null, leftTab = 1, drilledSpace = previewLabSpace, width = 840)

@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellSettings840() = padShellPreview(selected = null, settingsOpen = true, width = 840)

/** 搜索占左栏（parity-1-discover 04），右栏开着选中的会话。 */
@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellSearch840() = padShellPreview(
    selected = "t1",
    searchOpen = true,
    snapshot = searchPreviewSnapshot().copy(openTerminal = "t1", messages = padPreviewSnapshot(selected = "t1").messages, moreHistory = true),
    width = 840,
)

/** 搜索占左栏、没有任何数据时的空态（沿用 Inbox 的说法）。 */
@Preview(widthDp = 840, heightDp = 832)
@Composable
internal fun PadShellSearchEmpty840() = padShellPreview(
    selected = null,
    searchOpen = true,
    snapshot = padPreviewEmptySnapshot(),
    width = 840,
)

@Preview(widthDp = 1280, heightDp = 832)
@Composable
internal fun PadShellSelected1280() = padShellPreview(selected = "t1", width = 1280)

@Preview(widthDp = 1280, heightDp = 832)
@Composable
internal fun PadShellEmpty1280() = padShellPreview(selected = null, width = 1280)

@Preview(widthDp = 1280, heightDp = 832)
@Composable
internal fun PadShellSpaces1280() = padShellPreview(selected = null, leftTab = 1, width = 1280)

@Preview(widthDp = 1280, heightDp = 832)
@Composable
internal fun PadShellDrilled1280() = padShellPreview(selected = null, leftTab = 1, drilledSpace = previewLabSpace, width = 1280)

@Preview(widthDp = 1280, heightDp = 832)
@Composable
internal fun PadShellSettings1280() = padShellPreview(selected = null, settingsOpen = true, width = 1280)

// —— 预览假数据（铺法循 spike/pad-proto 的 protoSnapshot：全状态 agent + 工具簇 +
// markdown + 空空间；internal 供 PadShell/MainShell 两处预览共用） ——

/** 已连接、一个会话都没有。 */
internal fun padPreviewEmptySnapshot(): Snapshot = padPreviewSnapshot().copy(
    agents = emptyList(),
    spaces = emptyList(),
    bridgeStatus = dev.local.herdrchat.net.BridgeStatus(hcConnected = true, bridgeVersion = "1.0", hcVersion = "1.0"),
)

/** 消息比原型裁短（3 条不滚动）：让截图落在静止帧，不赌 animateScrollToItem 的时序。 */
internal fun padPreviewSnapshot(selected: String? = null): Snapshot {
    val now = System.currentTimeMillis()
    return Snapshot(
        connState = dev.local.herdrchat.net.BridgeState.Ready,
        agents = listOf(
            Agent(terminal = "t1", title = "重构签名体系", where = "MEETING / 2", space = "MEETING", state = "idle", stateSince = now - 190 * 60_000, pinned = true),
            Agent(terminal = "t2", title = "处理登录弹窗", where = "MEETING / 1", space = "MEETING", state = "blocked", stateSince = now - 24 * 60_000),
            Agent(terminal = "t3", title = "整理 fixtures", where = "LAB / 3", space = "LAB", state = "done", stateSince = now - 2880 * 60_000),
            Agent(terminal = "t4", title = "调研 grpc-swift-2", where = "LAB / 1", space = "LAB", state = "working", stateSince = now - 65 * 60_000, tools = 1),
            Agent(terminal = "t5", title = "weekly report", where = "DOCS / 1", space = "DOCS", state = "idle", stateSince = now - 300 * 60_000),
        ),
        spaces = listOf(
            dev.local.herdrchat.net.Space(name = "MEETING", terminals = 4, agents = 2, hottest = "working"),
            dev.local.herdrchat.net.Space(name = "LAB", terminals = 3, agents = 2, hottest = null),
            dev.local.herdrchat.net.Space(name = "DOCS", terminals = 1, agents = 0, hottest = null),
        ),
        openTerminal = selected,
        moreHistory = selected != null,
        messages = if (selected == null) {
            emptyList()
        } else {
            listOf(
                UiMessage(id = "m1", role = "user", ts = "", parts = listOf(Part.Text("把 mac/scripts/make-signing-cert.sh 改成 10 年期稳定自签证书"))),
                UiMessage(
                    id = "m2",
                    role = "assistant",
                    ts = "",
                    parts = listOf(
                        Part.Text("好，思路：\n\n1. 钥匙串里查既有证书\n2. 没有就重建，私钥留在登录钥匙串\n\n先看现状："),
                        Part.Tool("tu1", "Bash", "security find-identity", dev.local.herdrchat.net.ToolResult(ok = true, preview = "1 valid identities found")),
                    ),
                ),
                UiMessage(id = "m3", role = "user", ts = "", parts = listOf(Part.Text("跑一下试试，注意别覆盖现有证书"))),
            )
        },
        url = "ws://100.119.43.15:7790/v1",
        token = "demo-token",
    )
}
