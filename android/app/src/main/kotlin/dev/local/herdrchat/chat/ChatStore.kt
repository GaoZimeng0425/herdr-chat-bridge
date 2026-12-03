package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.LiveEvent
import dev.local.herdrchat.net.Notice
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ProjectedCursor
import dev.local.herdrchat.net.ProjectedLiveBlock
import dev.local.herdrchat.net.Prompt

/** 本地占位气泡的发送状态（客户端契约：发送中 → 已发出 → 回声替换）。 */
enum class SendState { Sending, Sent, Failed }

/** 渲染用消息：服务端消息 sendState=null；本地占位带发送状态。 */
data class UiMessage(
    val id: String,
    val role: String,
    val ts: String,
    val parts: List<Part>,
    val sendState: SendState? = null,
    // 排队输入（服务端消息才有意义；「queued && working」→ 气泡排队小标，idle 自然消失）
    val queued: Boolean = false,
    // 提示行（message-model 06）：role = "notice" 的消息才有
    val notice: Notice? = null,
)

/** 进行中的块：还没落盘的内容，挂在列表末尾，不参与按编号的合并（落盘后被正式消息取代）。 */
data class LiveBlock(
    val id: String,
    val kind: LiveEvent.BlockKind,
    // 到目前为止的全文
    val text: String,
    // 工具块（mods-live-channel 06）：真正的工具名与一句话说明；别的块为空
    val toolName: String = "",
    val summary: String = "",
    // 新消息模型（message-model 05）：你说的话的占位是等待中（回复中途说的、在等 Claude 接收）；发送中与旧路为 false
    val waiting: Boolean = false,
)

/**
 * 客户端状态归约：agent 列表 + 当前打开的会话 + 发送占位。
 * 纯逻辑不碰网络，UI 用 StateFlow 包它，网络层（GrpcBridgeClient）只喂
 * [BridgeEvent]（06 票：rid 簿记与 ack 对账删除——unary 调用结果即回执，
 * 由 VM 调 markSendResult；loading/failed/reopen 的 UX 语义原样保留）。
 */
class ChatStore {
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

    /**
     * Mods 是否在为打开的会话上报（mods-live-channel 10）：快照带一次，之后变了才由 mods_state 推。
     * false = 这条会话只有历史（会话页底部提示怎么开启）；null = 快照还没到，不提示。
     */
    var modsConnected: Boolean? = null
        private set

    /** 进行中的块（按开始的先后），接在消息列表末尾；见 [LiveBlock]。 */
    var liveBlocks: List<LiveBlock> = emptyList()
        private set

    /**
     * 回复进行中（mods-live-channel 07，打字光标亮着）：进行中的块一开始就亮、turn_done 灭；落盘取代不灭（一轮里
     * 块与块之间）。快照、reset、换会话、Mods 掉线清掉——快照后紧跟的重放会把它点回来，一轮已结束的重放末尾带
     * turn_done。一轮结束时已显示的半截不随 turn_done 撤（[liveBlocks] 留着），等下一轮开始时 bridge 推 drop。
     */
    var replying: Boolean = false
        private set

    /** 新消息模型（message-model 04）：投影层给出的光标锚定；旧路为 null（由手机自行推断）。 */
    var projectedCursor: ProjectedCursor? = null
        private set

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

    /** 快照请求进行中（UI 转圈）；快照事件或失败清除。 */
    var loading: Boolean = false
        private set

    /** 快照没回来（超时/被拒/断流）——UI 给错误 + 重试入口。 */
    var openFailed: Boolean = false
        private set

    /** 当前会话还有更早的可翻（History）：滑到顶部自动触发翻页。 */
    var moreHistory: Boolean = false
        private set

    /** 正在拉取更早一页历史（防重入 + 顶部悬浮加载轻提示）。 */
    var loadingEarlier: Boolean = false
        private set

    /** 服务端给的更早一页游标（不透明，原样带回）；新消息模型（07）是手机上最上面那条的编号。空 = 没有更早。 */
    private var earlierAnchor: String = ""

    private var localSeq = 0L

    /**
     * 这条会话走新消息模型（message-model 02，设置里的试验开关）：列表只由整串（[BridgeEvent.ProjectedList]）整体替换、
     * 之后照「历史追加一条 / 按编号改一条」（03）改，手机不合并、不去重、不判断语义；本地只在发送请求返回前显示自己刚发的那句。
     */
    var projected = false
        private set

    /** 打开会话：清屏转圈；快照事件（ChatSnapshot，新模型是整串）落地即解除。 */
    fun open(terminal: String, projected: Boolean = false) {
        this.projected = projected
        openTerminal = terminal
        messages = emptyList()
        liveBlocks = emptyList()
        replying = false
        projectedCursor = if (projected) ProjectedCursor() else null
        modsConnected = null
        prompts = emptyList()
        promptError = null
        answeringPromptId = null
        loading = true
        openFailed = false
        moreHistory = false
        loadingEarlier = false
        earlierAnchor = ""
    }

