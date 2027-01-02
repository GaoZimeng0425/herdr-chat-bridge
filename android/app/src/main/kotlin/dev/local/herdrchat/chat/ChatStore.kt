package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveBlockKind
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ProjectedLiveBlock
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.answerFailureText

/** 本地占位气泡的发送状态：发送中（请求返回即撤，之后由投影层出它）/ 失败（UI 出重试）。 */
enum class SendState { Sending, Failed }

/** 渲染用消息：服务端消息 sendState=null；本地占位带发送状态。 */
data class UiMessage(
    val id: String,
    val role: String,
    val ts: String,
    val parts: List<Part>,
    val sendState: SendState? = null,
    // 提示行（message-model 06）：role = "notice" 的消息才有
    val notice: Notice? = null,
)

/** 进行中的块：还没落盘的内容，挂在列表末尾（投影层落盘后用整段重设撤掉、正式那条经历史追加到达）。 */
data class LiveBlock(
    val id: String,
    val kind: LiveBlockKind,
    // 到目前为止的全文
    val text: String,
    // 工具块（mods-live-channel 06）：真正的工具名与一句话说明；别的块为空
    val toolName: String = "",
    val summary: String = "",
    // 你说的话的占位（message-model 05）是等待中（回复中途说的、在等 Claude 接收）；发送中为 false
    val waiting: Boolean = false,
)

/**
 * 客户端状态归约：agent 列表 + 当前打开的会话 + 发送占位。
 * 纯逻辑不碰网络，UI 用 StateFlow 包它，网络层（GrpcBridgeClient）只喂
 * [BridgeEvent]（06 票：rid 簿记与 ack 对账删除——unary 调用结果即回执，
 * 由 VM 调 markSendResult；loading/failed/reopen 的 UX 语义原样保留）。
 *
 * 会话列表只照投影层给的画（message-model 02–09）：整串（[BridgeEvent.ProjectedList]）整体替换
 * （同一条会话重开时，翻出来的更早那些按编号接在它前面），之后照「历史追加一条 /
 * 按编号改一条 / 进行中接字 / 进行中整段重设」改，翻页原样接在最前面；手机不去重、不判断语义，
 * 本地只在发送请求返回前显示自己刚发的那句。
 */
class ChatStore {
    companion object {
        /** 重开同一条会话时要的条数：比第一次打开的 50 条多，离开期间新增不少时正在看的位置也接得上。 */
        const val REOPEN_LIMIT = 200
    }

    var agents: List<Agent> = emptyList()
        private set
    var spaces: List<dev.local.herdrchat.net.Space> = emptyList()
        private set

    /** bridge/hc 连接状态；null = Watch 还没回（未知，不提示 hc 未连接）。 */
    var bridgeStatus: dev.local.herdrchat.net.BridgeStatus? = null
        private set

    /** 账户用量（session-info 03）；null = 这条 Watch 流还没给过读数（不显示小条）。每条新流的快照先清掉：bridge 有读数会紧跟着补发，重启后没有就不该挂着旧的。 */
    var accountUsage: dev.local.herdrchat.net.AccountUsage? = null
        private set

    var openTerminal: String? = null
        private set
    var messages: List<UiMessage> = emptyList()
        private set

    /** 当前会话挂起的确认（按到达先后）；会话页 blocked 以此为准，而不是 agent.state。 */
    var prompts: List<Prompt> = emptyList()
        private set

    /** 进行中的块（按开始的先后），接在消息列表末尾；见 [LiveBlock]。 */
    var liveBlocks: List<LiveBlock> = emptyList()
        private set

    /** 打字光标（message-model 04）：投影层给出的是否在回复与锚定，手机照画、不自行推断；整串与整段重设带来。 */
    var projectedCursor: ProjectedCursor = ProjectedCursor()
        private set

    /** 回复进行中（打字光标亮着、思考中 / 进行中工具卡带微光）：照 [projectedCursor]。 */
    val replying: Boolean get() = projectedCursor.replying

    /** 卡片上显示的那一条：最新到达的（较早的多半是电脑上已答、tool_result 还没落盘的）。 */
    val prompt: Prompt? get() = prompts.lastOrNull()

    /** 上一次作答失败的提示（下一次作答或换会话时清掉）。 */
    var promptError: String? = null
        private set

    /** 正在提交作答的确认卡 requestId（防弱网连点；撤卡、失败或换会话时清掉）。 */
    var answeringPromptId: String? = null
        private set

    /** 当前展示的确认卡是否正处于提交中。 */
    val promptAnswering: Boolean get() = prompt != null && prompt?.requestId == answeringPromptId

    /** 打开会话进行中（UI 转圈）；整串到达或失败清除。 */
    var loading: Boolean = false
        private set

