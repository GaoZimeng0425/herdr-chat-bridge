package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleStartEffect
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.chat.ComposerButton
import dev.local.herdrchat.chat.CursorAt
import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.StreamBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.activityFor
import dev.local.herdrchat.chat.adapterNotice
import dev.local.herdrchat.chat.applyCommand
import dev.local.herdrchat.chat.blockTimeLabels
import dev.local.herdrchat.chat.chatSubtitle
import dev.local.herdrchat.chat.composerButton
import dev.local.herdrchat.chat.composerPlaceholder
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.chat.earlierMarks
import dev.local.herdrchat.chat.isLiveTool
import dev.local.herdrchat.chat.liveToolMessage
import dev.local.herdrchat.chat.outdatedModsNotice
import dev.local.herdrchat.chat.paletteQueryFor
import dev.local.herdrchat.chat.placeholderMarks
import dev.local.herdrchat.chat.projectedCursorAt
import dev.local.herdrchat.chat.sessionStatusFor
import dev.local.herdrchat.chat.showWaitingReply
import dev.local.herdrchat.chat.shownLiveBlocks
import dev.local.herdrchat.chat.splitPlaceholders
import dev.local.herdrchat.chat.streamingBlocks
import dev.local.herdrchat.chat.turnLabels
import dev.local.herdrchat.chat.userMarks
import dev.local.herdrchat.chat.visibleBlocks
import dev.local.herdrchat.chat.workingElapsed
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.QuestionResponse
import dev.local.herdrchat.net.SessionInfo
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.chat.ActivityPill
import dev.local.herdrchat.ui.chat.ActivitySheet
import dev.local.herdrchat.ui.chat.AutoLoadEarlier
import dev.local.herdrchat.ui.chat.BlockMetaLine
import dev.local.herdrchat.ui.chat.ChatHeader
import dev.local.herdrchat.ui.chat.ChatImageColumn
import dev.local.herdrchat.ui.chat.ChatImages
import dev.local.herdrchat.ui.chat.ChatSkeleton
import dev.local.herdrchat.ui.chat.ComposerStatus
import dev.local.herdrchat.ui.chat.FollowListTail
import dev.local.herdrchat.ui.chat.HistoryLoadingBadge
import dev.local.herdrchat.ui.chat.Landing
import dev.local.herdrchat.ui.chat.ListArrival
import dev.local.herdrchat.ui.chat.NoticeRow
import dev.local.herdrchat.ui.chat.RefreshBadge
import dev.local.herdrchat.ui.chat.SessionInfoDrawer
import dev.local.herdrchat.ui.chat.StreamingCursorLine
import dev.local.herdrchat.ui.chat.TextWithCursor
import dev.local.herdrchat.ui.chat.ThinkingBlock
import dev.local.herdrchat.ui.chat.ToolDetailDialog
import dev.local.herdrchat.ui.chat.ToolLogGroup
import dev.local.herdrchat.ui.chat.UserBubble
import dev.local.herdrchat.ui.chat.UserRail
import dev.local.herdrchat.ui.chat.WaitingReplyRow
import dev.local.herdrchat.ui.chat.rememberTailFollower
import dev.local.herdrchat.ui.markdown.MarkdownContent
import dev.local.herdrchat.ui.markdown.MdBody
import dev.local.herdrchat.ui.markdown.MdCode
import dev.local.herdrchat.ui.markdown.MdCodeFrame
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * 会话页（消息样式对齐 T3 Code 手机端，2026-11-28）：AI 无气泡全文宽文字流（markdown 见
 * [MarkdownContent]）；用户消息是气泡；工具调用是工作日志（[ToolLogGroup]：组头 → 逐行 →
 * 详情）；思考是 [ThinkingBlock]。有挂起确认时确认卡盖住输入栏；输入栏 = + / 输入框 / 发送
 * 三态；滑到顶部自动加载更早并保持视口原位。工具与思考按 [Snapshot.toolVisibility] 过滤。
 * pad 双栏（android-pad 02 票）：showBack=false。进入即落在最新一块：列表初值就是末块，
 * 不从顶部动画滚下来。回复进行中有打字光标（mods-live-channel 07，落点照投影层的锚定，见 [projectedCursorAt]）。进行中的正文（mods-live-channel 03）接在列表末尾，
 * 高过视口时贴着它的尾部（[FollowListTail]），用户往上翻时不拉回、自己发消息时回到末尾。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(
    snapshot: Snapshot,
    draft: String,
    onDraftChange: (String) -> Unit,
    onBack: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: () -> Unit,
    onReopen: () -> Unit,
    onInterrupt: (reportError: (String) -> Unit) -> Unit,
    /** 回答某张卡上的工具权限：true = 批准，false = 拒绝（requestId 取自那张卡）。 */
    onAnswer: (requestId: String, allow: Boolean) -> Unit,
    /** 回答某张卡上的选择题（每题选项或文字，stateless-bridge 11）。 */
    onAnswerQuestion: (requestId: String, responses: List<QuestionResponse>) -> Unit,
    onLoadEarlier: (onExpired: (String) -> Unit) -> Unit,
    /** 把历史一次补到某条消息（点了指示条上还没载入的那句），补到了返回 true。必传：漏接时编译即报。 */
    onLoadThrough: suspend (id: String, onFail: (String) -> Unit) -> Boolean,
    /** 会话信息抽屉取 bridge 那几项（session-info 02）；null = 只显示 Agent 已有的几行（预览 / 测试）。必传：漏接时编译即报。 */
    loadSessionInfo: (suspend (terminal: String) -> SessionInfo)?,
    /** 按引用取图（message-model 08）；null = 图片一直是占位框（预览 / 测试）。必传：漏接时编译即报。 */
    loadImage: (suspend (terminal: String, ref: ImageRef) -> ByteArray)?,
    /** 工具调用详情（tool-detail）：点一张已落盘的工具行时按调用号取；null = 行不可点（预览 / 测试）。必传：漏接时编译即报。 */
    loadToolDetail: (suspend (terminal: String, toolUseId: String) -> ToolDetail)?,
    showBack: Boolean = true,
    onRetryCommands: () -> Unit = {},
    /** 活动 pill 的面板里点一条子会话：打开它（agent 进会话页、普通程序进只读终端画面，同列表卡片的分法；moshi-parity 07）。 */
    onOpenAgent: (Agent) -> Unit = {},
) {
    val agent = snapshot.agents.firstOrNull { it.terminal == snapshot.openTerminal }
    // 确认卡标题里的名字（agent-adapters 02）：认不出的种类沿用「Claude」
    val agentName = agent?.app?.let { AgentKind.of(it)?.label } ?: "Claude"
    // 会话信息抽屉（session-info 02）：点头部开，取数时机见 SessionInfoDrawer
    var infoOpen by remember(snapshot.openTerminal) { mutableStateOf(false) }
    SessionInfoDrawer(open = infoOpen, agent = agent, load = loadSessionInfo, onDismiss = { infoOpen = false })
    // 在跑的事（moshi-parity 07）：头部标题右边一颗 pill，点开列子会话与后台命令；换会话即关
    val activity = remember(agent, snapshot.agents) { activityFor(agent, snapshot.agents) }
    var activityOpen by remember(snapshot.openTerminal) { mutableStateOf(false) }
    if (activityOpen && activity != null) {
        ActivitySheet(
            activity,
            onOpenChild = { child ->
                activityOpen = false
                onOpenAgent(child)
            },
            onDismiss = { activityOpen = false },
        )
    }
    val context = LocalContext.current
    // `+` 开的面板（与手打 `/` 互不干扰）；换会话时关掉
    var paletteOpenedByButton by remember(snapshot.openTerminal) { mutableStateOf(false) }
    // 输入框此刻是否聚焦：面板只在聚焦时开（失焦即关，用户 2026-12-03 定）
    var composerFocused by remember { mutableStateOf(false) }
    // 进行中的工具卡（mods-live-channel 06）接在正式消息后面一起分组：与同一次回复里已落盘的工具并成一组
    val blocks = remember(snapshot.messages, snapshot.liveBlocks, snapshot.toolVisibility) {
        val withLiveTools = snapshot.messages + listOfNotNull(liveToolMessage(snapshot.liveBlocks))
        visibleBlocks(displayBlocks(withLiveTools), snapshot.toolVisibility)
    }
    val turnLabelsMap = remember(snapshot.messages) { turnLabels(snapshot.messages) }
    // 每块的时间签（message-time）：块靠到的那条消息的 ts；没有 ts 的块（进行中的块、手机自己临时显示的那句）不在表里。
    // 只按正式消息算、不含进行中的工具卡：并进了进行中工具卡的工具组 key 对不上，整组暂不出时间，落盘后出现（规格的已知边界）
    val timeLabelsMap = remember(snapshot.messages) { blockTimeLabels(snapshot.messages) }
    val lastAssistantId = snapshot.messages.lastOrNull { it.role == "assistant" }?.id
    val working = agent?.state == "working"
    // 回复进行中（投影层给的）：思考中、进行中工具卡的微光跟着它
    val replying = snapshot.projectedCursor.replying
    // 进行中的块（mods-live-channel 03、05）：接在列表末尾——正文、思考、你说的话的占位；哪些上屏见 shownLiveBlocks
    val live = remember(snapshot.liveBlocks, snapshot.messages) {
        shownLiveBlocks(snapshot.liveBlocks, snapshot.messages)
    }
    // 你说的话的占位（message-model 05）画在最后（光标单独一行之后）
    val liveSplit = remember(live) { splitPlaceholders(live) }
    // 打字光标（message-model 04）：照投影层给出的锚定画，不自行推断
    val cursorAt = remember(snapshot.projectedCursor, blocks, live) { projectedCursorAt(snapshot.projectedCursor, blocks, live) }
    // 「等待回复…」行：光标优先（用户 2026-12-02 定）——光标在画时它不出现。判定与让位规则见 showWaitingReply
    val waitingReply = remember(replying, cursorAt, snapshot.prompt, blocks, snapshot.liveBlocks) {
        showWaitingReply(
            replying = replying,
            cursorShown = cursorAt != CursorAt.None,
            hasPendingPrompt = snapshot.prompt != null,
            blocks = blocks,
            liveBlocks = snapshot.liveBlocks,
        )
    }
    // 看不到内容时中间那一句（还没接入 / 没接上 / 不可用），见 [adapterNotice]；空列表不叫「空会话」
    val notice = remember(agent?.app, snapshot.adapterState) { adapterNotice(agent?.app, snapshot.adapterState) }
    // 「版本旧」进入时提示一声（mods-outdated）：`outdatedToast` 按 agent 种类 + 适配器状态算出（不是版本旧 = null），
    // 副作用以「终端号 + 这句话」为键——换到同类会话（终端号变了）再提示，其余不出
    val outdatedToast =
        remember(agent?.app, snapshot.adapterState) { outdatedModsNotice(agent?.app, snapshot.adapterState) }
    LaunchedEffect(snapshot.openTerminal, outdatedToast) {
        if (outdatedToast != null) AppToast.show(context, outdatedToast)
    }
    // 顶栏、消息区都是「输入框外面」：在上面按下即清焦点收键盘（blurOnPress 标准件；底部面板与快捷 chips 同理）
    // 自动滚动触发条件只盯末尾（末块 key + 末块长度/工具数 + 进行中块 + 等待行/光标）：
    // 头部前插更早的历史消息不改变末块，FollowListTail 不会把用户拉回底部
    val lastSig = when (val last = blocks.lastOrNull()) {
        is DisplayBlock.Rich -> last.text.lines().let { it.size to (it.lastOrNull()?.length ?: 0) }
        is DisplayBlock.Tools -> -1 to last.tools.size
        is DisplayBlock.Reasoning -> -2 to last.text.length
        else -> 0 to 0
    }
    val contentKey = listOf(blocks.lastOrNull()?.key, lastSig.first, lastSig.second, live.size, waitingReply, cursorAt) + live.map { it.text.length }
    // 末项下标：顶部不再塞虚拟头项（加载指示悬浮在列表 Box 顶缘），首项恒为 blocks[0]；列表为空时钳到 0
    val itemCount = blocks.size + live.size + (if (cursorAt == CursorAt.Alone) 1 else 0) +
        (if (waitingReply) 1 else 0)
    val lastIndex = itemCount - 1
    // 会话里的图片（message-model 08）：换会话即换一份，滑到才取、取过的留着
    val images = remember(snapshot.openTerminal, loadImage) {
        ChatImages(loadImage?.let { load -> { ref: ImageRef -> load(snapshot.openTerminal.orEmpty(), ref) } })
    }
    // 工具调用详情（tool-detail）：点已落盘的工具行打开整屏详情，换会话即关
    var detailFor by remember(snapshot.openTerminal) { mutableStateOf<Part.Tool?>(null) }
    val loadTool = loadToolDetail
    detailFor?.let { tool ->
        if (loadTool != null) {
            ToolDetailDialog(tool, snapshot.openTerminal.orEmpty(), load = loadTool, onClose = { detailFor = null })
        }
    }
    // 头部的 harness logo，输入框下面的模型 · effort · 上下文用量（composer-status）
    val sessionStatus = remember(agent) { agent?.let(::sessionStatusFor) }
    // 顶栏与底部区浮在消息区之上（frosted-chat）：消息区铺满整页、滚到两条栏和系统栏底下，按两条栏的实测高度留白。
    // 用 Scaffold 是为了首帧就拿到高度，列表初值落点不用等量完再挪
    val haze = rememberHazeState()
    // 顶栏实测高：底部区（确认卡、命令面板）最高只到它下沿，不盖过去
    var topBarHeight by remember { mutableIntStateOf(0) }
    Scaffold(
        // 左右让开横屏时的导航条与刘海；上下不让，消息要滚到系统栏底下
        modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)),
        containerColor = C.Bg,
        contentColor = LocalContentColor.current,
        contentWindowInsets = WindowInsets(0.dp),
        topBar = {
            // 头部见 ChatHeader（双栏不显返回箭头）；顶栏属于输入框外面，按下即失焦
            ChatHeader(
                title = agent?.title?.ifBlank { agent.cwd } ?: snapshot.openTerminal ?: "",
                subtitle = agent?.let { chatSubtitle(it.cwd, it.branch) }.orEmpty(),
                showBack = showBack,
                onBack = onBack,
                modifier = Modifier.onSizeChanged { topBarHeight = it.height }.frosted(haze).statusBarsPadding().blurOnPress(),
                onOpenInfo = if (agent != null) ({ infoOpen = true }) else null,
                harness = sessionStatus?.kind?.let { kind -> { HarnessLogo(kind) } },
                // 标题右边：有在跑的事时一颗活动 pill（moshi-parity 07）
                trailing = activity?.let { current -> { ActivityPill(current.running) { activityOpen = true } } } ?: {},
            )
        },
        bottomBar = {
            // 底部区：确认卡 > `/` 或 `+` 命令面板；挂起确认时确认卡盖住输入栏（草稿 per-terminal 持久化，
            // 卡撤后原样回来）。命令面板经 ComposerBar 的 panel 槽与输入栏合成同一个胶囊
            // 键盘弹起时整块抬到键盘之上；导航栏那一段由里面各件自己垫（确认卡的底色要铺过去）
            Column(Modifier.below(topBarHeight).imePadding().testTag(BOTTOM_AREA_TAG)) {
                // 点选命令：面板关掉，命令拼进草稿（用户已写的字跟在命令后面，不丢）
                val pickCommand: (String) -> Unit = { name ->
                    paletteOpenedByButton = false
                    onDraftChange(applyCommand(draft, name))
                }
                // `+` 只切面板开关，草稿一个字都不动（用户 2026-12-02 定：别往输入框里塞 `/`）
                val toggleSkillPalette = { paletteOpenedByButton = !paletteOpenedByButton }
                // 面板只在输入框聚焦时开（用户 2026-12-03 定：composer blur，这个浮动窗口也关闭）：
                // 手打 `/` 的草稿还在，重新聚焦就再出现；`+` 开的那次随失焦关掉，不自己回来
                val paletteQueryText = if (composerFocused) paletteQueryFor(draft, paletteOpenedByButton) else null
                // 每次打开面板向 bridge 拉一次最新清单（服务端纯内存读；已有列表时静默刷新不闪，空/失败时显加载）
                val paletteOpen = paletteQueryText != null
                LaunchedEffect(paletteOpen, snapshot.openTerminal) {
                    if (paletteOpen) onRetryCommands()
                }
                val pending = snapshot.prompt
                if (pending == null && snapshot.promptError != null) {
                    // 没答成、卡又撤了（多半别处答了）：原因还要看得到
                    ErrorCard(snapshot.promptError, Modifier.padding(horizontal = 16.dp, vertical = 6.dp), compact = true)
                }
                if (pending != null) {
                    ConfirmPanel(
                        agentName = agentName,
                        prompt = pending,
                        error = snapshot.promptError,
                        answering = snapshot.promptAnswering,
                        onAnswer = onAnswer,
                        onAnswerQuestion = onAnswerQuestion,
                    )
                    return@Column
                }
                // 标准输入栏（chatv2 01 票三态）：计时每秒跳一次（仅 working 时起闹钟）
                var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
                LaunchedEffect(working) {
                    while (working) {
                        nowMs = System.currentTimeMillis()
                        delay(1000)
                    }
                }
                val elapsed = if (working) workingElapsed(nowMs, agent?.stateSince ?: 0L) else null
                ComposerBar(
                    haze = haze,
                    draft = draft,
                    onDraftChange = onDraftChange,
                    working = working,
                    failed = snapshot.messages.lastOrNull { it.sendState == SendState.Failed } != null,
                    elapsed = elapsed,
                    onSend = { text ->
                        paletteOpenedByButton = false
                        // 还没启动好就发会丢：拦下，草稿留着
                        if (snapshot.starting) AppToast.show(context, "还在启动，好了再发") else onSend(text)
                    },
                    onInterrupt = onInterrupt,
                    onRetry = onRetry,
                    onTogglePalette = toggleSkillPalette,
                    // 输入框失焦 = 面板关（`+` 开的那次一并收掉）；聚焦状态回来时手打 `/` 的面板自己再出现
                    onInputFocusChanged = { focused ->
                        if (composerFocused != focused) composerFocused = focused
                        if (!focused && paletteOpenedByButton) paletteOpenedByButton = false
                    },
                    panel = if (paletteQueryText != null) {
                        {
                            CommandPalettePanel(
                                state = snapshot.commands,
                                query = paletteQueryText,
                                onPick = pickCommand,
                                onRetry = onRetryCommands,
                            )
                        }
                    } else {
                        null
                    },
                )
                ComposerStatus(sessionStatus, snapshot.accountUsage, haze, onClick = { infoOpen = true })
                Spacer(Modifier.navigationBarsPadding())
            }
        },
    ) { bars ->
        // 消息区：失败重试 > 加载中 > 看不到内容的提示 > 空会话 > 消息列表（快照黑洞/断流时不再无声空白）。
        // 整区包一层 Box 挂「按下即失焦」：在消息区任何位置按下都收起输入框焦点与软键盘，不消费手势。
        // 列表铺满整页、用 bars 当内边距；其余态和浮在列表上的件都收在两条栏之间
        Box(
            Modifier
                .fillMaxSize()
                .hazeSource(haze)
                .background(C.Bg)
                .blurOnPress(),
        ) {
            val between = Modifier.fillMaxSize().padding(bars)
            when {
                snapshot.openFailed -> Box(between) {
                    CardArea { ErrorCard("会话加载失败", detail = snapshot.openError, action = CardAction("重试", onReopen)) }
                }
                snapshot.loading -> Box(between) {
                    ChatSkeleton()
                    // 新建的会话要等 Claude Code 启动好几秒，得说清在等什么
                    if (snapshot.starting) LoadingToast("正在启动 Claude Code…", Modifier.align(Alignment.TopCenter))
                }
                // 看不到内容的三种情况（没接入 / 没接上 / 不可用）：整串必然是空的——说实话，不说「从手机发第一句」
                notice != null && blocks.isEmpty() && live.isEmpty() ->
                    Box(between) { CardArea { ErrorCard("看不到内容", detail = notice) } }
                // 列表是空的、且末尾既没有光标也没有等待行（列表为空而 Mods 报在回复时光标单独一行，
                // 不能被「空会话」占位吞掉）才是空会话
                blocks.isEmpty() && live.isEmpty() && cursorAt == CursorAt.None && !waitingReply ->
                    Box(between) { CardArea { EmptyCard("空会话", detail = "从手机发第一句", icon = HerdrIcons.ToolAsk) } }
                else -> {
                    // 进入会话首帧就落在末项（2026-11-28 真机反馈：不要从顶部动画滚下来）：
                    // 列表状态等消息就绪后才建、初值即末项——末项不够高时测量阶段自己回补成
                    // 贴底（LazyListMeasure 的 scroll-back），不经过任何滚动调用；按会话重建。
                    // 末项是进行中的块时落在它的尾部：新片段从底下长出来，落在开头就看不到
                    // 同一条会话重开（锁屏回来、断线重连）不换这份状态，看到哪还在哪；内容全换了才重新落
                    val landing = Landing(lastIndex.coerceAtLeast(0), if (live.isNotEmpty()) LIVE_TAIL_OFFSET else 0)
                    val listState = remember(snapshot.openTerminal, snapshot.listGeneration) {
                        LazyListState(landing.index, landing.offset)
                    }
                    // 自己发了一句（或重发）：不管刚才翻到哪，回到末尾——发完要看得见自己那条。
                    // 本地占位的 id 每次发送都是新的；跟随器看到上一刻不在列表里的占位才反应
                    val comeBackKeys = snapshot.messages.filter { it.sendState != null }.map { it.id }.toSet()
                    val arrival = ListArrival(snapshot.listVersion, snapshot.listFromEntry)
                    val follower = rememberTailFollower(listState, arrival, contentKey)
                    FollowListTail(
                        follower,
                        contentKey = contentKey,
                        comeBackKeys = comeBackKeys,
                        arrival = arrival,
                        landing = { landing },
                    )
                    // 自动加载的「同游标只试一次」闸门键：往前翻的编号（最上面那条）
                    AutoLoadEarlier(
                        listState = listState,
                        moreHistory = snapshot.moreHistory,
                        loadingEarlier = snapshot.loadingEarlier,
                        pageToken = snapshot.historyCursor,
                        onLoadEarlier = { onLoadEarlier { msg -> AppToast.show(context, msg) } },
                    )
                    LazyColumn(
                        Modifier.fillMaxSize(),
                        state = listState,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                        // 两条栏多高就让出多少：滚到底时末块完整露在输入框之上（spacing.chat-list-bottom）
                        contentPadding = PaddingValues(
                            start = S.chatListSide,
                            top = bars.calculateTopPadding() + 6.dp,
                            end = S.chatListSide,
                            bottom = bars.calculateBottomPadding() + S.chatListBottom,
                        ),
                    ) {
                        items(blocks, key = { it.key }) { block ->
                            // 块下方的微标注行（message-time）：这一块的时间 + turn 尾块的耗时签（07 票；working 中不出，末块还在变）
                            // testTag 让行为测试能按整块量位置（滚到底时末块是否完整露出渐隐之上）
                            Column(Modifier.testTag(blockTestTag(block.key))) {
                                when (block) {
                                    is DisplayBlock.User -> UserBubble(
                                        block.message,
                                        onRetry = onRetry,
                                        images = images,
                                    )
                                    is DisplayBlock.Rich -> {
                                        val cursorHere = cursorAt == CursorAt.Message(block.key)
                                        AiRich(
                                            text = block.text,
                                            // 光标贴着它时也按流式画（末块纯文本，光标才贴得到字后面）
                                            streaming = (block.messageId == lastAssistantId && working) || cursorHere,
                                            cursor = cursorHere,
                                        )
                                    }
                                    is DisplayBlock.Reasoning -> ThinkingBlock(
                                        text = block.text,
                                        // 「思考中」只标流式末块：同消息被正文隔开的较早思考块仍显「已思考」
                                        streaming = block.key == blocks.lastOrNull()?.key &&
                                            block.messageId == lastAssistantId && working,
                                    )
                                    // 有进行中的工具卡、且这一轮还在进行 = 它正在跑（不看会话状态：卡片在、Mods 没说完就是在跑）；
                                    // 一轮结束后留下的卡（被打断，合成行约 1 秒后才落盘，07 票）不再带微光
                                    is DisplayBlock.Tools -> ToolLogGroup(
                                        tools = block.tools,
                                        working = working || (replying && block.tools.any(::isLiveTool)),
                                        onOpen = if (loadTool != null) ({ tool -> detailFor = tool }) else null,
                                        // 改动类工具的行点开先内联看 diff（moshi-parity 06）
                                        loadDetail = loadTool?.let { load -> { id -> load(snapshot.openTerminal.orEmpty(), id) } },
                                    )
                                    is DisplayBlock.Notice -> NoticeRow(block.notice)
                                    is DisplayBlock.Images -> ChatImageColumn(block.refs, images)
                                }
                                // working 抑制锚「正在流式的 turn」（尾块消息=最后一条 assistant）而非
                                // 位置末块——working 中排队发消息（新 user 块垫后）不会让半程值露出
                                val blockMsgId = when (block) {
                                    is DisplayBlock.Rich -> block.messageId
                                    is DisplayBlock.Reasoning -> block.lastMessageId.ifBlank { block.messageId }
                                    is DisplayBlock.Tools -> block.lastMessageId
                                    is DisplayBlock.User -> block.message.id
                                    is DisplayBlock.Notice -> block.key
                                    is DisplayBlock.Images -> block.messageId
                                }
                                val streamingTurn = working && blockMsgId == lastAssistantId
                                BlockMetaLine(
                                    time = timeLabelsMap[block.key],
                                    turn = turnLabelsMap[block.key]?.takeIf { !streamingTurn },
                                )
                            }
                        }
                        // 进行中的块：各自和落盘后的正式消息同一个组件（正文两段式、思考折叠卡、你的话用户气泡），
                        // 落盘后换成正式消息时同一个下标、一样高（只是换了 key），列表不动
                        liveItems(liveSplit.reply, cursorAt, replying)
                        // Claude 还没出字：光标在 AI 的位置单独一行
                        if (cursorAt == CursorAt.Alone) {
                            item(key = "cursor") { StreamingCursorLine() }
                        }
                        // 你说的话的占位（message-model 05：发送中 / 等待中）挂在最末尾
                        liveItems(liveSplit.placeholders, cursorAt, replying)
                        // 光标没在画时的处理空档由这一行微光兜底（光标在画时 waitingReply 必为 false）
                        if (waitingReply) {
                            item(key = WAITING_REPLY_KEY) {
                                Column(Modifier.testTag(blockTestTag(WAITING_REPLY_KEY))) { WaitingReplyRow() }
                            }
                        }
                    }
                    // 左缘指示条压在列表上、不占排版；弹窗和看大图是独立窗口，自然在它上面
                    // 还没载入的那些话也列上：点了先把历史补到那句再跳
                    val saidMarks = remember(blocks, snapshot.earlierSaid) { earlierMarks(snapshot.earlierSaid) + userMarks(blocks) }
                    val placeholdersFrom = blocks.size + liveSplit.reply.size + (if (cursorAt == CursorAt.Alone) 1 else 0)
                    val marks = remember(saidMarks, liveSplit.placeholders, placeholdersFrom) {
                        saidMarks + placeholderMarks(liveSplit.placeholders, placeholdersFrom) { liveBlockKey(it.id) }
                    }
                    UserRail(marks, follower, between) { id ->
                        onLoadThrough(id) { msg -> AppToast.show(context, msg) }
                    }
                    // 「跳到底部」（moshi-parity 02）：不贴着末尾时右下浮出，点一下回末尾并恢复跟底
                    if (!follower.atLatest) {
                        val scope = rememberCoroutineScope()
                        FloatingGlassButton(
                            icon = HerdrIcons.JumpToBottom,
                            onClick = { scope.launch { follower.returnToTail() } },
                            label = "跳到底部",
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .padding(end = S.jumpBottomEnd, bottom = bars.calculateBottomPadding() + S.jumpBottomInset),
                        )
                    }
                    key(snapshot.openTerminal) {
                        HistoryLoadingBadge(
                            snapshot.loadingEarlier,
                            snapshot.historyLoads,
                            Modifier.align(Alignment.TopCenter).padding(top = bars.calculateTopPadding()),
                        )
                    }
                }
            }
            if (snapshot.refreshing) {
                RefreshBadge(
                    // 连接还断着时，连上会自己再开，不叫人去点
                    failed = snapshot.refreshFailed && snapshot.connState == BridgeState.Ready,
                    onRetry = onReopen,
                    modifier = Modifier.align(Alignment.TopCenter).padding(top = bars.calculateTopPadding()),
                )
            }
        }
    }
}