    /** 快照没回来（超时/流错误）：停转圈，UI 出错误 + 重试。 */
    fun markOpenFailed() {
        if (!loading) return
        loading = false
        openFailed = true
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

    /** unary 回执：Sending → Sent（等流上的 canonical 回声替换）/ Failed（UI 出重试）。
     *  同文本占位只动最早一条（文本对账的歧义边界——连发两条相同文本不连坐）。 */
    fun markSendResult(text: String, ok: Boolean) {
        val state = if (ok) SendState.Sent else SendState.Failed
        val idx = messages.indexOfFirst { it.sendState == SendState.Sending && textOf(it.parts) == text }
        if (idx < 0) return
        messages = messages.toMutableList().also {
            // 新消息模型：请求返回即撤——之后由投影层出它（05：「发送中 / 等待中」占位在进行中区域，落盘后换成正式那条），手机不按文字替换
            if (ok && projected) it.removeAt(idx) else it[idx] = it[idx].copy(sendState = state)
        }
    }

    /**
     * 往更早翻页的游标（服务端给的，原样带回 History）；没有更早时 null。
     * 服务端回游标失效（[dev.local.herdrchat.net.isCursorExpired]）时应重新打开会话。
     */
    fun historyCursor(): String? = earlierAnchor.ifEmpty { null }

    /**
     * 发起一轮「加载更早」的闸门：在途或没有游标时返回 null，否则置 [loadingEarlier] 并返回游标。
     * 结束由 [BridgeEvent.HistoryPage] / [endLoadEarlier] 复位。
     */
    fun beginLoadEarlier(): String? {
        if (loadingEarlier || earlierAnchor.isEmpty()) return null
        loadingEarlier = true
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
            is BridgeEvent.ChatSnapshot -> if (event.terminal == openTerminal) {
                messages = event.messages.map { it.toUi() }
                // 在途内容随整体替换一起清：服务端在快照后面紧跟重放（落盘消息 + 每个进行中的块）
                liveBlocks = emptyList()
                replying = false
                projectedCursor = null
                modsConnected = event.modsConnected
                loading = false
                openFailed = false
                moreHistory = event.more
                loadingEarlier = false
                earlierAnchor = event.before
            }
            // 新消息模型：整串整体替换、照画（04 起同时带进行中块全文与光标；07 起前面还有就能往上翻）。新流不带 Mods 状态
            is BridgeEvent.ProjectedList -> if (event.terminal == openTerminal) {
                messages = event.entries.map { it.toUi() }
                liveBlocks = event.liveBlocks.map { it.toLiveBlock() }
                replying = event.cursor.replying
                projectedCursor = event.cursor
                modsConnected = null
                loading = false
                openFailed = false
                moreHistory = event.more
                loadingEarlier = false
                earlierAnchor = projectedAnchorOf(event.more)
            }
            // 新消息模型：历史追加一条（接在末尾，自己刚发还没回执的那句仍留在最底下；同编号已在 = 按改处理）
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
            // 新消息模型：历史按编号改一条（没有这一条就忽略）
            is BridgeEvent.ProjectedUpdated -> if (event.terminal == openTerminal) {
                val idx = messages.indexOfFirst { it.id == event.entry.id }
                if (idx >= 0) messages = messages.toMutableList().also { it[idx] = event.entry.toUi() }
            }
            // 新消息模型（04）：进行中接字——往指定编号的进行中块末尾接文本
            is BridgeEvent.ProjectedLiveDelta -> if (event.terminal == openTerminal) {
                liveBlocks = liveBlocks.map {
                    if (it.id == event.blockId) it.copy(text = it.text + event.text) else it
                }
            }
            // 新消息模型（04）：进行中整段重设——整体替换进行中块与光标
            is BridgeEvent.ProjectedLiveReset -> if (event.terminal == openTerminal) {
                liveBlocks = event.blocks.map { it.toLiveBlock() }
                replying = event.cursor.replying
                projectedCursor = event.cursor
            }
            // 新消息模型（07）：翻回来的一页原样接在最前面（同一份投影切出来的，翻页处不重不错，手机不去重）
            is BridgeEvent.ProjectedPage -> if (event.terminal == openTerminal) {
                messages = event.entries.map { it.toUi() } + messages
                // 空页还说有更早的（不该发生）：停在这里，免得拿同一个编号反复翻同一页
                moreHistory = event.more && event.entries.isNotEmpty()
                loadingEarlier = false
                earlierAnchor = projectedAnchorOf(moreHistory)
            }
            is BridgeEvent.HistoryPage -> if (event.terminal == openTerminal) {
                val older = event.messages.map { it.toUi() }
                val existingIds = messages.map { it.id }.toSet()
                messages = older.filter { it.id !in existingIds } + messages
                moreHistory = event.more
                loadingEarlier = false
                earlierAnchor = event.before
            }
            is BridgeEvent.ChatAppended -> {
                if (event.terminal != openTerminal) return
                val msg = event.message
                // canonical 回声：替换最早一条同文本占位（连发相同文本不批量连坐）。按 saidText 比（去掉首尾空白）：
                // 原样比的话末尾带空格的那句换不掉占位，会出两条
                val said = saidText(msg.parts)
                val idx = messages.indexOfFirst { it.sendState != null && saidText(it.parts) == said }
                messages = if (msg.role == "user" && idx >= 0) {
                    messages.toMutableList().also {
                        it[idx] = it[idx].copy(id = msg.id, ts = msg.ts, sendState = null, queued = msg.queued)
                    }
                } else {
                    messages + msg.toUi()
                }
            }
            is BridgeEvent.ChatUpdated -> {
                if (event.terminal != openTerminal) return
                val idx = messages.indexOfFirst { it.id == event.message.id }
                if (idx >= 0) messages = messages.toMutableList().also { it[idx] = event.message.toUi() }
            }
            // 挂起的确认不随会话切换清：它们由服务端 resolved 撤
            is BridgeEvent.ChatReset -> if (event.terminal == openTerminal) {
                messages = emptyList()
                liveBlocks = emptyList()
                replying = false
                moreHistory = false
                loadingEarlier = false
                earlierAnchor = ""
            }
            is BridgeEvent.PromptShown -> if (event.prompt.terminal == openTerminal) {
                prompts = prompts.filterNot { it.requestId == event.prompt.requestId } + event.prompt
                promptError = null
            }
            is BridgeEvent.PromptResolved -> if (event.terminal == openTerminal) {
                prompts = prompts.filterNot { it.requestId == event.requestId }
                if (answeringPromptId == event.requestId) answeringPromptId = null
            }
            is BridgeEvent.ChatLive -> if (event.terminal == openTerminal) {
                when (val live = event.live) {
                    is LiveEvent.Started -> {
                        liveBlocks = liveBlocks +
                            LiveBlock(live.blockId, live.kind, text = "", toolName = live.toolName, summary = live.summary)
                        replying = true
                    }
                    is LiveEvent.Delta -> liveBlocks = liveBlocks.map {
                        if (it.id == live.blockId) it.copy(text = it.text + live.text) else it
                    }
                    // 先撤块，再按既有规则并入（append / update 各走各的既有归约，不另立合并规则）
                    is LiveEvent.Commit -> {
                        liveBlocks = liveBlocks.filterNot { it.id in live.dropBlockIds }
                        onEvent(
                            if (live.overwrite) {
                                BridgeEvent.ChatUpdated(event.terminal, live.message)
                            } else {
                                BridgeEvent.ChatAppended(event.terminal, live.message)
                            },
                        )
                    }
                    is LiveEvent.Drop -> liveBlocks = liveBlocks.filterNot { it.id in live.blockIds }
                    // 这两个不动消息列表与进行中区域：块由 drop / commit 撤（一轮结束时已显示的半截留到下一轮开始，07 票）
                    LiveEvent.TurnDone -> replying = false
                    is LiveEvent.ModsState -> {
                        modsConnected = live.connected
                        if (!live.connected) replying = false
                    }
                }
            }
        }
    }

