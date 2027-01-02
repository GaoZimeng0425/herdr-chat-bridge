package dev.local.herdrchat.ui

import android.content.Context
import android.util.Log
import android.widget.Toast
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.stringSetPreferencesKey
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.local.herdrchat.bridgePairing
import dev.local.herdrchat.bridgePrefs
import dev.local.herdrchat.bridgeTokenKey
import dev.local.herdrchat.bridgeUrlKey
import dev.local.herdrchat.bridgeUrlsKey
import dev.local.herdrchat.chat.BannerGate
import dev.local.herdrchat.chat.ChatStore
import dev.local.herdrchat.chat.CreateSessionOutcome
import dev.local.herdrchat.chat.DraftStore
import dev.local.herdrchat.chat.FolderListing
import dev.local.herdrchat.chat.HistoryPaging
import dev.local.herdrchat.chat.ListWait
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.chat.ModelSwitching
import dev.local.herdrchat.chat.NewSessionDraft
import dev.local.herdrchat.chat.PaletteCommand
import dev.local.herdrchat.chat.SEEN_LABEL
import dev.local.herdrchat.chat.STARTING_FIRST_EVENT_TIMEOUT_MS
import dev.local.herdrchat.chat.SeenMarker
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.SessionCreation
import dev.local.herdrchat.chat.ToolVisibility
import dev.local.herdrchat.chat.TopSlot
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.bannerFor
import dev.local.herdrchat.chat.clearBanner
import dev.local.herdrchat.chat.dismiss
import dev.local.herdrchat.chat.openFailureReason
import dev.local.herdrchat.chat.screenFailureReason
import dev.local.herdrchat.chat.show
import dev.local.herdrchat.chat.toRequest
import dev.local.herdrchat.chat.withPinOverrides
import dev.local.herdrchat.fontScaleKey
import dev.local.herdrchat.keepScreenOnKey
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.GrpcBridgeClient
import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.NetworkWatcher
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.QuestionResponse
import dev.local.herdrchat.net.SessionInfo
import dev.local.herdrchat.net.SessionSwitchReopener
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.isPromptResolved
import dev.local.herdrchat.net.isSessionSwitched
import dev.local.herdrchat.net.parseTarget
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.usageReminderKey
import dev.local.herdrchat.widget.WidgetRenderer
import dev.local.herdrchat.widget.WidgetState
import dev.local.herdrchat.widget.markWidgetOffline
import dev.local.herdrchat.widget.widgetRows
import dev.local.herdrchat.widget.writeWidgetState
import dev.local.remotelink.core.Pairing
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** 命令清单 UI 态（cmdpal 02 票）：打开会话拉取；失败可重试（不吞空清单）。 */
sealed interface CommandCatalogUi {
    data object Idle : CommandCatalogUi
    data object Loading : CommandCatalogUi
    data class Ready(val commands: List<PaletteCommand>) : CommandCatalogUi
    data object Failed : CommandCatalogUi
}