/** 高度上限扣掉 [taken] 像素：底部区让开顶栏。 */
private fun Modifier.below(taken: Int): Modifier = layout { measurable, constraints ->
    val max = (constraints.maxHeight - taken).coerceAtLeast(constraints.minHeight)
    val placed = measurable.measure(constraints.copy(maxHeight = max))
    layout(placed.width, placed.height) { placed.place(0, 0) }
}

/** 列表末尾「等待回复…」微光行的稳定 key。 */
internal const val WAITING_REPLY_KEY = "waiting-reply"

/** 浮在消息区底下那一整块（确认卡 / 输入坞 / 状态行）的测试标记：它的顶边就是消息露出来的下沿。 */
internal const val BOTTOM_AREA_TAG = "chat:bottom"

/** 输入框的测试标记：行为测试用来聚焦并验证 blur。 */
internal const val COMPOSER_INPUT_TAG = "composer:input"

/** 输入坞（面板 + 输入行合成的那个胶囊容器）的测试标记：行为测试量面板是否收在坞里。 */
internal const val COMPOSER_DOCK_TAG = "composer:dock"

/** 命令面板的测试标记：行为测试量它与输入坞的相对位置。 */
internal const val COMMAND_PALETTE_TAG = "command-palette"

/** 消息块的测试标记：行为测试按整块量位置（滚到底时末块是否完整露出渐隐之上）。 */
internal fun blockTestTag(key: String): String = "block:$key"

