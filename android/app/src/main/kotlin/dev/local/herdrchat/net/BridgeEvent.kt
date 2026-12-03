package dev.local.herdrchat.net

/**
 * ChatStore 的输入事件（gRPC 视图）：Watch 流与 Open 流的 proto 事件经
 * ProtoMapping 映射后的形态。对比 WS 时代：rid 簿记与 ack 对账全部消失——
 * unary 调用结果即回执，流事件按 terminal 归属。
 */
sealed interface BridgeEvent {
    /** Watch 全量快照（首条与 hc 重建重推）：agents 与 spaces 一起整表替换。 */
    data class AgentsSnapshot(val agents: List<Agent>, val spaces: List<Space>) : BridgeEvent

    data class AgentUpdated(val agent: Agent) : BridgeEvent

    data class AgentGone(val terminal: String) : BridgeEvent

    /** bridge/hc 连接状态与版本（Watch 第二条，hc 连上/断开各一条）。 */
    data class BridgeStatusChanged(val status: BridgeStatus) : BridgeEvent

    /** 账户用量的最新一份读数（Watch 流，bridge 有读数时第三条起；session-info 03）：整份替换。 */
    data class AccountUsageChanged(val usage: AccountUsage) : BridgeEvent

    /**
     * Open 流首条（及 reset 后同流新快照）：整表替换该终端的消息。
     * [before] = 更早一页的不透明游标（原样带回 History；空 = 没有更早）。
     */
    data class ChatSnapshot(
        val terminal: String,
        val messages: List<ChatMessage>,
        val more: Boolean = false,
        val before: String = "",
        // 打开这一刻 Mods 是否已为这条会话报到；false = 这条会话眼下只有历史、没有实时内容
        val modsConnected: Boolean = false,
    ) : BridgeEvent

    /** History 分页结果：往更早方向的前插页；[before] 同上。 */
    data class HistoryPage(
        val terminal: String,
        val messages: List<ChatMessage>,
        val more: Boolean = false,
        val before: String = "",
    ) : BridgeEvent

    /**
     * 新消息模型（message-model 02 / 04）OpenProjected 流的首条：整串——投影层算好的条目，按 [ChatMessage] 的形状给
     * （id = 条目编号；用户气泡 role="user" 一块正文，AI 条目 role="assistant" 若干块），并附打开这一刻的进行中块
     * （全文）与光标状态。客户端整体替换、照画。[more] = 前面还有更早的条目（翻页 07 票做）。
     */
    data class ProjectedList(
        val terminal: String,
        val entries: List<ChatMessage>,
        val more: Boolean = false,
        val liveBlocks: List<ProjectedLiveBlock> = emptyList(),
        val cursor: ProjectedCursor = ProjectedCursor(),
    ) : BridgeEvent

    /**
     * 新消息模型（message-model 07）翻页结果：整串里紧挨在手机最上面那条之前的几条（旧 → 新），原样接在最前面。
     * [more] = 再往前还有。
     */
    data class ProjectedPage(
        val terminal: String,
        val entries: List<ChatMessage>,
        val more: Boolean,
    ) : BridgeEvent

    /** 新消息模型（message-model 03）：历史追加一条——接在整串末尾（已有同编号的按改处理）。 */
    data class ProjectedAppended(val terminal: String, val entry: ChatMessage) : BridgeEvent

    /** 新消息模型（03）：历史按编号改一条——同编号的那条整条换掉；没有这一条（在打开时的条数之外）就忽略。 */
    data class ProjectedUpdated(val terminal: String, val entry: ChatMessage) : BridgeEvent

    /** 新消息模型（04）：进行中接字——往指定进行中块末尾追加文本（找不到该编号时忽略）。 */
    data class ProjectedLiveDelta(val terminal: String, val blockId: String, val text: String) : BridgeEvent

    /** 新消息模型（04）：进行中整段重设——整体替换进行中块列表与光标。 */
    data class ProjectedLiveReset(
        val terminal: String,
        val blocks: List<ProjectedLiveBlock>,
        val cursor: ProjectedCursor,
    ) : BridgeEvent

    data class ChatAppended(val terminal: String, val message: ChatMessage) : BridgeEvent

    data class ChatUpdated(val terminal: String, val message: ChatMessage) : BridgeEvent

    data class ChatReset(val terminal: String) : BridgeEvent

    data class PromptShown(val prompt: Prompt) : BridgeEvent

    /** 该确认已结束（任一端作答、电脑上答、超时、被打断）：按 requestId 撤卡。 */
    data class PromptResolved(val terminal: String, val requestId: String) : BridgeEvent

    /** 实时内容（进行中的块、落盘取代、这一轮结束……），形状见 [LiveEvent]。 */
    data class ChatLive(val terminal: String, val live: LiveEvent) : BridgeEvent
}

/**
 * 新消息模型（message-model 04）的一块进行中内容：协议映射后的形态，与旧 [LiveEvent] 解耦。
 * 你说的话还没落盘的占位（05）是 [LiveEvent.BlockKind.USER_INPUT]：[waiting] = 等待中（回复中途说的、在等 Claude 接收），
 * 否则发送中。
 */
data class ProjectedLiveBlock(
    val id: String,
    val kind: LiveEvent.BlockKind,
    val text: String = "",
    val toolName: String = "",
    val summary: String = "",
    val waiting: Boolean = false,
)

/**
 * 新消息模型（message-model 04）的打字光标状态：由投影层算好，手机照画、不再自行推断。
 * [replying] 控制思考中 / 进行中工具卡的微光；[anchor] 决定打字光标画在哪（None = 不画）。
 */
data class ProjectedCursor(
    val replying: Boolean = false,
    val anchor: Anchor = Anchor.None,
) {
    sealed interface Anchor {
        data object None : Anchor
        data class Entry(val entryId: String) : Anchor
        data class LiveBlock(val blockId: String) : Anchor
        data object Standalone : Anchor
    }
}