    /** 整串没回来（超时/被拒/断流）——UI 给错误 + 重试入口。 */
    var openFailed: Boolean = false
        private set

    /** 打开失败的原因（给用户看的一句）；null = 没失败或说不出来。 */
    var openError: String? = null
        private set

    /** 当前会话的内容有没有人提供（agent-adapters 01，整串带来）：null = 缺省（这种 agent 没有适配器）；见 [unadaptedAgent]。 */
    var adapterState: String? = null
        private set

    /** 当前会话还有更早的可翻（HistoryProjected）：滑到顶部自动触发翻页。 */
    var moreHistory: Boolean = false
        private set

    /** 正在拉取更早一页历史（防重入 + 顶部悬浮加载轻提示）。 */
    var loadingEarlier: Boolean = false
        private set

    /** 每发起一次往更早翻就加一：一页快到界面没赶上看见 [loadingEarlier] 时，顶部的提示靠它认出翻过。 */
    var historyLoads: Int = 0
        private set

    /** 还没载入的那些里你说过的每一句，旧 → 新：指示条把它们排在已载入的前面，点了再补到那句。 */
    var earlierSaid: List<BridgeEvent.SaidMark> = emptyList()
        private set

    /** 往前翻的编号（message-model 07）= 手机上最上面那条的编号。空 = 没有更早。 */
    private var earlierAnchor: String = ""

    /** 重开同一条会话、新整串还没回来：画面是上一次的，留着看（锁屏回来、断线重连）。 */
    var refreshing: Boolean = false
        private set

    /** 重开没成：画面仍是上一次的（[refreshing] 不变），UI 给轻提示 + 重试，不换成整页失败。 */
    var refreshFailed: Boolean = false
        private set

    /** 每收到一份整串加一：列表据此认出「这次变化来自重开」，不当成新长出来的内容去跟。 */
    var listVersion: Int = 0
        private set

    /** 重开后内容全换了（/clear、离开太久）时加一：旧的滚动位置没有意义了，列表重新落到末尾。 */
    var listGeneration: Int = 0
        private set

    /** 最近那份整串是从列表点进来要的（不是锁屏回来、断线重连）：没滚过就重新落到最新一条。 */
    var listFromEntry: Boolean = false
        private set

    private var entering = false

    /** 这条会话的整串到过：之后重开才有画面可留。 */
    private var listArrived = false

    /** 重开前，最上面那条之前还有没有更早的（新整串接在旧画面后面时沿用）。 */
    private var hadEarlier = false

    private var localSeq = 0L

    /**
     * 打开会话，整串（[BridgeEvent.ProjectedList]）落地即解除等待。
     * 换会话：清屏转圈。同一条会话重开：画面留着，只停掉往上翻（新流开好之前 bridge 认不出编号）。
     * [entering] = 用户点进来的；整串回来前又因重连再开一次，仍算点进来的那次。
     */
    fun open(terminal: String, entering: Boolean = false) {
        val keepContent = terminal == openTerminal && listArrived
        this.entering = entering || (keepContent && refreshing && this.entering)
        if (keepContent) {
            if (!refreshing) hadEarlier = moreHistory
        } else {
            clearContent()
        }
        openTerminal = terminal
        promptError = null
        loading = !keepContent
        refreshing = keepContent
        refreshFailed = false
        openFailed = false
        openError = null
        moreHistory = false
        loadingEarlier = false
        earlierAnchor = ""
    }

    private fun clearContent() {
        messages = emptyList()
        liveBlocks = emptyList()
        projectedCursor = ProjectedCursor()
        prompts = emptyList()
        answeringPromptId = null
        adapterState = null
        earlierSaid = emptyList()
        listArrived = false
        hadEarlier = false
    }

    /** 这条会话被关掉了：不再算开着。 */
    fun close() {
        open("")
        openTerminal = null
        loading = false
    }

    /** 整串没回来（超时/流错误）：停转圈，UI 出错误 + 重试；手上有上一次的画面就留着，只标没更新成。 */
    fun markOpenFailed(reason: String? = null) {
        if (!loading && !refreshing) return
        openError = reason
        if (refreshing) {
            refreshFailed = true
            return
        }
        loading = false
        openFailed = true
    }