/**
 * 一块进行中的内容：用落盘后那条正式消息的同一个组件画。你说的话的占位借 [UserBubble] 画，现拼一条只有正文的
 * [UiMessage]（没有时间、没有发送状态——它不是本地占位）。工具块不会到这里：它随正式消息一起分组（liveToolMessage）。
 */
@Composable
private fun LiveBlockItem(block: LiveBlock, cursor: Boolean, replying: Boolean) {
    when (block.kind) {
        // 一轮结束后留下的思考（07 票：被打断的半截留到下一轮开始）不再是「思考中」
        LiveBlockKind.THINKING -> ThinkingBlock(text = block.text, streaming = replying)
        LiveBlockKind.USER_INPUT -> UserBubble(
            UiMessage(id = liveBlockKey(block.id), role = "user", ts = "", parts = listOf(Part.Text(block.text))),
            // 没有发送状态，不会出「重试」
            onRetry = {},
            waiting = block.waiting,
        )
        LiveBlockKind.TEXT, LiveBlockKind.TOOL -> AiStreaming(block.text, cursor = cursor)
    }
}

/** 一段进行中的块接进列表（各带自己的 key 与测试标记）；[cursorAt] 决定光标贴在哪块正文后面。 */
private fun LazyListScope.liveItems(blocks: List<LiveBlock>, cursorAt: CursorAt, replying: Boolean) {
    items(blocks, key = { liveBlockKey(it.id) }) { block ->
        Column(Modifier.testTag(blockTestTag(liveBlockKey(block.id)))) {
            LiveBlockItem(block, cursor = cursorAt == CursorAt.LiveText(block.id), replying = replying)
        }
    }
}

