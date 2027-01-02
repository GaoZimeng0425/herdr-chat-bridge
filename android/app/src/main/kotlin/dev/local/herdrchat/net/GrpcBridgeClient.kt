package dev.local.herdrchat.net

import android.util.Log
import bridge.v1.AgentsServiceGrpcKt
import bridge.v1.Bridge
import bridge.v1.ChatServiceGrpcKt
import bridge.v1.CommandsServiceGrpcKt
import dev.local.herdrchat.chat.FolderListing
import dev.local.herdrchat.chat.NewSessionRequest
import dev.local.remotelink.client.ClientLink
import dev.local.remotelink.client.ClientState
import dev.local.remotelink.client.Connector
import dev.local.remotelink.client.Dialer
import dev.local.remotelink.core.Pairing
import io.grpc.CallOptions
import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.mapNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.plus
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit

/** 会话流首事件超时（黑洞链路 15s 内出错误态，替代 WS 时代的手写超时 job）。 */
class OpenTimeoutException(val terminal: String) :
    Exception("打开会话超时（15s 无整串）：$terminal")

/**
 * bridge 的 gRPC 客户端（06 票，替代 OkHttp WS 版 BridgeClient）。
 *
 * 连哪个地址、断了怎么重来、换网怎么换，都在 remote-link 的 [ClientLink] 里：几个地址错开着一起试，
 * 连上一个就只留它，别的都关掉。这里只管在连着的那条（[BridgeConnection]）上收发。
 * 会话流等连上再开；unary 快败快重试（调用方决定），没连着时当场失败。
 */