    /** 收下一份整串，见 [BridgeEvent.ProjectedList]。 */
    private fun takeList(event: BridgeEvent.ProjectedList) {
        val (pending, known) = messages.partition { it.sendState != null }
        val all = event.entries.map { it.toUi() }
        // 重开要的条数比第一次多（离开期间新增的要接得上）：比手上更早的不画，留给往上翻
        val extra = if (refreshing) all.indexOfFirst { it.id == known.firstOrNull()?.id }.coerceAtLeast(0) else 0
        val entries = all.drop(extra)
        // 重开只给最后一段：翻出来的更早那些按编号接在前面，正在看的那条才不会没了。
        // 接不上（会话换了、离开期间新增超过 [REOPEN_LIMIT] 条）或这份已经是全部，就照新的整体替换
        val joint = if (refreshing && event.more) known.indexOfFirst { it.id == entries.firstOrNull()?.id } else -1
        val kept = if (joint > 0) known.take(joint) else emptyList()
        if (refreshing) {
            val knownIds = known.mapTo(HashSet()) { it.id }
            if (known.isNotEmpty() && entries.none { it.id in knownIds }) listGeneration += 1
            // 离开期间可能已在别处答掉：以新流紧接着补推的为准
            prompts = emptyList()
        }
        messages = kept + entries + pending
        val dropped = all.take(extra).filter { it.role == "user" }.map { BridgeEvent.SaidMark(it.id, saidText(it.parts)) }
        earlierSaid = (event.earlierSaid + dropped).notLoaded()
        liveBlocks = event.liveBlocks.map { it.toLiveBlock() }
        projectedCursor = event.cursor
        adapterState = event.adapterState
        moreHistory = if (kept.isEmpty()) event.more || extra > 0 else hadEarlier
        earlierAnchor = projectedAnchorOf(moreHistory)
        loading = false
        refreshing = false
        refreshFailed = false
        openFailed = false
        openError = null
        loadingEarlier = false
        listArrived = true
        listVersion += 1
        listFromEntry = entering
        entering = false
    }

    /** 本地占位一条 sending 气泡；unary 回执经 [markSendResult] 落状态。 */
    fun send(text: String) {
        val terminal = openTerminal ?: return
        localSeq += 1
        messages = messages + UiMessage(
            id = "local:$localSeq",
            role = "user",
            ts = "",
            parts = listOf(Part.Text(text)),
            sendState = SendState.Sending,
        )
    }

    /** 失败重发：清掉 failed 占位重新走 send。 */
    fun retry(text: String) {
        messages = messages.filterNot { it.sendState == SendState.Failed }
        send(text)
    }

    /**
     * unary 回执：成功即撤本地那句——之后由投影层出它（05：「发送中 / 等待中」占位在进行中区域，落盘后换成正式那条），
     * 手机不按文字替换；失败标 Failed（UI 出重试）。同文本占位只动最早一条（连发两条相同文本不连坐）。
     */
    fun markSendResult(text: String, ok: Boolean) {
        val idx = messages.indexOfFirst { it.sendState == SendState.Sending && textOf(it.parts) == text }
        if (idx < 0) return
        messages = if (ok) {
            messages.filterIndexed { i, _ -> i != idx }
        } else {
            messages.mapIndexed { i, m -> if (i == idx) m.copy(sendState = SendState.Failed) else m }
        }
    }

    /**
     * 往前翻的编号（带给 HistoryProjected）；没有更早时 null。
     * 服务端回编号对不上（[dev.local.herdrchat.net.isCursorExpired]）时应重新打开会话。
     */
    fun historyCursor(): String? = earlierAnchor.ifEmpty { null }

    /**
     * 发起一轮「加载更早」的闸门：在途或没有游标时返回 null，否则置 [loadingEarlier] 并返回游标。
     * 结束由 [BridgeEvent.ProjectedPage] / [endLoadEarlier] 复位。
     */
    fun beginLoadEarlier(): String? {
        if (loadingEarlier || earlierAnchor.isEmpty()) return null
        loadingEarlier = true
        historyLoads += 1
        return earlierAnchor
    }

    /** 加载更早请求失败或被中止时复位在途状态（游标不变，允许再次尝试）。 */
    fun endLoadEarlier() {
        loadingEarlier = false
    }