/** UI 快照：ChatStore 的不可变投影，Compose 直接订阅。 */
data class Snapshot(
    val connState: BridgeState = BridgeState.Disconnected,
    /** bridge/hc 连接状态与版本；null = Watch 还没回。 */
    val bridgeStatus: dev.local.herdrchat.net.BridgeStatus? = null,
    /** 列表等得太久了（[dev.local.herdrchat.chat.ListWait]）：空列表不再摆骨架，写清原因。 */
    val listWaitedOut: Boolean = false,
    val agents: List<Agent> = emptyList(),
    val spaces: List<dev.local.herdrchat.net.Space> = emptyList(),
    /** 开着的会话；往下到 [earlierSaid]，以及 [draft]、[commands] 都是它的内容——加字段时 [forChat] 也要清。 */
    val openTerminal: String? = null,
    val messages: List<UiMessage> = emptyList(),
    /** 进行中的块（还没落盘的正文），接在消息列表末尾；见 [dev.local.herdrchat.chat.LiveBlock]。 */
    val liveBlocks: List<LiveBlock> = emptyList(),
    /** 打字光标（message-model 04）：投影层给出的是否在回复与锚定；见 [dev.local.herdrchat.chat.ChatStore.projectedCursor]。 */
    val projectedCursor: ProjectedCursor = ProjectedCursor(),
    /** 当前会话挂起的确认（最新一条）；会话页 blocked 以它为准。 */
    val prompt: Prompt? = null,
    /** 当前确认卡是否正在提交作答（防弱网连点）。 */
    val promptAnswering: Boolean = false,
    /** 上一次作答失败的提示。 */
    val promptError: String? = null,
    val loading: Boolean = false,
    val openFailed: Boolean = false,
    /** 重开同一条会话时的几样，见 [dev.local.herdrchat.chat.ChatStore] 的同名字段。 */
    val refreshing: Boolean = false,
    val refreshFailed: Boolean = false,
    val listVersion: Int = 0,
    val listGeneration: Int = 0,
    val listFromEntry: Boolean = false,
    /** 打开失败的原因，见 [dev.local.herdrchat.chat.openFailureReason]。 */
    val openError: String? = null,
    /** 刚新建、还没来过整串的会话，见 [starting]。 */
    val startingTerminal: String? = null,
    /** 当前会话的内容有没有人提供（agent-adapters 01）：null = 这种 agent 没有适配器（或旧 bridge 不带）；会话页空列表时据此说实话。 */
    val adapterState: String? = null,
    /** 还有更早的可翻：滑到顶部自动触发加载。 */
    val moreHistory: Boolean = false,
    /** 正在拉取更早一页历史（顶部浮层轻提示 + 防重入）。 */
    val loadingEarlier: Boolean = false,
    /** 见 [dev.local.herdrchat.chat.ChatStore.historyLoads]。 */
    val historyLoads: Int = 0,
    /** 往前翻的编号（最上面那条；供顶部自动翻页按编号防失败死循环）。 */
    val historyCursor: String = "",
    /** 还没载入的那些里你说过的每一句，见 [dev.local.herdrchat.chat.ChatStore.earlierSaid]。 */
    val earlierSaid: List<BridgeEvent.SaidMark> = emptyList(),
    /** 本地配对偏好是否已完成首次读取：未就绪前不决定引导/主界面路由，避免冷启动首帧闪过引导页。 */
    val prefsLoaded: Boolean = false,
    val url: String = "",
    val token: String = "",
    /** 当前会话草稿（chatv2 01 票：per-terminal，DataStore 持久化）。 */
    val draft: String = "",
    /** 命令面板清单：按打开会话的终端拉取（由 Mods `$.command.list()` 上报）。 */
    val commands: CommandCatalogUi = CommandCatalogUi.Idle,
    /** 聊天里显示多少工具调用（对齐 T3 Code 的 ToolCallVisibility；审批/提问不受它影响）。 */
    val toolVisibility: ToolVisibility = ToolVisibility.ShowAll,
    /** 全局字体缩放档位（设置页「字体大小」；与系统字体大小叠乘）。 */
    val fontScale: FontScale = FontScale.Standard,
    /** 账户用量（session-info 03）：bridge 转来的最新一份读数；null = 还没有（Inbox 不显示小条）。 */
    val accountUsage: dev.local.herdrchat.net.AccountUsage? = null,
    /** 用量页「额度恢复时提醒我」开关（本票只存设置，提醒怎么发另议）。 */
    val usageReminder: Boolean = false,
    /** 设置页「保持屏幕常亮」（moshi-parity 01）：开着时根布局挂 keepScreenOn，列表页与会话页不熄屏。 */
    val keepScreenOn: Boolean = false,
    /** 普通程序子会话只读终端画面（session-card-v2：按需读屏 + 手动刷新，无轮询）。 */
    val terminalScreenTerminal: String? = null,
    val terminalScreen: TerminalScreenUi = TerminalScreenUi.Loading,
    /** 根布局顶部全局插槽的内容（parity-1-discover 05：横幅；演示条之后也挂这里）。 */
    val topSlot: TopSlot = TopSlot(),
) {
    /** 打开着的是刚新建、还没来过整串的会话：骨架屏上浮着「正在启动」，先不让发话。 */
    val starting: Boolean get() = openTerminal != null && openTerminal == startingTerminal
}

class AppViewModel(private val context: Context) : ViewModel() {
    private companion object {
        const val TAG = "AppViewModel"

        /** 连不上多久才让小部件清空报错：短于这段的连接抖动不算断线。 */
        const val NOT_READY_GRACE_MS = 8_000L
    }

    private val store = ChatStore()
    private var connState = BridgeState.Disconnected

    private val listWait = ListWait(viewModelScope, onOver = { publish() })
    private var openJob: Job? = null

    /** 刚新建、还没来过整串的会话：打开它要等 Claude Code 启动。 */
    private var startingTerminal: String? = null

    /** 退到后台时流是我们主动关的（不是断线）：回前台才自动重开，且只重开这一次。 */
    private var streamPausedByBackground = false
    private var foreground = true
    private val switchReopener = SessionSwitchReopener()

    /** 往更早翻；换会话、重开、收到新整串、退到后台时作废在途的那笔。 */
    private val history = HistoryPaging(
        store,
        viewModelScope,
        fetch = ::historyPage,
        refreshSettled = { snapshot.first { !it.refreshing || it.refreshFailed } },
        reopen = { openChat(it) },
        changed = { publish() },
    )