/** 进行中的块在列表里的 key（与正式消息的 key 空间分开：它没有消息编号）。 */
internal fun liveBlockKey(blockId: String): String = "live:$blockId"

/**
 * 进入会话时末项是进行中的块：初值偏移给一个足够大的数，列表量完会把末项的底边回补到内容区底边
 * （底部预留之上，也就是它的尾部）。上限 2^20 像素（约三万行正文），再高的块会落在离尾部一段距离处。
 */
private const val LIVE_TAIL_OFFSET = 1 shl 20

/** AI = 无容器全文宽文字流。流式态走两段式（AiStreaming，02 票），完成态 / 历史消息整条 markdown。
 *  打字光标（mods-live-channel 07）：亮灭跟着 Mods 的「说完了」（turn_done），不再挂会话状态——2026-11-28 撤掉
 *  旧光标正是因为它单独占一行、消失时机做不准；现在贴在最后一个字后面，只在 [cursor] 时画。
 *  长按复制原文（moshi-parity 03）：挂在 markdown 的段落上（`MarkdownContent.longPressCopyText`），已闭合的块各自可复制。 */
@Composable
private fun AiRich(text: String, streaming: Boolean, cursor: Boolean = false) {
    if (streaming) AiStreaming(text, cursor) else MarkdownContent(text, longPressCopyText = text)
}