class GrpcBridgeClient(
    private val scope: CoroutineScope,
    private val onEvent: (BridgeEvent) -> Unit,
    private val onState: (BridgeState) -> Unit,
    /** 连上了：上层重开当前会话（原 WS onAuthed 的重开语义）。 */
    private val onReady: () -> Unit = {},
    /** 连上的不是排第一的地址：给的是把它挪到最前的配对，上层存下来，下次先试它。 */
    onReached: suspend (Pairing) -> Unit = {},
    dialer: Dialer = Dialer(),
) : SessionActionCalls {
    private companion object {
        const val TAG = "GrpcBridge"
        const val OPEN_FIRST_EVENT_TIMEOUT_MS = 15_000L
        const val UNARY_DEADLINE_SECONDS = 10L
        const val HISTORY_DEADLINE_SECONDS = 15L
        const val CREATE_DEADLINE_SECONDS = 15L // 新建会话：bridge 那边限时 10 秒
        const val SWITCH_DEADLINE_SECONDS = 90L // 换模型 / effort：bridge 那边限时 75 秒
        const val TAB_DEADLINE_SECONDS = 25L // 关标签页：bridge 那边查、关、（关的超时了）再查，各限时 5 秒
    }

    /** 建 channel 要加载一大批类，不占主线程 */
    private val background = scope + Dispatchers.Default

    private val link = ClientLink(
        background,
        Connector { endpoint, token -> BridgeConnection.open(endpoint, token, background) },
        dialer,
        onReached = onReached,
    )

    /** 要连的那台 Mac；没配对是 null */
    private var target: Pairing? = null
    private var reported = BridgeState.Disconnected

    init {
        // 第一个是还没开始时的状态，不用报：这会儿上层多半还没构造完
        scope.launch { link.state.drop(1).collectLatest(::follow) }
    }

    /** 连这台 Mac。同一个令牌、同一组地址（只换了排序也算）又在连着时不动；令牌被拒停下以后再调会重试。
     *  在 scope 所在的线程上调：会当场回调 [onState]。 */
    fun connect(pairing: Pairing) {
        val current = target
        val isSame = current?.token == pairing.token && current.endpoints.toSet() == pairing.endpoints.toSet()
        if (isSame && link.state.value !is ClientState.Unauthorized) return
        target = pairing
        // 真去连在后台起，它自己报的「正在连」会迟到，主线程忙时还会被后面的状态盖掉：在这儿先报，界面不会先说一声「未连接」。
        // 令牌被拒之后的重试不抢着报：又被拒、中间那声「正在连」恰好被盖掉时，link 的状态和上次一样、不会再发，抢了就停在「正在连」
        if (reported == BridgeState.Disconnected) report(BridgeState.Connecting)
        link.start(pairing)
    }

    fun disconnect() {
        target = null
        scope.launch {
            if (target != null) return@launch
            link.stop()
            // link 还没动过就停下时它的状态没变、不会发
            if (target == null) report(BridgeState.Disconnected)
        }
    }

    /** 手机换了网，或者从后台回来：连着的问一声还通不通，不通就换地址；没连着的马上重试。哪个线程都能叫。 */
    fun networkChanged() = link.networkChanged()

    /** 状态迁移留痕：换地址、重连风暴都从这段日志判。[ClientState] 里没有令牌。 */
    private suspend fun follow(state: ClientState<BridgeConnection>) {
        Log.i(TAG, "$state")
        report(
            when (state) {
                // 停下又马上叫它连：这一声是旧的
                ClientState.Stopped -> if (target == null) BridgeState.Disconnected else BridgeState.Connecting
                is ClientState.Connecting, is ClientState.Waiting -> BridgeState.Connecting
                is ClientState.Connected -> BridgeState.Ready
                is ClientState.Unauthorized -> BridgeState.Unauthorized
            },
        )
        if (state !is ClientState.Connected) return
        onReady()
        for (event in state.connection.events) ProtoMapping.watchEvent(event)?.let(onEvent)
    }

    private fun report(state: BridgeState) {
        if (state == reported) return
        reported = state
        onState(state)
    }

    /**
     * 打开会话流（OpenProjected，message-model 02 起）：首条是整串，之后是历史追加 / 按编号改、进行中接字 / 整段重设与确认卡事件。
     * 首事件（整串）15s 内不到（含等连上的时间）抛 [OpenTimeoutException]，调用方转错误态 + 重试入口。真正的 gRPC deadline 不适用于长寿流
     * （15s 会杀健康流），首事件闸门用结构化超时——超时取消级联取消底层 RPC，语义等同 deadline。
     * 流中断（断线/服务端关停）以异常冒出；正常返回只发生在服务端收流。
     */
    suspend fun openProjectedSession(
        terminal: String,
        firstEventTimeoutMs: Long = OPEN_FIRST_EVENT_TIMEOUT_MS,
        /** 整串最多几条；0 = 服务端默认（50）。 */
        limit: Int = 0,
    ) {
        if (target == null) throw notConnected()
        val request = Bridge.OpenRequest.newBuilder().setTerminal(terminal).setLimit(limit).build()
        coroutineScope {
            val first = CompletableDeferred<Unit>()
            val collecting = launch {
                // 正在连的时候点开会话：等它连上，不当场报错
                val connection = link.state.mapNotNull { (it as? ClientState.Connected)?.connection }.first()
                ChatServiceGrpcKt.ChatServiceCoroutineStub(connection.channel)
                    .openProjected(request, connection.authMetadata())
                    .collect { event ->
                        first.complete(Unit)
                        ProtoMapping.projectedEvent(event, terminal)?.let(::dispatch)
                    }
            }
            if (withTimeoutOrNull(firstEventTimeoutMs) { first.await() } == null) {
                throw OpenTimeoutException(terminal) // scope 退出取消 collecting → RPC 取消
            }
            collecting.join() // 长寿：流断开/结束才返回（异常由子协程向 scope 传播）
        }
    }

    /** 发一句话（unary，10s deadline）。成功 = hc 收下；之后由投影层在流上出它（占位 → 正式那条）。 */
    suspend fun sendText(terminal: String, text: String) {
        val connection = connection()
        unaryStub(connection).send(
            Bridge.SendRequest.newBuilder().setTerminal(terminal).setText(text).build(),
            connection.authMetadata(),
        )
    }

    /**
     * 往上翻页（message-model 07，unary，15s deadline）：给最上面那条的编号，取整串里它之前的一页
     * （至多 [limit] 条；0 = 服务端默认 50）。
     * 编号对不上（会话已换号）抛 FAILED_PRECONDITION（[isCursorExpired]），调用方重开会话 = 重发整串。
     */
    suspend fun historyProjected(terminal: String, beforeId: String, limit: Int = 0): BridgeEvent.ProjectedPage {
        val connection = connection()
        val reply = unaryStub(connection, HISTORY_DEADLINE_SECONDS).historyProjected(
            Bridge.ProjectedHistoryRequest.newBuilder()
                .setTerminal(terminal).setBeforeId(beforeId).setLimit(limit)
                .build(),
            connection.authMetadata(),
        )
        return ProtoMapping.projectedPage(reply, terminal)
    }

    /**
     * 按引用取图（message-model 08，unary，deadline 同 [historyProjected]）：图片原始字节。引用失效（会话已换号、那一行还没写进
     * 会话文件等）抛 FAILED_PRECONDITION（message 前缀 image_unavailable），调用方显示失败、可重试。
     */
    suspend fun imageProjected(terminal: String, ref: ImageRef): ByteArray {
        val connection = connection()
        val request = Bridge.ProjectedImageRequest.newBuilder()
            .setTerminal(terminal)
            .setRef(
                Bridge.ImageRef.newBuilder()
                    .setRowId(ref.rowId).setBlock(ref.block).setMediaType(ref.mediaType).setBytes(ref.bytes)
                    .apply { ref.inner?.let { setInner(it) } },
            )
            .build()
        return unaryStub(connection, HISTORY_DEADLINE_SECONDS).imageProjected(request, connection.authMetadata()).data.toByteArray()
    }

    suspend fun interrupt(terminal: String) {
        val connection = connection()
        unaryStub(connection).interrupt(
            Bridge.InterruptRequest.newBuilder().setTerminal(terminal).build(),
            connection.authMetadata(),
        )
    }

    /**
     * 按引用取工具调用详情（tool-detail，unary，deadline 同 history）：给整串里那张工具卡的调用号。拿不到（会话已换号、流已关、
     * 那两行还没写进会话文件）抛 FAILED_PRECONDITION（message 前缀 tool_unavailable），调用方显示失败、可重试。
     */
    suspend fun toolDetailProjected(terminal: String, toolUseId: String): ToolDetail {
        val connection = connection()
        val reply = unaryStub(connection, HISTORY_DEADLINE_SECONDS).toolDetailProjected(
            Bridge.ProjectedToolDetailRequest.newBuilder()
                .setTerminal(terminal)
                .setToolUseId(toolUseId)
                .build(),
            connection.authMetadata(),
        )
        return ProtoMapping.toolDetail(reply)
    }

    /**
     * 设置 / 删除自定义 label（unary，快败；值空串 = 删除该键）。写已读（`herdr.seen`）走这里：
     * 回执只代表 hc 收下，新值经 Watch 流的 updated 推回来，界面以推回的为准。
     */
    override suspend fun setLabel(terminal: String, key: String, value: String) {
        val connection = connection()
        AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(UNARY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        ).label(
            Bridge.LabelRequest.newBuilder()
                .setTerminal(terminal)
                .putLabels(key, value)
                .build(),
            connection.authMetadata(),
        )
    }

    /**
     * 新建会话（new-space-and-session 03，unary）：回新会话的终端地址。bridge 那边自己限时 10 秒
     * （要等 Mac 上的 Herdr 窗口程序应答），所以这里的时限比普通请求长。没建成抛 FAILED_PRECONDITION
     * （message 前缀 create_session_failed，原因在后），由 `chat/SessionCreation` 翻成一句给用户看的话。
     */
    suspend fun createSession(request: NewSessionRequest): String {
        val connection = connection()
        val builder = Bridge.CreateSessionRequest.newBuilder()
        when (request) {
            is NewSessionRequest.InSpace -> builder.setSpace(request.spaceId)
            is NewSessionRequest.NewSpace -> builder.setNewSpace(
                Bridge.NewSpace.newBuilder().setFolder(request.folder).setName(request.name).build(),
            )
        }
        val reply = AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(CREATE_DEADLINE_SECONDS, TimeUnit.SECONDS),
        ).createSession(builder.build(), connection.authMetadata())
        return reply.terminal
    }

    /** 看 Mac 上一个文件夹里的子文件夹（folder-picker，unary）；空路径 = 个人文件夹。bridge 自己限时 8 秒，这里放宽到等得到它的说法。 */
    suspend fun listFolders(path: String): FolderListing {
        val connection = connection()
        val reply = agentsStub(connection, HISTORY_DEADLINE_SECONDS)
            .listFolders(Bridge.ListFoldersRequest.newBuilder().setPath(path).build(), connection.authMetadata())
        return FolderListing(reply.path, reply.parent, reply.home, reply.foldersList, reply.truncated)
    }

    /** 关标签页前问一遍里面有什么（unary；Mac 上要起一次子进程）。 */
    override suspend fun inspectTab(terminal: String): TabInfo {
        val connection = connection()
        val reply = agentsStub(connection, TAB_DEADLINE_SECONDS)
            .inspectTab(Bridge.InspectTabRequest.newBuilder().setTerminal(terminal).build(), connection.authMetadata())
        return TabInfo(
            tab = reply.tab,
            tabName = reply.tabName,
            spaceName = reply.spaceName,
            terminals = reply.terminalsList.map { TabTerminal(it.terminal, it.app, it.status) },
            subAgents = reply.subAgents,
            closesSpace = reply.closesSpace,
        )
    }

    /** 关掉用户确认过的那个标签页；和确认时不一样了抛 FAILED_PRECONDITION（tab_changed）。 */
    override suspend fun closeTab(terminal: String, seen: TabInfo) {
        val connection = connection()
        agentsStub(connection, TAB_DEADLINE_SECONDS).closeTab(
            Bridge.CloseTabRequest.newBuilder()
                .setTerminal(terminal)
                .setTab(seen.tab)
                .addAllTerminals(seen.terminals.map { it.terminal })
                .setClosesSpace(seen.closesSpace)
                .build(),
            connection.authMetadata(),
        )
    }

    private fun agentsStub(connection: BridgeConnection, deadlineSeconds: Long) =
        AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(deadlineSeconds, TimeUnit.SECONDS),
        )

    /** 回答工具权限确认（按 requestId；先答者生效，晚到的抛 ABORTED）。 */
    suspend fun answerPermission(terminal: String, requestId: String, allow: Boolean) {
        val connection = connection()
        unaryStub(connection).answerPrompt(
            Bridge.AnswerPromptRequest.newBuilder()
                .setTerminal(terminal)
                .setRequestId(requestId)
                .setPermission(Bridge.PermissionAnswer.newBuilder().setAllow(allow))
                .build(),
            connection.authMetadata(),
        )
    }

    /** 回答选择题（每题一条：labels 或自由文本；按 requestId，晚到的抛 ABORTED）。 */
    suspend fun answerQuestion(terminal: String, requestId: String, responses: List<QuestionResponse>) {
        val connection = connection()
        val answer = Bridge.QuestionAnswer.newBuilder().addAllResponses(
            responses.map {
                Bridge.QuestionResponse.newBuilder()
                    .setIndex(it.index)
                    .addAllLabels(it.labels)
                    .setText(it.text)
                    .build()
            },
        )
        unaryStub(connection).answerPrompt(
            Bridge.AnswerPromptRequest.newBuilder()
                .setTerminal(terminal)
                .setRequestId(requestId)
                .setQuestion(answer)
                .build(),
            connection.authMetadata(),
        )
    }

    /** 读原始终端屏幕（unary，10s deadline；对非 agent 子终端放开，session-card-v2）。 */
    suspend fun readScreen(terminal: String, lines: Int = 200): String {
        val connection = connection()
        val reply = unaryStub(connection).readScreen(
            Bridge.ReadScreenRequest.newBuilder()
                .setTerminal(terminal)
                .setLines(lines)
                .build(),
            connection.authMetadata(),
        )
        return reply.screen
    }

    /** 命令清单（unary 15s）：服务端按终端 cwd 扫描。以异常冒出，调用方出失败重试态。 */
    suspend fun listCommands(terminal: String): List<Bridge.CommandInfo> {
        val connection = connection()
        val request = Bridge.ListCommandsRequest.newBuilder()
            .setTerminal(terminal)
            .build()
        val stub = CommandsServiceGrpcKt.CommandsServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(HISTORY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        )
        return stub.list(request, connection.authMetadata()).commandsList
    }

    /** 会话信息（unary 15s，session-info 02）：抽屉打开 / 开着时会话有变化才取。以异常冒出，调用方保持已有显示。 */
    suspend fun sessionInfo(terminal: String): SessionInfo {
        val connection = connection()
        val request = Bridge.SessionInfoRequest.newBuilder().setTerminal(terminal).build()
        val stub = ChatServiceGrpcKt.ChatServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(HISTORY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        )
        return ProtoMapping.sessionInfo(stub.sessionInfo(request, connection.authMetadata()))
    }

    /** 弹窗里能换成的模型（unary 15s，model-effort-picker 03）。 */
    suspend fun switchOptions(terminal: String): List<ModelChoice> {
        val connection = connection()
        val request = Bridge.SwitchOptionsRequest.newBuilder().setTerminal(terminal).build()
        return unaryStub(connection, HISTORY_DEADLINE_SECONDS)
            .switchOptions(request, connection.authMetadata())
            .modelsList
            .map { ModelChoice(it.alias, it.model, it.name, it.effortsList, it.savedEffort, it.defaultEffort) }
    }

    /** 换模型（unary）：bridge 确认换成才回，它自己限时 75 秒，这里要比它长。 */
    suspend fun switchModel(terminal: String, alias: String) {
        val connection = connection()
        val request = Bridge.SwitchSettingRequest.newBuilder().setTerminal(terminal).setModel(alias).build()
        unaryStub(connection, SWITCH_DEADLINE_SECONDS).switchSetting(request, connection.authMetadata())
    }

    /** 换 effort（unary）：同上；false = 命令已发出、还没法确认。 */
    suspend fun switchEffort(terminal: String, level: String): Boolean {
        val connection = connection()
        val request = Bridge.SwitchSettingRequest.newBuilder().setTerminal(terminal).setEffort(level).build()
        return unaryStub(connection, SWITCH_DEADLINE_SECONDS).switchSetting(request, connection.authMetadata()).confirmed
    }

    // —— 内部 ——

    private fun connection(): BridgeConnection =
        (link.state.value as? ClientState.Connected)?.connection ?: throw notConnected()

    private fun notConnected() = StatusException(Status.UNAVAILABLE.withDescription("未连接"))

    /** unary stub：快败——显式 deadline（黑洞链路超时出错误，调用方回执占位转 Failed；
     *  spec Further Notes #5 的重连语义分工）。 */
    private fun unaryStub(
        connection: BridgeConnection,
        deadlineSeconds: Long = UNARY_DEADLINE_SECONDS,
    ): ChatServiceGrpcKt.ChatServiceCoroutineStub =
        ChatServiceGrpcKt.ChatServiceCoroutineStub(
            connection.channel,
            CallOptions.DEFAULT.withDeadlineAfter(deadlineSeconds, TimeUnit.SECONDS),
        )

    /** scope 是 VM 的 Main 作用域：会话流在哪个线程上收都切过去喂 store */
    private fun dispatch(event: BridgeEvent) {
        scope.launch { onEvent(event) }
    }
}