    // 会话草稿（chatv2 01 票）：per-terminal 隔离 + DataStore 持久化（进程重启存活）；
    // 写盘 300ms 去抖（逐键写太密），发送成功即清。
    private val draftStore = DraftStore(object : DraftStore.Persist {
        private fun key(terminal: String) = stringPreferencesKey("draft.$terminal")
        override suspend fun read(terminal: String): String? = context.bridgePrefs.data.first()[key(terminal)]
        override suspend fun write(terminal: String, draft: String) {
            context.bridgePrefs.edit { it[key(terminal)] = draft }
        }
        override suspend fun remove(terminal: String) {
            context.bridgePrefs.edit { it.remove(key(terminal)) }
        }
    })
    private var currentDraft = ""
    private var draftWriteJob: Job? = null

    private var prefsLoaded = false
    private var toolVisibility: ToolVisibility = ToolVisibility.ShowAll
    private var fontScale: FontScale = FontScale.Standard
    private var usageReminder = false
    private var keepScreenOn = false

    // 下面几个也是 publish 与偏好订阅要用的，得排在 init 前面：偏好已经在内存里时（小部件刚在同一个进程里刷新过），
    // 订阅会在构造的半路上就收到它，排在后面的字段那时还是 null，打开 app 就崩（2026-12-27 测试撞出来的）

    /** 横幅抑制闸（parity-1-discover 05）与顶部插槽状态。 */
    private val bannerGate = BannerGate()
    private var topSlot = TopSlot()
    private var bannerSeq = 0L

    /** 写已读的决策器：只针对正开着的会话。 */
    private val seenMarker = SeenMarker()
    private var lastWidgetWrite = 0L

    /** 命令清单 UI 态（当前打开会话的）及请求代次保护，防旧慢回包覆写新清单。 */
    private var commandsUi: CommandCatalogUi = CommandCatalogUi.Idle
    private var commandsJob: Job? = null
    private var commandsSeq = 0L
    private var terminalScreenTerminal: String? = null
    private var terminalScreenUi: TerminalScreenUi = TerminalScreenUi.Loading
    private var screenJob: Job? = null
    private val client: GrpcBridgeClient = GrpcBridgeClient(
        viewModelScope,
        onEvent = { event ->
            // 同终端的新整串（重开、重连）：取消在途翻页并作废其代次，防止旧页晚到回灌
            if (event is BridgeEvent.ProjectedList && event.terminal == store.openTerminal) {
                history.invalidate()
                switchReopener.onList()
                if (event.terminal == startingTerminal) startingTerminal = null
            }
            // 横幅（parity-1-discover 05）：与事件到达前的会话表比较，先算再并入 store
            val banner = bannerFor(store.agents, event)
            store.onEvent(event)
            if (banner != null && bannerGate.admits(banner)) topSlot = topSlot.show(banner, ++bannerSeq)
            if (event is BridgeEvent.AgentsSnapshot || event is BridgeEvent.AgentUpdated ||
                event is BridgeEvent.AgentGone
            ) {
                sessionActions.onAgents(store.agents, snapshot = event is BridgeEvent.AgentsSnapshot)
                writeWidgetSnapshot()
                markSeenIfDue()
            }
            publish()
        },
        onState = { state ->
            connState = state
            publish()
            // 连不上要让小部件跟着为空报错（2026-12-03 用户拍板，不留旧数据）。留一段宽限再写：
            // 刚启动还在连、或重连时短暂离开 READY，都不该让桌面上闪一下错误
            if (state != BridgeState.Ready) {
                viewModelScope.launch {
                    delay(NOT_READY_GRACE_MS)
                    if (connState != BridgeState.Ready) markWidgetOffline()
                }
            }
        },
        onReady = {
            // 重连成功：自动重开当前会话（整串回来前留着上一次的画面）
            // 后台里连上的不开流，记着等回前台再开
            if (foreground) reopenChat() else streamPausedByBackground = store.openTerminal != null
        },
        onReached = ::rememberReached,
    )

    init {
        addCloseable(NetworkWatcher(context, client::networkChanged))
    }

    /** 连上的不是排第一的地址（multi-network）：记成「上次连上的」，下次先试它、设置页显示它。
     *  配置随之重新发一遍，客户端认出是同一组地址只是换了排序，不会重连。 */
    private suspend fun rememberReached(pairing: Pairing) {
        context.bridgePrefs.edit { prefs ->
            // 用户可能刚扫了新码，那就别拿旧的盖上去
            if (prefs[bridgeTokenKey] == pairing.token) prefs[bridgeUrlKey] = pairing.endpoints.first().toString()
        }
    }

    private val _snapshot = MutableStateFlow(Snapshot())
    val snapshot: StateFlow<Snapshot> = _snapshot

    /** 新建面板的开合 / 预选 / 提交中（new-space-and-session 03）。 */
    private val _createSheet = MutableStateFlow(CreateSheetUi())
    val createSheet: StateFlow<CreateSheetUi> = _createSheet

    /** 新建成、要直接打开的会话：给根导航的一次性信号，拿走即清。 */
    private val _createdTerminal = MutableStateFlow<String?>(null)
    val createdTerminal: StateFlow<String?> = _createdTerminal