    fun onEvent(event: BridgeEvent) {
        when (event) {
            is BridgeEvent.AgentsSnapshot -> {
                agents = event.agents
                spaces = event.spaces
                accountUsage = null
            }
            is BridgeEvent.AgentUpdated -> {
                val idx = agents.indexOfFirst { it.terminal == event.agent.terminal }
                agents = if (idx >= 0) agents.toMutableList().also { it[idx] = event.agent } else agents + event.agent
            }
            is BridgeEvent.AgentGone -> agents = agents.filterNot { it.terminal == event.terminal }
            is BridgeEvent.BridgeStatusChanged -> bridgeStatus = event.status
            is BridgeEvent.AccountUsageChanged -> accountUsage = event.usage
            // 整串整体替换、照画（04 起同时带进行中块全文与光标；07 起前面还有就能往上翻）
            is BridgeEvent.ProjectedList -> if (event.terminal == openTerminal) takeList(event)
            // 历史追加一条（接在末尾，自己刚发还没回执的那句仍留在最底下；同编号已在 = 按改处理）
            is BridgeEvent.ProjectedAppended -> if (event.terminal == openTerminal) {
                val entry = event.entry.toUi()
                val idx = messages.indexOfFirst { it.id == entry.id }
                messages = if (idx >= 0) {
                    messages.toMutableList().also { it[idx] = entry }
                } else {
                    val pending = messages.takeLastWhile { it.sendState != null }
                    messages.dropLast(pending.size) + entry + pending
                }
            }
            // 历史按编号改一条（没有这一条就忽略）
            is BridgeEvent.ProjectedUpdated -> if (event.terminal == openTerminal) {
                val idx = messages.indexOfFirst { it.id == event.entry.id }
                if (idx >= 0) messages = messages.toMutableList().also { it[idx] = event.entry.toUi() }
            }
            // 进行中接字（04）：往指定编号的进行中块末尾接文本
            is BridgeEvent.ProjectedLiveDelta -> if (event.terminal == openTerminal) {
                liveBlocks = liveBlocks.map {
                    if (it.id == event.blockId) it.copy(text = it.text + event.text) else it
                }
            }
            // 进行中整段重设（04）：整体替换进行中块与光标
            is BridgeEvent.ProjectedLiveReset -> if (event.terminal == openTerminal) {
                liveBlocks = event.blocks.map { it.toLiveBlock() }
                projectedCursor = event.cursor
            }
            // 翻回来的一页原样接在最前面（07：同一份投影切出来的，翻页处不重不错，手机不去重）
            is BridgeEvent.ProjectedPage -> if (event.terminal == openTerminal) {
                messages = event.entries.map { it.toUi() } + messages
                earlierSaid = earlierSaid.notLoaded()
                // 空页还说有更早的（不该发生）：停在这里，免得拿同一个编号反复翻同一页
                moreHistory = event.more && event.entries.isNotEmpty()
                loadingEarlier = false
                earlierAnchor = projectedAnchorOf(moreHistory)
            }
            // 挂起的确认不随会话切换清：它们由服务端 resolved 撤
            is BridgeEvent.PromptShown -> if (event.prompt.terminal == openTerminal) {
                // 新卡才清上一次的作答失败提示。同一张卡重推（omp 的提问答不了了，服务端把它换成「去 Mac」的）不清：
                // 那句失败原因正是这时候要给人看的
                if (prompts.none { it.requestId == event.prompt.requestId }) promptError = null
                prompts = prompts.filterNot { it.requestId == event.prompt.requestId } + event.prompt
            }
            is BridgeEvent.PromptResolved -> if (event.terminal == openTerminal) {
                prompts = prompts.filterNot { it.requestId == event.requestId }
                if (answeringPromptId == event.requestId) answeringPromptId = null
            }
        }
    }

    /** 作答前标记正在提交的确认卡并清掉上一次的失败提示。 */
    fun markAnswering(requestId: String) {
        promptError = null
        answeringPromptId = requestId
    }

    /** 作答失败：已被别处处理（alreadyHandled）→ 撤卡、不算失败（由调用方说一声）；其他失败 → 卡留着，提示服务端给的原因（没给 = 可重试）。 */
    fun markAnswerFailed(requestId: String, alreadyHandled: Boolean, error: Throwable? = null) {
        if (answeringPromptId == requestId) answeringPromptId = null
        if (alreadyHandled) {
            prompts = prompts.filterNot { it.requestId == requestId }
            promptError = null
        } else {
            promptError = answerFailureText(error)
        }
    }

    /** 往前翻的编号（07）= 手机上最上面那条（前面没有了为空）。本地占位只在最底下，不会是最上面那条。 */
    private fun projectedAnchorOf(more: Boolean): String = if (more) messages.firstOrNull()?.id.orEmpty() else ""

    private fun List<BridgeEvent.SaidMark>.notLoaded(): List<BridgeEvent.SaidMark> {
        val loaded = messages.mapTo(HashSet()) { it.id }
        return filterNot { it.id in loaded }
    }

    private fun textOf(parts: List<Part>): String =
        parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }

    private fun ChatMessage.toUi() = UiMessage(id = id, role = role, ts = ts, parts = parts, notice = notice)

    private fun ProjectedLiveBlock.toLiveBlock() =
        LiveBlock(id = id, kind = kind, text = text, toolName = toolName, summary = summary, waiting = waiting)
}

/** 重连退避：1s 起、翻倍、封顶 30s（客户端契约；gRPC 内建重连外的流级重开节奏）。 */
fun backoffMs(attempt: Int): Long = minOf(1000L shl attempt.coerceIn(0, 5), 30_000L)