    /** 作答前标记正在提交的确认卡并清掉上一次的失败提示。 */
    fun markAnswering(requestId: String) {
        promptError = null
        answeringPromptId = requestId
    }

    /** 作答失败：已被别处处理（alreadyHandled）→ 撤卡并提示；其他失败 → 卡留着，提示可重试。 */
    fun markAnswerFailed(requestId: String, alreadyHandled: Boolean) {
        if (answeringPromptId == requestId) answeringPromptId = null
        if (alreadyHandled) {
            prompts = prompts.filterNot { it.requestId == requestId }
            promptError = "这个确认已在别处处理"
        } else {
            promptError = "作答没送达，请重试"
        }
    }

    /** 新消息模型（07）往前翻的编号 = 手机上最上面那条（前面没有了为空）。本地占位只在最底下，不会是最上面那条。 */
    private fun projectedAnchorOf(more: Boolean): String = if (more) messages.firstOrNull()?.id.orEmpty() else ""

    private fun textOf(parts: List<Part>): String =
        parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }

    private fun ChatMessage.toUi() = UiMessage(id = id, role = role, ts = ts, parts = parts, queued = queued, notice = notice)

    private fun ProjectedLiveBlock.toLiveBlock() =
        LiveBlock(id = id, kind = kind, text = text, toolName = toolName, summary = summary, waiting = waiting)
}

/** 重连退避：1s 起、翻倍、封顶 30s（客户端契约；gRPC 内建重连外的流级重开节奏）。 */
fun backoffMs(attempt: Int): Long = minOf(1000L shl attempt.coerceIn(0, 5), 30_000L)