    fun consumeCreatedTerminal() {
        _createdTerminal.value = null
    }

    /** 长按会话卡片的面板（置顶、关标签页）。 */
    val sessionActions: SessionActionsController = SessionActionsController(
        scope = viewModelScope,
        calls = client,
        say = { AppToast.show(context, it, Toast.LENGTH_LONG) },
        onChanged = { publish() },
        onClosed = ::onTabClosed,
    )

    /** 刚关掉标签页的终端：给根导航的一次性信号（开着它们的页面退回列表），拿走即清。 */
    private val _closedTerminals = MutableStateFlow<Set<String>>(emptySet())
    val closedTerminals: StateFlow<Set<String>> = _closedTerminals

    fun consumeClosedTerminals() {
        _closedTerminals.value = emptySet()
    }

    private fun onTabClosed(terminals: Set<String>) {
        // 先收流：终端结束后流会以错误收尾，别让它变成「加载失败」
        if (store.openTerminal in terminals) {
            openJob?.cancel()
            openJob = null
            store.close()
        }
        _closedTerminals.value = terminals
        publish()
    }

    private val sessionCreation = SessionCreation { request -> client.createSession(request) }

    init {
        // 已删的设置（2026-12-03）：命令收藏、「新消息模型（试验）」开关（message-model 09 起新路是唯一的路）——
        // 清掉旧版本留在偏好里的键，没有代码再读它们
        viewModelScope.launch {
            context.bridgePrefs.edit {
                it.remove(stringSetPreferencesKey("cmdpal.favorites"))
                it.remove(booleanPreferencesKey("newMessageModel"))
            }
        }
        viewModelScope.launch {
            var paired: Pairing? = null
            context.bridgePrefs.data.collect { prefs ->
                val url = prefs[bridgeUrlKey].orEmpty()
                val token = prefs[bridgeTokenKey].orEmpty()
                // 几个地址错开着一起试（multi-network）：上次连上的排第一，其余按配对码给的优先级
                // 存草稿、改字号也会走到这里，配对没变就不惊动：令牌被拒停下以后不能因此又去试
                val pairing = prefs.bridgePairing()
                if (pairing != null && pairing != paired) client.connect(pairing)
                paired = pairing
                toolVisibility = ToolVisibility.fromRaw(prefs[stringPreferencesKey("toolCallVisibility")])
                fontScale = FontScale.fromRaw(prefs[fontScaleKey])
                usageReminder = prefs[usageReminderKey] ?: false
                keepScreenOn = prefs[keepScreenOnKey] ?: false
                prefsLoaded = true
                // 未配置 = 引导页：不弹横幅（已挂着的也撤下）
                val onboarding = url.isBlank() || token.isBlank()
                bannerGate.setOnboarding(onboarding)
                if (onboarding) topSlot = topSlot.clearBanner()
                publish(url = url, token = token)
            }
        }
    }

    /** 手输、adb 直通：只有这一个地址。认不出来的照样存下，设置页看得到填了什么、好改 */
    fun connect(url: String, token: String) {
        val pairing = parseTarget(url)?.let { Pairing.of(token.trim(), listOf(it)) }
        if (pairing != null) return connect(pairing)
        client.disconnect()
        viewModelScope.launch { savePairing(url.trim(), token.trim(), addresses = listOf(url.trim())) }
    }

    /** 扫码：码里带着这台 Mac 全部能连的地址（multi-network）。配置落库后上面那个订阅也会再连一次，客户端认得出、不重连。 */
    fun connect(pairing: Pairing) {
        val addresses = pairing.endpoints.map { it.toString() }
        viewModelScope.launch { savePairing(addresses.first(), pairing.token, addresses) }
        client.connect(pairing)
    }

    private suspend fun savePairing(url: String, token: String, addresses: List<String>) {
        context.bridgePrefs.edit {
            it[bridgeUrlKey] = url
            it[bridgeTokenKey] = token
            it[bridgeUrlsKey] = addresses.joinToString("\n")
        }
    }

    /** 断开 = 解除配对（对齐 iOS AppModel.disconnect 语义）：清配置回引导页。
     *  只断 channel 不清配置会死锁在「未连接」——引导页只在未配置时出现，设置页无重连入口。 */
    fun disconnect() {
        viewModelScope.launch {
            context.bridgePrefs.edit {
                it.remove(bridgeUrlKey)
                it.remove(bridgeTokenKey)
                it.remove(bridgeUrlsKey)
            }
        }
        client.disconnect()
    }

    /** 点浮动「+」：打开新建面板；[preset] 是在空间内页点开时默认选中的那个空间的身份。 */
    fun openCreateSheet(preset: String? = null) {
        if (_createSheet.value.submitting) return
        _createSheet.value = CreateSheetUi(open = true, preset = preset)
    }