/** 流式两段式（02 票）：已闭合块各自 Markdown——未变块靠 key(index, block) 整体 skip
 *  不重解析；末块纯文本，未闭合围栏不进 Markdown 消除反复开合闪烁。 */
@Composable
private fun AiStreaming(text: String, cursor: Boolean = false) {
    val blocks = remember(text) { streamingBlocks(text) }
    Column {
        blocks.forEachIndexed { index, block ->
            key(index, block) {
                when (block) {
                    is StreamBlock.Closed -> MarkdownContent(block.markdown, longPressCopyText = text)
                    // 未闭合围栏：按完成态的代码块外形画（语言名取围栏行）
                    is StreamBlock.OpenCode -> {
                        val fence = block.content.substringBefore('\n').trimStart()
                        if (fence.startsWith("```")) {
                            MdCodeFrame(code = block.content.substringAfter('\n', ""), language = fence.removePrefix("```").trim())
                        } else {
                            Text(block.content, style = MdCode)
                        }
                    }
                    is StreamBlock.OpenText ->
                        if (cursor && index == blocks.lastIndex) TextWithCursor(block.text, MdBody) else Text(block.text, style = MdBody)
                }
            }
        }
        // 末块不是纯文本（代码块）或还没字：光标另起一行
        if (cursor && blocks.lastOrNull() !is StreamBlock.OpenText) StreamingCursorLine()
    }
}

