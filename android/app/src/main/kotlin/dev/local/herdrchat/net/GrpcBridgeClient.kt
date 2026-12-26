package dev.local.herdrchat.net

import android.util.Log
import bridge.v1.AgentsServiceGrpcKt
import bridge.v1.Bridge
import bridge.v1.ChatServiceGrpcKt
import bridge.v1.CommandsServiceGrpcKt
import dev.local.herdrchat.chat.NewSessionRequest
import dev.local.herdrchat.chat.backoffMs
import io.grpc.CallOptions
import io.grpc.Channel
import io.grpc.ManagedChannel
import io.grpc.Metadata
import io.grpc.Status
import io.grpc.StatusException
import io.grpc.okhttp.OkHttpChannelBuilder
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

/** 会话流首事件超时（黑洞链路 15s 内出错误态，替代 WS 时代的手写超时 job）。 */
class OpenTimeoutException(val terminal: String) :
    Exception("打开会话超时（15s 无整串）：$terminal")

/**
 * bridge 的 gRPC 客户端（06 票，替代 OkHttp WS 版 BridgeClient）。
 *
 * channel 卫生（对应「无 socket 并存」验收）：任何时刻只有一条 ManagedChannel——
 * 地址名单 / token 变更时先 shutdown 旧的再建新的；几个地址挨个试换到下一个时也是（multi-network）。
 * 断线重连由 gRPC 内建（指数退避），流式调用配 waitForReady 挂住等恢复，unary 快败快重试（调用方决定）。
 *
 * keepalive 15s + keepAliveWithoutCalls（服务端已放宽 min ping 到 10s，
 * 见 mac 侧 05 票）；收方向 32MiB（长会话整串可超默认 4MB）。
 */