    fun closeCreateSheet() {
        if (_createSheet.value.submitting) return
        _createSheet.value = _createSheet.value.copy(open = false)
    }

    /**
     * 新建会话（new-space-and-session 03）：交给 bridge。建成了关面板、直接进这条会话（经 [createdTerminal]，
     * 走 deep-link 同一个入口：单栏推会话页，双栏选中进右栏）；没建成只提示原因，面板和填的内容都留着。
     * 重复点不产生第二个请求。
     */
    fun createSession(draft: NewSessionDraft) {
        if (_createSheet.value.submitting) return
        if (draft.toRequest() == null) return
        _createSheet.value = _createSheet.value.copy(submitting = true)
        viewModelScope.launch {
            val outcome = sessionCreation.submit(draft)
            when (outcome) {
                is CreateSessionOutcome.Created -> {
                    _createSheet.value = CreateSheetUi()
                    startingTerminal = outcome.terminal
                    publish() // 会话页第一帧就得知道它在启动（见 forChat）
                    _createdTerminal.value = outcome.terminal
                }
                is CreateSessionOutcome.Failed -> {
                    _createSheet.value = _createSheet.value.copy(submitting = false)
                    AppToast.show(context, "没能新建：${outcome.reason}", Toast.LENGTH_LONG)
                }
            }
        }
    }