/**
 * 标准输入栏（2026-11-21 真机反馈拍板 + chatv2 01 票三态）：+ /
 * 输入框 / 发送——左侧 `+` 呼出/收起与 `/` 相同的命令面板；发送（含失败重试）后立刻清除焦点
 * 并收起软键盘；working+空草稿发送键变停止键；working+有草稿保持发送（语义=入队，
 * 两端 harness 自带排队）；挂起确认时被确认卡盖住不显示（stateless-bridge 11 用户拍板）。
 * 发送失败照常走「占位 Failed + 重试」路；草稿由调用方
 * 持有（per-terminal 持久化在 VM/DataStore，01 票）。
 *
 * 命令面板开着时经 [panel] 槽画在**同一个胶囊的上半截**（面板在上、1dp 发丝线、输入行在下——
 * 用户 2026-12-02 定：面板与输入栏等宽同材质，是同一个组件；此前面板是贴屏幕边的 Sheet，
 * 和输入栏毫无关系）；面板关着时就是单行胶囊。[panel] 非空即「面板开着」，`+` 的高亮跟着它走
 * （开着转 primary 色——用户 2026-12-03 定「`+` 不要蓝色」）。
 *
 * 点 `+` = 输入框进入聚焦态（键盘弹出）再开 / 关面板（用户 2026-12-03 定）；输入框的聚焦变化经
 * [onInputFocusChanged] 报给调用方——面板只在聚焦时开，失焦即关由调用方收尾。
 */
@Composable
internal fun ComposerBar(
    draft: String,
    onDraftChange: (String) -> Unit,
    working: Boolean,
    failed: Boolean,
    elapsed: String?,
    onSend: (String) -> Unit,
    onInterrupt: (reportError: (String) -> Unit) -> Unit,
    onRetry: () -> Unit,
    onTogglePalette: () -> Unit = {},
    onInputFocusChanged: (Boolean) -> Unit = {},
    panel: (@Composable () -> Unit)? = null,
    /** 背后滚着消息时给它：胶囊走磨砂玻璃；null = 落在平底上，走普通玻璃胶囊。 */
    haze: HazeState? = null,
) {
    val button = composerButton(working, draftBlank = draft.isBlank())
    val context = LocalContext.current
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val inputFocus = remember { FocusRequester() }
    // 用 TextFieldValue 托管选区：外部写入（点 `+` 填 `/`、点选 skill 补全、切换会话恢复草稿）时
    // 将光标置到末尾，避免聚焦态点 `+` 后继续打字插到 `/` 前面；普通键入与手动移动光标完全保留。
    // 草稿经 VM 异步回流：键入时先写 fieldValue、draft 下一帧才追上——所以只在 draft 相对
    // 「上次见到的 draft」真的变了（外部改写）时才重建 fieldValue，键入途中与 IME 组合态绝不回滚。
    var fieldValue by remember { mutableStateOf(TextFieldValue(draft, TextRange(draft.length))) }
    var lastDraft by remember { mutableStateOf(draft) }
    if (draft != lastDraft) {
        lastDraft = draft
        if (draft != fieldValue.text) fieldValue = TextFieldValue(draft, TextRange(draft.length))
    }
    // 输入坞（b4d90b5 形 + chatv2 01 行为结合）：一个 24 圆角 glass-pill 容器，+/输入/发送嵌在里面，
    // 多行生长时两侧按键贴底（Alignment.Bottom）；面板开着时向上长出面板、中间一条与描边同色的发丝线。
    // 三态路由/排队/计时占位全保留；总规矩 7：裁形在按键之前
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp)
            .then(if (haze != null) Modifier.frosted(haze, S.inputField, outline = true) else Modifier.pillGlass(S.inputField))
            .blockTouches() // 胶囊空白处的按下不能漏给底下的消息
            .testTag(COMPOSER_DOCK_TAG),
    ) {
        if (panel != null) {
            panel()
            HorizontalDivider(Modifier.fillMaxWidth(), thickness = 1.dp, color = C.PillStroke)
        }
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 5.dp, vertical = 5.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            // 与右侧发送键同尺寸（38dp）：底对齐的行里三个元素等高 = 单行时垂直居中，多行时按键贴着最后一行。
            // 48dp 触达由 clickable 的最小交互尺寸向外扩展，不占布局高度（原先的 minimumInteractiveComponentSize
            // 会把这一个按钮撑到 48dp，底对齐下多出的 10dp 全在上方，`+` 比文字和发送键高 5dp——用户 2026-12-02 反馈）
            Box(
                Modifier
                    .size(38.dp)
                    .clip(CircleShape)
                    .clickable {
                        // 点 `+` 是输入栏里的操作：输入框先进入聚焦态（键盘弹出），再开 / 关面板
                        inputFocus.requestFocus()
                        keyboardController?.show()
                        onTogglePalette()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    HerdrIcons.Add,
                    contentDescription = if (panel != null) "关闭命令面板" else "命令面板",
                    tint = if (panel != null) C.T1 else C.T2,
                    modifier = Modifier.size(20.dp),
                )
            }
            BasicTextField(
                value = fieldValue,
                onValueChange = { next ->
                    // 跟「上一次显示的文本」比，而不是跟 draft 比：draft 回流前同帧「键入又退格回旧值」
                    // 时 next.text == draft，按 draft 比会漏掉这次回调，VM 的草稿就停在中间那版
                    val textChanged = next.text != fieldValue.text
                    fieldValue = next
                    if (textChanged) onDraftChange(next.text)
                },
                modifier = Modifier
                    .weight(1f)
                    .focusRequester(inputFocus)
                    .onFocusChanged { onInputFocusChanged(it.isFocused) }
                    .testTag(COMPOSER_INPUT_TAG),
                cursorBrush = SolidColor(C.Tint),
                textStyle = TextStyle(fontSize = 14.sp, lineHeight = 21.sp, color = C.T1),
                maxLines = 4,
                decorationBox = { field ->
                    Box(
                        Modifier.padding(horizontal = 10.dp, vertical = 9.dp).heightIn(min = 20.dp),
                        contentAlignment = Alignment.CenterStart,
                    ) {
                        if (draft.isEmpty()) {
                            Text(
                                composerPlaceholder(failed, working, elapsed),
                                fontSize = 14.sp,
                                color = C.T3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        field()
                    }
                },
            )
            Box(
                Modifier.size(38.dp).clip(CircleShape).background(C.Light).clickable {
                    when {
                        // 有草稿可发就发（working 时=排队），发送后立刻失焦收起软键盘
                        button == ComposerButton.Send && draft.isNotBlank() -> {
                            dismissInput(focusManager, keyboardController)
                            onSend(draft.trim())
                        }
                        button == ComposerButton.Stop -> onInterrupt { msg ->
                            AppToast.show(context, msg)
                        }
                        failed -> {
                            dismissInput(focusManager, keyboardController)
                            onRetry()
                        }
                    }
                },
                contentAlignment = Alignment.Center,
            ) {
                if (button == ComposerButton.Stop) {
                    Icon(HerdrIcons.Stop, "停止", tint = C.OnLight, modifier = Modifier.size(19.dp))
                } else {
                    Icon(HerdrIcons.Send, "发送", tint = C.OnLight, modifier = Modifier.size(19.dp))
                }
            }
        }
    }
}