class GrpcBridgeClient(
    private val scope: CoroutineScope,
    private val onEvent: (BridgeEvent) -> Unit,
    private val onState: (BridgeState) -> Unit,
    /** channel 转就绪：上层重开当前会话（原 WS onAuthed 的重开语义）。 */
    private val onReady: () -> Unit = {},
    /** 当前连上的地址（multi-network）：上层把它记成「上次连上的」，下次先试它。 */
    private val onAddressReady: (String) -> Unit = {},
) : SessionActionCalls {
    private companion object {
        const val TAG = "GrpcBridge"
        const val OPEN_FIRST_EVENT_TIMEOUT_MS = 15_000L
        const val UNARY_DEADLINE_SECONDS = 10L
        const val HISTORY_DEADLINE_SECONDS = 15L
        const val CREATE_DEADLINE_SECONDS = 15L // 新建会话：bridge 那边限时 10 秒
        const val TAB_DEADLINE_SECONDS = 25L // 关标签页：bridge 那边查、关、（关的超时了）再查，各限时 5 秒
    }

    /** 可以挨个试的地址（multi-network），排第一的先试；[token] 每个 RPC 上带 */
    @Volatile private var urls: List<String> = emptyList()

    @Volatile private var token: String = ""

    private var channel: ManagedChannel? = null
    private var watchJob: Job? = null
    private var stateJob: Job? = null
    private var wantConnected = false
    private var streamAttempt = 0

    /** 几个地址里现在该连哪个；没在连是 null */
    private var rotation: AddressRotation? = null

    /** 只有一个地址时的样子 */
    fun connect(url: String, token: String) = connect(listOf(url), token)

    /**
     * 连接（同一组地址 + 同一个 token、且还在连着时重复调用为幂等 no-op）。几个地址按给的顺序挨个试
     * （multi-network）：一个地址 [AddressRotation.SWITCH_AFTER_MS] 内没就绪就换下一个，连上的经 [onAddressReady] 报上去。
     * 一个都解析不了直接给断开态。
     */
    fun connect(urls: List<String>, token: String) {
        val usable = urls.filter { parseTarget(it) != null }
        urls.filter { parseTarget(it) == null }.forEach { Log.w(TAG, "地址解析失败: $it") }
        if (usable.isEmpty()) {
            disconnect()
            return
        }
        if (wantConnected && token == this.token && usable.toSet() == this.urls.toSet()) {
            // 同一组地址可能只是排序变了（上次连上的挪到了最前）：在连的那个不动，新排序留给下一次连接用
            this.urls = usable
            return
        }
        this.urls = usable
        this.token = token
        wantConnected = true
        streamAttempt = 0
        rotation = AddressRotation(usable)
        openChannel(if (channel == null) "connect" else "connect 换目标")
    }

    fun disconnect() {
        wantConnected = false
        urls = emptyList()
        token = ""
        rotation = null
        watchJob?.cancel()
        stateJob?.cancel()
        shutdownChannel("disconnect")
        hop { onState(BridgeState.Disconnected) }
    }

    /**
     * 按 [rotation] 当前选的地址起 channel、盯状态、开 Watch。[why] 是拆旧 channel 的理由，写进日志
     * （换了目标 / token，或挨个试换到下一个）。任何时刻只有一条 channel：先拆旧的再建新的。
     */
    private fun openChannel(why: String) {
        val r = rotation ?: return
        val target = parseTarget(r.current) ?: return
        shutdownChannel(why)
        val ch = OkHttpChannelBuilder.forAddress(target.first, target.second)
            .usePlaintext()
            .keepAliveTime(KEEPALIVE_SECONDS, TimeUnit.SECONDS)
            .keepAliveTimeout(10, TimeUnit.SECONDS)
            .keepAliveWithoutCalls(true)
            .maxInboundMessageSize(MAX_INBOUND_BYTES)
            .build()
        channel = ch
        r.markWaiting(nowMs())
        watchState(ch)
        startWatch()
    }

    private fun nowMs(): Long = System.nanoTime() / 1_000_000

    /**
     * 打开会话流（OpenProjected，message-model 02 起）：首条是整串，之后是历史追加 / 按编号改、进行中接字 / 整段重设与确认卡事件。
     * 首事件（整串）15s 内不到抛 [OpenTimeoutException]，调用方转错误态 + 重试入口。真正的 gRPC deadline 不适用于长寿流
     * （15s 会杀健康流），首事件闸门用结构化超时——超时取消级联取消底层 RPC，语义等同 deadline。
     * 流中断（断线/服务端关停）以异常冒出；正常返回只发生在服务端收流。
     */
    suspend fun openProjectedSession(terminal: String, firstEventTimeoutMs: Long = OPEN_FIRST_EVENT_TIMEOUT_MS) {
        val ch = requireChannel()
        val request = Bridge.OpenRequest.newBuilder().setTerminal(terminal).build()
        collectSession(streamStub(ch).openProjected(request, authMetadata()), terminal, firstEventTimeoutMs) {
            ProtoMapping.projectedEvent(it, terminal)
        }
    }

    private suspend fun <T> collectSession(
        flow: kotlinx.coroutines.flow.Flow<T>,
        terminal: String,
        firstEventTimeoutMs: Long,
        map: (T) -> BridgeEvent?,
    ) {
        coroutineScope {
            val first = CompletableDeferred<Unit>()
            val collectJob = launch {
                flow.collect { ev ->
                    first.complete(Unit)
                    map(ev)?.let(::dispatch)
                }
            }
            if (withTimeoutOrNull(firstEventTimeoutMs) { first.await() } == null) {
                throw OpenTimeoutException(terminal) // scope 退出取消 collectJob → RPC 取消
            }
            collectJob.join() // 长寿：流断开/结束才返回（异常由子协程向 scope 传播）
        }
    }

    /** 发一句话（unary，10s deadline）。成功 = hc 收下；之后由投影层在流上出它（占位 → 正式那条）。 */
    suspend fun sendText(terminal: String, text: String) {
        val ch = requireChannel()
        unaryStub(ch).send(
            Bridge.SendRequest.newBuilder().setTerminal(terminal).setText(text).build(),
            authMetadata(),
        )
    }

    /**
     * 往上翻页（message-model 07，unary，15s deadline）：给最上面那条的编号，取整串里它之前的一页
     * （条数由服务端定，默认 50）。
     * 编号对不上（会话已换号）抛 FAILED_PRECONDITION（[isCursorExpired]），调用方重开会话 = 重发整串。
     */
    suspend fun historyProjected(terminal: String, beforeId: String): BridgeEvent.ProjectedPage {
        val ch = requireChannel()
        val reply = unaryStub(ch, HISTORY_DEADLINE_SECONDS).historyProjected(
            Bridge.ProjectedHistoryRequest.newBuilder()
                .setTerminal(terminal).setBeforeId(beforeId)
                .build(),
            authMetadata(),
        )
        return ProtoMapping.projectedPage(reply, terminal)
    }

    /**
     * 按引用取图（message-model 08，unary，deadline 同 [historyProjected]）：图片原始字节。引用失效（会话已换号、那一行还没写进
     * 会话文件等）抛 FAILED_PRECONDITION（message 前缀 image_unavailable），调用方显示失败、可重试。
     */
    suspend fun imageProjected(terminal: String, ref: ImageRef): ByteArray {
        val ch = requireChannel()
        val request = Bridge.ProjectedImageRequest.newBuilder()
            .setTerminal(terminal)
            .setRef(
                Bridge.ImageRef.newBuilder()
                    .setRowId(ref.rowId).setBlock(ref.block).setMediaType(ref.mediaType).setBytes(ref.bytes)
                    .apply { ref.inner?.let { setInner(it) } },
            )
            .build()
        return unaryStub(ch, HISTORY_DEADLINE_SECONDS).imageProjected(request, authMetadata()).data.toByteArray()
    }

    suspend fun interrupt(terminal: String) {
        val ch = requireChannel()
        unaryStub(ch).interrupt(
            Bridge.InterruptRequest.newBuilder().setTerminal(terminal).build(),
            authMetadata(),
        )
    }

    /**
     * 按引用取工具调用详情（tool-detail，unary，deadline 同 history）：给整串里那张工具卡的调用号。拿不到（会话已换号、流已关、
     * 那两行还没写进会话文件）抛 FAILED_PRECONDITION（message 前缀 tool_unavailable），调用方显示失败、可重试。
     */
    suspend fun toolDetailProjected(terminal: String, toolUseId: String): ToolDetail {
        val ch = requireChannel()
        val reply = unaryStub(ch, HISTORY_DEADLINE_SECONDS).toolDetailProjected(
            Bridge.ProjectedToolDetailRequest.newBuilder()
                .setTerminal(terminal)
                .setToolUseId(toolUseId)
                .build(),
            authMetadata(),
        )
        return ProtoMapping.toolDetail(reply)
    }

    /**
     * 设置 / 删除自定义 label（unary，快败；值空串 = 删除该键）。写已读（`herdr.seen`）走这里：
     * 回执只代表 hc 收下，新值经 Watch 流的 updated 推回来，界面以推回的为准。
     */
    override suspend fun setLabel(terminal: String, key: String, value: String) {
        val ch = requireChannel()
        AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
            ch,
            CallOptions.DEFAULT.withDeadlineAfter(UNARY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        ).label(
            Bridge.LabelRequest.newBuilder()
                .setTerminal(terminal)
                .putLabels(key, value)
                .build(),
            authMetadata(),
        )
    }

    /**
     * 新建会话（new-space-and-session 03，unary）：回新会话的终端地址。bridge 那边自己限时 10 秒
     * （要等 Mac 上的 Herdr 窗口程序应答），所以这里的时限比普通请求长。没建成抛 FAILED_PRECONDITION
     * （message 前缀 create_session_failed，原因在后），由 `chat/SessionCreation` 翻成一句给用户看的话。
     */
    suspend fun createSession(request: NewSessionRequest): String {
        val ch = requireChannel()
        val builder = Bridge.CreateSessionRequest.newBuilder().setFirstMessage(request.firstMessage)
        when (request) {
            is NewSessionRequest.InSpace -> builder.setSpace(request.spaceId)
            is NewSessionRequest.NewSpace -> builder.setNewSpace(
                Bridge.NewSpace.newBuilder().setFolder(request.folder).setName(request.name).build(),
            )
        }
        val reply = AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
            ch,
            CallOptions.DEFAULT.withDeadlineAfter(CREATE_DEADLINE_SECONDS, TimeUnit.SECONDS),
        ).createSession(builder.build(), authMetadata())
        return reply.terminal
    }

    /** 关标签页前问一遍里面有什么（unary；Mac 上要起一次子进程）。 */
    override suspend fun inspectTab(terminal: String): TabInfo {
        val reply = agentsStub(TAB_DEADLINE_SECONDS)
            .inspectTab(Bridge.InspectTabRequest.newBuilder().setTerminal(terminal).build(), authMetadata())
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
        agentsStub(TAB_DEADLINE_SECONDS).closeTab(
            Bridge.CloseTabRequest.newBuilder()
                .setTerminal(terminal)
                .setTab(seen.tab)
                .addAllTerminals(seen.terminals.map { it.terminal })
                .setClosesSpace(seen.closesSpace)
                .build(),
            authMetadata(),
        )
    }

    private suspend fun agentsStub(deadlineSeconds: Long) = AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
        requireChannel(),
        CallOptions.DEFAULT.withDeadlineAfter(deadlineSeconds, TimeUnit.SECONDS),
    )

    /** 回答工具权限确认（按 requestId；先答者生效，晚到的抛 ABORTED）。 */
    suspend fun answerPermission(terminal: String, requestId: String, allow: Boolean) {
        val ch = requireChannel()
        unaryStub(ch).answerPrompt(
            Bridge.AnswerPromptRequest.newBuilder()
                .setTerminal(terminal)
                .setRequestId(requestId)
                .setPermission(Bridge.PermissionAnswer.newBuilder().setAllow(allow))
                .build(),
            authMetadata(),
        )
    }

    /** 回答选择题（每题一条：labels 或自由文本；按 requestId，晚到的抛 ABORTED）。 */
    suspend fun answerQuestion(terminal: String, requestId: String, responses: List<QuestionResponse>) {
        val ch = requireChannel()
        val answer = Bridge.QuestionAnswer.newBuilder().addAllResponses(
            responses.map {
                Bridge.QuestionResponse.newBuilder()
                    .setIndex(it.index)
                    .addAllLabels(it.labels)
                    .setText(it.text)
                    .build()
            },
        )
        unaryStub(ch).answerPrompt(
            Bridge.AnswerPromptRequest.newBuilder()
                .setTerminal(terminal)
                .setRequestId(requestId)
                .setQuestion(answer)
                .build(),
            authMetadata(),
        )
    }

    /** 读原始终端屏幕（unary，10s deadline；对非 agent 子终端放开，session-card-v2）。 */
    suspend fun readScreen(terminal: String, lines: Int = 200): String {
        val ch = requireChannel()
        val reply = unaryStub(ch).readScreen(
            Bridge.ReadScreenRequest.newBuilder()
                .setTerminal(terminal)
                .setLines(lines)
                .build(),
            authMetadata(),
        )
        return reply.screen
    }

    /** 命令清单（unary 15s）：服务端按终端 cwd 扫描。以异常冒出，调用方出失败重试态。 */
    suspend fun listCommands(terminal: String): List<Bridge.CommandInfo> {
        val ch = requireChannel()
        val request = Bridge.ListCommandsRequest.newBuilder()
            .setTerminal(terminal)
            .build()
        val stub = CommandsServiceGrpcKt.CommandsServiceCoroutineStub(
            ch,
            CallOptions.DEFAULT.withDeadlineAfter(HISTORY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        )
        return stub.list(request, authMetadata()).commandsList
    }

    /** 会话信息（unary 15s，session-info 02）：抽屉打开 / 开着时会话有变化才取。以异常冒出，调用方保持已有显示。 */
    suspend fun sessionInfo(terminal: String): SessionInfo {
        val ch = requireChannel()
        val request = Bridge.SessionInfoRequest.newBuilder().setTerminal(terminal).build()
        val stub = ChatServiceGrpcKt.ChatServiceCoroutineStub(
            ch,
            CallOptions.DEFAULT.withDeadlineAfter(HISTORY_DEADLINE_SECONDS, TimeUnit.SECONDS),
        )
        return ProtoMapping.sessionInfo(stub.sessionInfo(request, authMetadata()))
    }

    // —— 内部 ——

    private fun requireChannel(): Channel =
        channel ?: throw StatusException(Status.UNAVAILABLE.withDescription("未连接"))

    private fun authMetadata(): Metadata = authMetadataFor(token)

    /** 流式 stub：waitForReady、无 deadline（断线挂住等恢复——长寿流不吃超时）。 */
    private fun streamStub(ch: Channel): ChatServiceGrpcKt.ChatServiceCoroutineStub =
        ChatServiceGrpcKt.ChatServiceCoroutineStub(ch, CallOptions.DEFAULT.withWaitForReady())

    /** unary stub：快败——显式 deadline、不 waitForReady（黑洞链路超时出错误，
     *  调用方回执占位转 Failed；spec Further Notes #5 的重连语义分工）。 */
    private fun unaryStub(
        ch: Channel,
        deadlineSeconds: Long = UNARY_DEADLINE_SECONDS,
    ): ChatServiceGrpcKt.ChatServiceCoroutineStub =
        ChatServiceGrpcKt.ChatServiceCoroutineStub(
            ch,
            CallOptions.DEFAULT.withDeadlineAfter(deadlineSeconds, TimeUnit.SECONDS),
        )

    private fun startWatch() {
        val ch = channel ?: return
        watchJob?.cancel()
        watchJob = scope.launch {
            val stub = AgentsServiceGrpcKt.AgentsServiceCoroutineStub(
                ch,
                CallOptions.DEFAULT.withWaitForReady(),
            )
            while (wantConnected && isActive) {
                try {
                    stub.watch(Bridge.WatchRequest.getDefaultInstance(), authMetadata()).collect { ev ->
                        ProtoMapping.watchEvent(ev)?.let(::dispatch)
                    }
                    // 正常收流（服务端关停）：退避后重开
                    Log.i(TAG, "Watch 流正常结束，退避重开")
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Log.w(TAG, "Watch 流断开: ${e.message}")
                }
                delay(backoffMs(streamAttempt++))
            }
        }
    }

    /** channel 状态 → UI 三态（回调线程不定，统一切主线程）。状态迁移留痕：
     *  keepalive churn / 重连风暴 / channel 并存都从这段日志判。
     *  等状态变化时顺带盯着「该换地址了没有」（multi-network）：等够了还没就绪就换下一个地址重来。 */
    private fun watchState(ch: ManagedChannel) {
        stateJob?.cancel()
        stateJob = scope.launch {
            var last: io.grpc.ConnectivityState? = null
            while (isActive && !ch.isShutdown) {
                val state = ch.getState(false)
                if (state != last) Log.i(TAG, "channel $state")
                val leftReady = last == io.grpc.ConnectivityState.READY &&
                    state != io.grpc.ConnectivityState.READY
                val becameReady = state == io.grpc.ConnectivityState.READY &&
                    last != io.grpc.ConnectivityState.READY
                last = state
                // 就绪了不再计时；掉了重新开始计——这个地址迟迟不回来就换下一个
                if (becameReady) rotation?.onReady()
                if (leftReady) rotation?.markWaiting(nowMs())
                val readyAddress = if (becameReady) rotation?.current else null
                hop {
                    when (state) {
                        io.grpc.ConnectivityState.READY -> {
                            streamAttempt = 0
                            onState(BridgeState.Ready)
                            onReady()
                            readyAddress?.let(onAddressReady)
                        }
                        io.grpc.ConnectivityState.SHUTDOWN -> onState(BridgeState.Disconnected)
                        else -> onState(BridgeState.Connecting)
                    }
                    // 真机踩坑（06 票后）：服务端优雅停机发 GOAWAY 后，已在流的 RPC 停在
                    // 已排空的传输上永远不终止，channel 落进 IDLE 又只被新 RPC 唤醒——
                    // 没人重发 RPC 就永远「连接中」。脱离 READY 即重启 Watch：僵尸 RPC
                    // 的取消同时解除服务端 handler 挂起（旧连接随之排空关闭），新 RPC
                    // 驱动 channel 重连，恢复后 onReady 重开会话。
                    if (leftReady && wantConnected) restartWatch()
                }
                val waitMs = rotation?.msUntilSwitch(nowMs())
                val changed = if (waitMs == null) {
                    awaitStateChange(ch, state)
                    true
                } else {
                    withTimeoutOrNull(waitMs) { awaitStateChange(ch, state) } != null
                }
                if (changed || ch !== channel) continue
                // 等够的这一刻它刚好就绪了（状态变化的通知还没送到）：不算超时，回到循环开头按就绪处理
                if (ch.getState(false) == io.grpc.ConnectivityState.READY) continue
                val stuck = rotation?.current
                val next = rotation?.nextIfTimedOut(nowMs()) ?: continue
                openChannel("连不上 $stuck，换地址 → $next")
                return@launch
            }
        }
    }

    private suspend fun awaitStateChange(ch: ManagedChannel, state: io.grpc.ConnectivityState) {
        suspendCancellableCoroutine { cont ->
            ch.notifyWhenStateChanged(state) {
                if (cont.isActive) cont.resume(Unit)
            }
        }
    }

    private fun restartWatch() {
        Log.i(TAG, "脱离 READY，重启 Watch（清僵尸流 + 驱动重连）")
        startWatch()
    }

    private fun dispatch(event: BridgeEvent) {
        hop { onEvent(event) }
    }

    private inline fun hop(crossinline body: () -> Unit) {
        // scope 是 VM 的 Main 作用域；net 线程的回调统一切过去喂 store/UI
        scope.launch { body() }
    }

    private fun shutdownChannel(why: String) {
        channel?.let {
            Log.i(TAG, "channel shutdown（$why）")
            // shutdownNow 立即拆 TCP：graceful 会让新旧 socket 在收尾窗口内并存，
            // 违反「无 socket 并存」的字面验收；换目标后 VM 会全量重开，无需优雅收尾
            it.shutdownNow()
        }
        channel = null
    }
}