    /** 打开会话（[entering] = 用户点进来的，不是锁屏回来或重连）：OpenProjected 流挂起到断开为止（首条整串 15s 不到 → 错误态 + 重试）。 */
    fun openChat(terminal: String, entering: Boolean = false) {
        // 切走前把旧会话的去抖落盘补上（末 300ms 输入不丢），草稿先切到新会话内存值
        // （首帧不串显旧草稿；进程刚起内存 miss 时先空、盘值 restore 到达后覆盖）
        val previousTerminal = store.openTerminal
        draftWriteJob?.cancel()
        if (previousTerminal != null) {
            viewModelScope.launch { draftStore.flush(previousTerminal) }
        }
        store.open(terminal, entering)
        currentDraft = draftStore.draft(terminal)
        refreshCommands(terminal, reset = terminal != previousTerminal) // 命令面板清单随会话拉取（cmdpal 02 票）
        // 写已读（parity-1-discover 01）：换了会话就忘掉上一轮发过的记录（在眼前与否不变）；打开时先问一次
        seenMarker.reset()
        markSeenIfDue()
        history.invalidate()
        openJob?.cancel()
        openJob = viewModelScope.launch {
            val restored = draftStore.restore(terminal) // 进程重启后从 DataStore 捞回
            if (restored != currentDraft) publish()
            try {
                // 事件经 onEvent 回流 store
                if (terminal == startingTerminal) {
                    client.openProjectedSession(terminal, STARTING_FIRST_EVENT_TIMEOUT_MS)
                } else {
                    client.openProjectedSession(terminal, limit = if (store.refreshing) ChatStore.REOPEN_LIMIT else 0)
                }
                // 正常返回 = 服务端收流。整串到过就只是流结束（等 onReady 重开）；
                // 一个事件都没来就收了流——给错误态而不是无声转圈（整串到过时它是空操作）
                store.markOpenFailed("Mac 收了流但没给内容")
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "会话流断开/失败: ${e.message}")
                // 会话换了（omp 的探头刚报到、Claude 的 /clear、/resume）：服务端有意收的流，重开拿新整串，不算失败
                if (isSessionSwitched(e) && store.openTerminal == terminal && switchReopener.admit()) {
                    Log.i(TAG, "会话换了，自动重开: $terminal")
                    openChat(terminal)
                    return@launch
                }
                store.markOpenFailed(openFailureReason(e))
            }
            publish()
        }
        publish()
    }

    /** 输入区草稿变更：内存即时（切会话/组合内不丢），落盘 300ms 去抖。 */
    fun updateDraft(text: String) {
        currentDraft = text
        val terminal = store.openTerminal ?: return publish()
        draftStore.update(terminal, text)
        draftWriteJob?.cancel()
        draftWriteJob = viewModelScope.launch {
            delay(300)
            draftStore.flush(terminal)
        }
        publish()
    }

    /** 按引用取图（message-model 08）：会话页滑到那张图时才来取；失败抛出，图片框显示可重试。 */
    suspend fun projectedImage(terminal: String, ref: ImageRef): ByteArray = try {
        client.imageProjected(terminal, ref)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "imageProjected 失败: ${e.message}")
        throw e
    }

    /** 工具调用详情（tool-detail）：点开一张工具卡时才来取；失败抛出，详情页显示可重试。 */
    suspend fun toolDetail(terminal: String, toolUseId: String): ToolDetail = try {
        client.toolDetailProjected(terminal, toolUseId)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "toolDetail 失败: ${e.message}")
        throw e
    }

    /** 看 Mac 上一个文件夹里的子文件夹（folder-picker）：失败记日志后照样抛出，选择页说原因。 */
    suspend fun listFolders(path: String): FolderListing = try {
        client.listFolders(path)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "listFolders 失败: ${e.message}")
        throw e
    }

    /** 会话信息抽屉取数（session-info 02）：失败记日志后照样抛出，抽屉保持已有显示。 */
    suspend fun sessionInfo(terminal: String): SessionInfo = try {
        client.sessionInfo(terminal)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "sessionInfo 失败: ${e.message}")
        throw e
    }

    /** 换模型（model-effort-picker 03）：失败记日志后照样抛出，弹窗退回原值写原因。 */
    val modelSwitching: ModelSwitching = object : ModelSwitching {
        override suspend fun options(terminal: String) = logged("switchOptions") { client.switchOptions(terminal) }

        override suspend fun switchModel(terminal: String, alias: String) =
            logged("switchModel") { client.switchModel(terminal, alias) }

        override suspend fun switchEffort(terminal: String, level: String) =
            logged("switchEffort") { client.switchEffort(terminal, level) }
    }

    private suspend fun <T> logged(what: String, call: suspend () -> T): T = try {
        call()
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "$what 失败: ${e.message}")
        throw e
    }

    /** 加载失败后的「重试」：重新打开当前会话。 */
    fun reopenChat() {
        store.openTerminal?.let(::openChat)
    }

    /**
     * app 前后台（RootNav 用生命周期收集如实报告）。退到后台即撤下横幅；后台期间的横幅被抑制闸丢弃，
     * 回到前台不补弹。
     */
    fun setForeground(foreground: Boolean) {
        this.foreground = foreground
        bannerGate.setForeground(foreground)
        // 后台待久了连接可能早被系统断了，或者已经换了网，这边还没察觉
        if (foreground) client.networkChanged()
        if (!foreground) {
            topSlot = topSlot.clearBanner()
            // 在途的翻页随流一起作废：流关了 bridge 认不出编号，会被当成「会话已切换」在后台又把流开起来
            history.invalidate()
            store.endLoadEarlier()
            // 后台不留 OpenProjected 流：它会常驻一份整投影并跟着 Mods 上报一直收事件。
            // 取消 openJob 会级联取消底层 gRPC 流；回来时按原来的会话重开。
            if (openJob != null) {
                openJob?.cancel()
                openJob = null
                streamPausedByBackground = true
            }
        } else if (streamPausedByBackground) {
            streamPausedByBackground = false
            store.openTerminal?.let(::openChat)
        }
        publish()
    }

    /** 横幅消失（点击或 5 秒到时）；[id] 认领，旧横幅的到时不撤新的。 */
    fun dismissBanner(id: Long) {
        topSlot = topSlot.dismiss(id)
        publish()
    }

    /**
     * 会话页可见性变化（ChatVisibility 如实报告：页面在组合中且 app 在前台，[terminal] 是它所示的会话）。
     * 「开着」不等于「在眼前」——手机按返回、pad 右栏切到设置、退到后台，会话仍是 openTerminal，但用户没在看。
     * 写已读只认真可见；重新可见时轮数若已落后，补问一次。
     */
    fun setChatVisible(terminal: String, visible: Boolean) {
        seenMarker.setVisible(terminal, visible)
        bannerGate.setChatVisible(terminal, visible)
        markSeenIfDue()
    }

    /**
     * 写已读（parity-1-discover 01）：把正开着的会话的 herdr.seen 写成当前 turn，与 Mac 桌面共用
     * 同一份游标。发不发由 [SeenMarker] 定（页面所示的会话就是它、轮数落后、同一轮没发过）；失败只记
     * 日志、不打扰用户。界面不做乐观修改——白点等 hc 把新值经 Watch 流推回来才消失。
     */
    private fun markSeenIfDue() {
        val terminal = store.openTerminal ?: return
        val agent = store.agents.firstOrNull { it.terminal == terminal } ?: return
        if (!seenMarker.shouldMark(terminal, agent)) return
        launchUnary("markSeen", onFail = { seenMarker.onWriteFailed() }) {
            client.setLabel(terminal, SEEN_LABEL, agent.turn.toString())
        }
    }

    fun sendText(text: String) {
        val terminal = store.openTerminal ?: return
        store.send(text)
        // 乐观清草稿（ZCode 同款；发送失败走占位 Failed + 重试路，不回填草稿）
        currentDraft = ""
        draftWriteJob?.cancel()
        viewModelScope.launch { draftStore.clear(terminal) }
        sendAndReconcile(terminal, text)
    }

    fun retrySend() {
        val failed = store.messages.lastOrNull { it.sendState == SendState.Failed } ?: return
        val text = (failed.parts.firstOrNull() as? Part.Text)?.text ?: return
        store.retry(text)
        val terminal = store.openTerminal ?: return
        sendAndReconcile(terminal, text)
    }

    /** 发送占位与 unary 回执对账：成功撤本地占位（之后由投影层出它），失败 →Failed（UI 出重试）。 */
    private fun sendAndReconcile(terminal: String, text: String) {
        launchUnary(
            "send",
            onFail = { store.markSendResult(text, ok = false) },
        ) {
            client.sendText(terminal, text)
            store.markSendResult(text, ok = true)
        }
    }

    /** 往更早翻一页（滑到顶自动触发），见 [HistoryPaging.loadEarlier]。 */
    fun loadEarlier(onExpired: (String) -> Unit = {}) = history.loadEarlier(onExpired)

    /** 把历史一次补到 [id] 那条（点了指示条上还没载入的那句），见 [HistoryPaging.loadThrough]。 */
    suspend fun loadThrough(id: String, onFail: (String) -> Unit): Boolean = history.loadThrough(id, onFail)

    private suspend fun historyPage(terminal: String, before: String, limit: Int) = try {
        client.historyProjected(terminal, before, limit)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e
    } catch (e: Exception) {
        Log.w(TAG, "historyProjected 失败: ${e.message}")
        throw e
    }

    /** 回答工具权限。requestId 取自用户点的那张卡（不读 store 的当前卡：点击与换卡之间不能把作答串到下一条确认上）；撤卡等服务端 resolved。 */
    fun answerPermission(requestId: String, allow: Boolean) =
        answer(requestId) { terminal -> client.answerPermission(terminal, requestId, allow) }

    /** 回答选择题（每题选项或文字）；requestId 同上取自卡片。 */
    fun answerQuestion(requestId: String, responses: List<QuestionResponse>) =
        answer(requestId) { terminal -> client.answerQuestion(terminal, requestId, responses) }

    private fun answer(requestId: String, send: suspend (terminal: String) -> Unit) {
        val terminal = store.openTerminal ?: return
        if (store.answeringPromptId == requestId) return
        store.markAnswering(requestId)
        publish()
        launchUnary(
            "answerPrompt",
            onFail = {
                val alreadyHandled = isPromptResolved(it)
                store.markAnswerFailed(requestId, alreadyHandled = alreadyHandled, error = it)
                // 不是失败，卡也撤了：说一声就好
                if (alreadyHandled) AppToast.show(context, "这个确认已在别处处理")
            },
        ) { send(terminal) }
    }

    fun interrupt(onFail: (String) -> Unit = {}) {
        val terminal = store.openTerminal ?: return
        launchUnary("interrupt", onFail = { onFail(it.message ?: "打断失败") }) {
            client.interrupt(terminal)
        }
    }

    /**
     * 命令面板清单拉取（打开会话 / 重试 / 开面板或会话重置时静默刷新共用）。
     * `reset = true`（切会话）立刻清空并显 Loading；`reset = false` 时若已有非空列表则静默后台更新（不闪、失败保旧表）。
     */
    fun refreshCommands(terminal: String, reset: Boolean = true) {
        val seq = ++commandsSeq
        commandsJob?.cancel()
        val keepExisting = !reset && commandsUi is CommandCatalogUi.Ready &&
            (commandsUi as CommandCatalogUi.Ready).commands.isNotEmpty()
        if (!keepExisting) {
            commandsUi = CommandCatalogUi.Loading
            publish()
        }
        commandsJob = viewModelScope.launch {
            try {
                val entries = client.listCommands(terminal)
                if (commandsSeq == seq && store.openTerminal == terminal) {
                    // 静默刷新拿到空清单（Mods 还没为换过的会话报到）时不拿它盖掉已有的列表
                    if (!keepExisting || entries.isNotEmpty()) {
                        commandsUi = CommandCatalogUi.Ready(
                            entries.map { PaletteCommand(it.name, it.description, if (it.hasScope()) it.scope else null) },
                        )
                    }
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "listCommands 失败: ${e.message}")
                if (commandsSeq == seq && store.openTerminal == terminal && !keepExisting) {
                    commandsUi = CommandCatalogUi.Failed
                }
            }
            if (commandsSeq == seq && store.openTerminal == terminal) publish()
        }
    }

    /** 失败态 / 空态点击重试，或重新打开面板时静默拉最新清单。 */
    fun retryCommands() {
        store.openTerminal?.let { refreshCommands(it, reset = false) }
    }

    /** 打开或手动刷新普通程序子会话的只读终端画面（session-card-v2：不自动轮询）。 */
    fun loadTerminalScreen(terminal: String) {
        val previous = terminalScreenUi
        // 同一终端的刷新：留着上一屏内容、只把刷新钮置灰；换了终端：回到读取中
        terminalScreenUi =
            if (terminalScreenTerminal == terminal && previous is TerminalScreenUi.Ready) {
                previous.copy(refreshing = true)
            } else {
                TerminalScreenUi.Loading
            }
        terminalScreenTerminal = terminal
        publish()
        screenJob?.cancel()
        screenJob = viewModelScope.launch {
            try {
                val text = client.readScreen(terminal)
                if (terminalScreenTerminal == terminal) {
                    terminalScreenUi = TerminalScreenUi.Ready(text = text, refreshing = false)
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "readScreen 失败: ${e.message}")
                if (terminalScreenTerminal == terminal) {
                    terminalScreenUi = TerminalScreenUi.Failed(screenFailureReason(e))
                }
            }
            publish()
        }
    }

    /** 用量页「额度恢复时提醒我」（session-info 03）：只落盘，由偏好收集器汇入快照；提醒怎么发另议。 */
    fun setUsageReminder(on: Boolean) {
        viewModelScope.launch { context.bridgePrefs.edit { it[usageReminderKey] = on } }
    }

    /** 设置页「保持屏幕常亮」（moshi-parity 01）：只落盘，由偏好收集器汇入快照。 */
    fun setKeepScreenOn(on: Boolean) {
        viewModelScope.launch { context.bridgePrefs.edit { it[keepScreenOnKey] = on } }
    }

    /** 工具调用可见性：只落盘，由偏好收集器汇入快照。 */
    fun setToolVisibility(visibility: ToolVisibility) {
        viewModelScope.launch {
            context.bridgePrefs.edit { it[stringPreferencesKey("toolCallVisibility")] = visibility.name }
        }
    }

    /** 字体大小档位：只落盘，由偏好收集器汇入快照并驱动顶层 HerdrTheme。 */
    fun setFontScale(scale: FontScale) {
        viewModelScope.launch {
            context.bridgePrefs.edit { it[fontScaleKey] = scale.name }
        }
    }

    /** unary 调用：快败（deadline 已在客户端配好），失败记日志 + 可选回执处理，不打断 UI。 */
    private fun launchUnary(
        what: String,
        onFail: (Exception) -> Unit = {},
        block: suspend () -> Unit,
    ) {
        viewModelScope.launch {
            try {
                block()
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (e: Exception) {
                Log.w(TAG, "$what 失败: ${e.message}")
                onFail(e)
            }
            publish()
        }
    }

    /** agent 面变化 → 写 widget 快照并推送重绘（2s 节流）。只在连得上时写；连不上走 [markWidgetOffline]。 */
    private fun writeWidgetSnapshot() {
        if (connState != BridgeState.Ready) return
        val now = System.currentTimeMillis()
        if (now - lastWidgetWrite < 2_000) return
        lastWidgetWrite = now
        val state = WidgetState(online = true, snapshotAt = now, rows = widgetRows(store.agents))
        viewModelScope.launch(Dispatchers.IO) {
            context.writeWidgetState(state)
            WidgetRenderer.push(context) // app 存活期推送秒级刷 widget
        }
    }

    /** 连不上：小部件清空报错，不留旧数据（与刷新 Worker 拉取失败走同一个写入口）。 */
    private fun markWidgetOffline() {
        viewModelScope.launch(Dispatchers.IO) {
            context.markWidgetOffline()
            WidgetRenderer.push(context)
        }
    }

    private fun publish(url: String? = null, token: String? = null) {
        listWait.update(waiting = isListComing(connState, store.bridgeStatus))
        _snapshot.value = Snapshot(
            connState = connState,
            bridgeStatus = store.bridgeStatus,
            listWaitedOut = listWait.over,
            agents = store.agents.withPinOverrides(sessionActions.pinOverrides),
            spaces = store.spaces,
            openTerminal = store.openTerminal,
            messages = store.messages,
            liveBlocks = store.liveBlocks,
            projectedCursor = store.projectedCursor,
            prompt = store.prompt,
            promptAnswering = store.promptAnswering,
            promptError = store.promptError,
            loading = store.loading,
            openFailed = store.openFailed,
            refreshing = store.refreshing,
            refreshFailed = store.refreshFailed,
            listVersion = store.listVersion,
            listGeneration = store.listGeneration,
            listFromEntry = store.listFromEntry,
            openError = store.openError,
            startingTerminal = startingTerminal,
            adapterState = store.adapterState,
            moreHistory = store.moreHistory,
            loadingEarlier = store.loadingEarlier,
            historyLoads = store.historyLoads,
            historyCursor = store.historyCursor().orEmpty(),
            earlierSaid = store.earlierSaid,
            prefsLoaded = prefsLoaded,
            url = url ?: _snapshot.value.url,
            token = token ?: _snapshot.value.token,
            draft = currentDraft,
            commands = commandsUi,
            toolVisibility = toolVisibility,
            fontScale = fontScale,
            accountUsage = store.accountUsage,
            usageReminder = usageReminder,
            keepScreenOn = keepScreenOn,
            terminalScreenTerminal = terminalScreenTerminal,
            terminalScreen = terminalScreenUi,
            topSlot = topSlot,
        )
    }
}