/**
 * 会话页可见性报告（parity-1-discover 01）：「开着」不等于「在眼前」——手机按返回、pad 右栏切到设置、
 * 退到后台，会话在进程里仍是打开的，但用户没在看。与 [ChatScreen] 放在同一个组合分支里：
 * 页面在组合中且 app 在前台 → `(terminal, true)`；退到后台或离开组合 → `(terminal, false)`。
 *
 * [terminal] 取路由 / 选中态给出的目标会话，**不取 snapshot**：可见性报告先于 openChat 到达，
 * 那时 `snapshot.openTerminal` 还是上一个会话——上层靠它核对「页面所示会话 == 打开的会话」。
 */
@Composable
fun ChatVisibility(terminal: String, onVisibleChange: (terminal: String, visible: Boolean) -> Unit) {
    val currentOnVisibleChange by rememberUpdatedState(onVisibleChange)
    LifecycleStartEffect(terminal) {
        currentOnVisibleChange(terminal, true)
        onStopOrDispose { currentOnVisibleChange(terminal, false) }
    }
}

// —— Roborazzi 基线：消息样式各件见 ui/ChatPreviews.kt；这里是会话页私有的其余形态 ——

// —— 流式两段式序列基线（票 02 验收「序列截图对比」）——
// 同一条回复的两个流式时刻：t1 未闭合围栏（按代码块外形画）；t2 围栏已闭合 + 新正文半句。

private const val STREAM_T1 = "先看结构：\n\n- 入口 MainActivity\n- 聊天页 ChatScreen\n\n```kotlin\n@Composable\nfun ChatScreen(\n    snapshot: Sn"
private const val STREAM_T2 = "先看结构：\n\n- 入口 MainActivity\n- 聊天页 ChatScreen\n\n```kotlin\n@Composable\nfun ChatScreen(\n    snapshot: Snapshot,\n)\n```\n\n入口与聊天页分离，职责清晰"

@Preview
@Composable
internal fun AiRichStreamingT1Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) { AiRich(STREAM_T1, streaming = true) }
    }
}

@Preview
@Composable
internal fun AiRichStreamingT2Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) { AiRich(STREAM_T2, streaming = true) }
    }
}

// —— mods-live-channel 03：进行中的正文（整页两景：进行中有内容 / 空闲）——

private val LIVE_TEXT = "已补上 `ChatStore.liveBlocks`：\n\n" +
    "- `started` / `delta` 进进行中区域\n" +
    "- `commit` 先撤掉块，再并入正式消息\n\n" +
    "接下来跑变异验证，把每条被守的行为逐个改坏，看测试会不会"

/** 预览里的取详情：预览不点开工具行，给个永远不返回的即可——已落盘的行尾照常出箭头，同真机。 */
internal val previewToolDetail: suspend (terminal: String, toolUseId: String) -> ToolDetail = { _, _ -> awaitCancellation() }

@Composable
internal fun chatScreenPreview(
    agent: Agent,
    vararg messages: UiMessage,
    liveBlocks: List<LiveBlock> = emptyList(),
    projectedCursor: ProjectedCursor = ProjectedCursor(),
    adapterState: String? = null,
    loadImage: (suspend (String, ImageRef) -> ByteArray)? = null,
    loadToolDetail: (suspend (String, String) -> ToolDetail)? = previewToolDetail,
) {
    HerdrTheme {
        ChatScreen(
            snapshot = Snapshot(
                agents = listOf(agent),
                openTerminal = agent.terminal,
                messages = messages.toList(),
                liveBlocks = liveBlocks,
                projectedCursor = projectedCursor,
                adapterState = adapterState,
            ),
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
            loadImage = loadImage,
            loadToolDetail = loadToolDetail,
        )
    }
}

internal fun previewAgent(state: String) = Agent(terminal = "t1", title = "herdr-chat-bridge", state = state)

internal fun previewUser(text: String) = UiMessage(id = "u-" + text.hashCode(), role = "user", ts = "", parts = listOf(Part.Text(text)))

private fun previewAi(id: String, text: String) = UiMessage(id = id, role = "assistant", ts = "", parts = listOf(Part.Text(text)))

/** 进行中有内容：上一条回复收尾，进行中的正文接在列表末尾（两段式：已闭合块 Markdown、末块纯文本），
 *  打字光标贴在最后一个字后面（mods-live-channel 07「亮」）。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatLiveTextPreview() {
    chatScreenPreview(
        previewAgent("working"),
        previewUser("把 ChatStore 里的实时事件归约补上"),
        previewAi("m2", "好，先写失败的测试，再补实现。"),
        liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TEXT, LIVE_TEXT)),
        projectedCursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.LiveBlock("b1")),
    )
}

/** 说完了 / 被打断（mods-live-channel 07「灭」）：光标没了，打断前已经显示的半截留在原处，直到下一轮开始。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatLiveInterruptedPreview() {
    chatScreenPreview(
        previewAgent("idle"),
        previewUser("把 ChatStore 里的实时事件归约补上"),
        previewAi("m2", "好，先写失败的测试，再补实现。"),
        liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TEXT, LIVE_TEXT)),
    )
}

/** 你说的话与思考（mods-live-channel 05）：刚说的一句已是用户气泡，下面「思考中」（本机思考正文是空的），再是刚开头的回复。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatLiveThinkingAndInputPreview() {
    chatScreenPreview(
        previewAgent("working"),
        previewUser("把 ChatStore 里的实时事件归约补上"),
        previewAi("m2", "好，先写失败的测试，再补实现。"),
        previewUser("顺手把思考块也接上"),
        liveBlocks = listOf(
            LiveBlock("b2", LiveBlockKind.THINKING, ""),
            LiveBlock("b3", LiveBlockKind.TEXT, "好，思考块沿用现有的折叠样式"),
        ),
        projectedCursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.LiveBlock("b3")),
    )
}

/**
 * 工具卡片（mods-live-channel 06）：同一次回复里已落盘的两次 Bash（一次成功、一次失败）与正在跑的一次 Read 合成一组，
 * 组头是正在跑的那件（带微光）；上面是单独一次的已完成调用（失败标记）。
 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatLiveToolCardsPreview() {
    chatScreenPreview(
        previewAgent("working"),
        previewUser("跑一下测试，再看看配置"),
        UiMessage(
            id = "s0",
            role = "assistant",
            ts = "",
            parts = listOf(Part.Tool("repl_0", "Bash", "ls /definitely-not-here", ToolResult(ok = false, preview = "Exit code 1"))),
        ),
        previewAi("m2", "目录不在，换个路径。"),
        UiMessage(id = "s1", role = "assistant", ts = "", parts = listOf(Part.Tool("repl_1", "Bash", "跑单元测试", ToolResult(ok = true)))),
        UiMessage(id = "s2", role = "assistant", ts = "", parts = listOf(Part.Tool("repl_2", "Bash", "编译", ToolResult(ok = false, preview = "error")))),
        liveBlocks = listOf(LiveBlock("b1", LiveBlockKind.TOOL, "", toolName = "Read", summary = "settings.json")),
        // 末项是工具卡：投影层不给光标锚定（工具卡自带微光）
        projectedCursor = ProjectedCursor(replying = true),
    )
}

/** 空闲：没有进行中的区域，列表末尾就是最后一条消息、不留空。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatIdleNoLivePreview() {
    chatScreenPreview(
        previewAgent("idle"),
        previewUser("把 ChatStore 里的实时事件归约补上"),
        previewAi("m2", "好，先写失败的测试，再补实现。"),
        previewAi("m3", LIVE_TEXT + "变红。"),
    )
}

/** 刚发消息 / 处理空档：用户气泡下方不再显示静态「发送中…」，由列表末尾带微光的「等待回复…」统一承接。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatWaitingReplyPreview() {
    chatScreenPreview(
        previewAgent("working"),
        previewUser("帮我看一下 composer 发送后焦点没收起的问题").copy(sendState = SendState.Sending),
    )
}

/** 确认卡提交中：按钮置灰显示带微光的「提交中…」，防止弱网连点。 */
@Preview
@Composable
internal fun DockedConfirmAnsweringPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ConfirmPanel(
                agentName = "Claude",
                prompt = Prompt(
                    terminal = "t1",
                    requestId = "r1",
                    content = PromptContent.Permission(
                        toolName = "Bash",
                        summary = "./gradlew testDebugUnitTest",
                        description = "运行单元测试",
                    ),
                ),
                error = null,
                answering = true,
                onAnswer = { _, _ -> },
                onAnswerQuestion = { _, _ -> },
            )
        }
    }
}

// —— chatv2 01 票 Roborazzi 基线（发送键三态 / 链接白名单）——

/** 三态三景：idle+草稿=发送 / working+空草稿=停止+计时占位 / working+草稿=发送（排队）。 */
@Preview
@Composable
internal fun ComposerStatesPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ComposerBar(
                draft = "帮我看下这个报错",
                onDraftChange = {},
                working = false,
                failed = false,
                elapsed = null,
                onSend = {},
                onInterrupt = {},
                onRetry = {},
            )
            ComposerBar(
                draft = "",
                onDraftChange = {},
                working = true,
                failed = false,
                elapsed = "3m05s",
                onSend = {},
                onInterrupt = {},
                onRetry = {},
            )
            ComposerBar(
                draft = "跑完顺手部署",
                onDraftChange = {},
                working = true,
                failed = false,
                elapsed = "3m05s",
                onSend = {},
                onInterrupt = {},
                onRetry = {},
            )
        }
    }
}

// —— chatv2 04 票 Roborazzi 基线（确认卡停靠式）——

/** 底部确认卡：挂起时盖住输入栏（stateless-bridge 11 用户拍板）；
 *  工具权限卡 = 工具名 + 说明 + 入参摘要（长命令折行）+ 拒绝/批准，作答失败给提示。 */
@Preview
@Composable
internal fun DockedConfirmPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ConfirmPanel(
                agentName = "Claude",
                prompt = Prompt(
                    terminal = "t1",
                    requestId = "r1",
                    content = PromptContent.Permission(
                        toolName = "Bash",
                        summary = "rm -rf build && ./gradlew assembleDebug --no-daemon -PbuildDir=/Users/demo/project/out",
                        description = "清理并重新构建",
                    ),
                ),
                error = "作答没送达，请重试",
                onAnswer = { _, _ -> },
                onAnswerQuestion = { _, _ -> },
            )
        }
    }
}

/** 链接白名单：http(s) 保持可点，file:// 与自定义 scheme 剥成纯文本。 */
@Preview
@Composable
internal fun LinkWhitelistPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            AiRich(
                text = "文档见 [官网](https://example.com/docs)；本地 [笔记](obsidian://open?vault=x)" +
                    " 与 [截图](file:///tmp/shot.png) 渲染为纯文本。",
                streaming = false,
            )
        }
    }
}
