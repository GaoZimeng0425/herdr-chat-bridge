package dev.local.herdrchat.net

import bridge.v1.Bridge
import bridge.v1.appendOrNull
import bridge.v1.liveOrNull
import bridge.v1.promptOrNull
import bridge.v1.resetOrNull
import bridge.v1.resolvedOrNull
import bridge.v1.snapshotOrNull
import bridge.v1.statusOrNull
import bridge.v1.updateOrNull
import bridge.v1.updatedOrNull
import bridge.v1.usageOrNull

/**
 * proto ↔ 渲染模型的唯一换算点（06 票）。纯函数、无 Android 依赖，单测直接钉。
 * 枚举一律转 UI 既有的字符串语义（Grouping/Common 按 "idle"/"working"/… 匹配）：
 * AgentState.UNSPECIFIED → null（无状态，WS 时代同语义）。
 */
object ProtoMapping {

    fun agent(a: Bridge.Agent): Agent = Agent(
        terminal = a.terminal,
        title = a.title,
        where = a.where,
        space = a.space,
        cwd = a.cwd,
        app = a.app,
        state = agentState(a.state),
        stateSince = a.stateSince,
        turn = a.turn.toLong(),
        hasTranscript = a.withTranscript,
        pinned = a.pinned,
        tools = a.tools.toLong(),
        seen = a.seen.toLong(),
        parent = a.parent,
        model = a.model,
        effort = a.effort,
        branch = a.branch,
        contextUsedTokens = a.contextUsedTokens,
        contextWindowTokens = a.contextWindowTokens,
        isAgent = a.isAgent,
    )

    /** 会话信息（session-info 02）：零值原样带过，取不到的项由抽屉行规则丢掉。 */
    fun sessionInfo(r: Bridge.SessionInfoReply): SessionInfo = SessionInfo(
        startedAtMs = r.startedAtMs,
        inputTokens = r.inputTokens,
        cacheReadTokens = r.cacheReadTokens,
        permissionMode = r.permissionMode,
        skills = r.skillsList.toList(),
    )

    fun space(s: Bridge.Space): Space = Space(
        name = s.name,
        terminals = s.terminals.toLong(),
        agents = s.agents.toLong(),
        hottest = agentState(s.hottest),
    )

    fun chatMessage(m: Bridge.ChatMessage): ChatMessage = ChatMessage(
        id = m.id,
        terminal = m.terminal,
        role = if (m.role == Bridge.Role.ROLE_ASSISTANT) "assistant" else "user",
        ts = m.ts,
        parts = m.partsList.mapNotNull(::part),
        // optional：缺省与显式 false 都归 false（00 票）
        queued = m.hasQueued() && m.queued,
    )

    /** 一块；未知形态归 null，调用方跳过不崩（易碎逻辑纪律）。旧消息与新整串的 AI 条目共用。 */
    private fun part(p: Bridge.Part): Part? = when (p.kindCase) {
        Bridge.Part.KindCase.TEXT -> Part.Text(p.text)
        Bridge.Part.KindCase.TOOL -> Part.Tool(
            toolUseId = p.tool.toolUseId,
            name = p.tool.name,
            summary = p.tool.summary,
            result = if (p.tool.hasResult()) ToolResult(p.tool.result.ok, p.tool.result.preview) else null,
            task = taskChange(p.tool),
        )
        Bridge.Part.KindCase.REASONING -> Part.Reasoning(text = p.reasoning.text)
        Bridge.Part.KindCase.IMAGE -> Part.Image(imageRef(p.image))
        else -> null
    }

    private fun imageRef(r: Bridge.ImageRef) = ImageRef(
        rowId = r.rowId,
        block = r.block,
        inner = if (r.hasInner()) r.inner else null,
        mediaType = r.mediaType,
        bytes = r.bytes,
    )

    /**
     * 新消息模型（message-model 02）OpenProjected 流事件。条目照描述换成渲染模型，不做任何会话语义的判断；
     * 种类不认识的条目（对端以后新增的）跳过，种类不认识的事件归 null。
     */
    fun projectedEvent(ev: Bridge.ProjectedEvent, terminal: String): BridgeEvent? = when (ev.kindCase) {
        Bridge.ProjectedEvent.KindCase.LIST -> BridgeEvent.ProjectedList(
            terminal = terminal,
            entries = ev.list.entriesList.mapNotNull { projectedEntry(it, terminal) },
            more = ev.list.more,
            liveBlocks = ev.list.live.blocksList.mapNotNull(::projectedLiveBlock),
            cursor = projectedCursor(ev.list.live.cursor),
        )
        Bridge.ProjectedEvent.KindCase.APPENDED ->
            projectedEntry(ev.appended, terminal)?.let { BridgeEvent.ProjectedAppended(terminal, it) }
        Bridge.ProjectedEvent.KindCase.UPDATED ->
            projectedEntry(ev.updated, terminal)?.let { BridgeEvent.ProjectedUpdated(terminal, it) }
        Bridge.ProjectedEvent.KindCase.LIVE_DELTA ->
            BridgeEvent.ProjectedLiveDelta(terminal, ev.liveDelta.id, ev.liveDelta.text)
        Bridge.ProjectedEvent.KindCase.LIVE_RESET -> BridgeEvent.ProjectedLiveReset(
            terminal = terminal,
            blocks = ev.liveReset.blocksList.mapNotNull(::projectedLiveBlock),
            cursor = projectedCursor(ev.liveReset.cursor),
        )
        Bridge.ProjectedEvent.KindCase.PROMPT -> BridgeEvent.PromptShown(prompt(ev.prompt, terminal))
        Bridge.ProjectedEvent.KindCase.RESOLVED -> BridgeEvent.PromptResolved(terminal, ev.resolved.requestId)
        else -> null
    }

    private fun projectedLiveBlock(b: Bridge.ProjectedLiveBlock): ProjectedLiveBlock? = when (b.kindCase) {
        Bridge.ProjectedLiveBlock.KindCase.TEXT ->
            ProjectedLiveBlock(id = b.id, kind = LiveEvent.BlockKind.TEXT, text = b.text)
        Bridge.ProjectedLiveBlock.KindCase.THINKING ->
            ProjectedLiveBlock(id = b.id, kind = LiveEvent.BlockKind.THINKING, text = b.thinking)
        Bridge.ProjectedLiveBlock.KindCase.TOOL ->
            ProjectedLiveBlock(id = b.id, kind = LiveEvent.BlockKind.TOOL, toolName = b.tool.name, summary = b.tool.summary)
        Bridge.ProjectedLiveBlock.KindCase.USER ->
            ProjectedLiveBlock(id = b.id, kind = LiveEvent.BlockKind.USER_INPUT, text = b.user.text, waiting = b.user.waiting)
        else -> null
    }

    private fun projectedCursor(c: Bridge.ProjectedCursor): ProjectedCursor = ProjectedCursor(
        replying = c.replying,
        anchor = when (c.anchorCase) {
            Bridge.ProjectedCursor.AnchorCase.ENTRY_ID -> ProjectedCursor.Anchor.Entry(c.entryId)
            Bridge.ProjectedCursor.AnchorCase.LIVE_BLOCK_ID -> ProjectedCursor.Anchor.LiveBlock(c.liveBlockId)
            Bridge.ProjectedCursor.AnchorCase.STANDALONE ->
                if (c.standalone) ProjectedCursor.Anchor.Standalone else ProjectedCursor.Anchor.None
            else -> ProjectedCursor.Anchor.None
        },
    )

    private fun projectedEntry(e: Bridge.ProjectedEntry, terminal: String): ChatMessage? = when (e.kindCase) {
        Bridge.ProjectedEntry.KindCase.USER ->
            // 你粘贴的图（message-model 08）画在文字之后
            ChatMessage(
                id = e.id,
                terminal = terminal,
                role = "user",
                ts = e.ts,
                parts = listOf(Part.Text(e.user.text)) + e.user.imagesList.map { Part.Image(imageRef(it)) },
            )
        Bridge.ProjectedEntry.KindCase.ASSISTANT ->
            ChatMessage(id = e.id, terminal = terminal, role = "assistant", ts = e.ts, parts = e.assistant.partsList.mapNotNull(::part))
        Bridge.ProjectedEntry.KindCase.NOTICE -> notice(e.notice)?.let {
            ChatMessage(id = e.id, terminal = terminal, role = "notice", ts = e.ts, notice = it)
        }
        else -> null
    }

    private fun notice(n: Bridge.ProjectedNotice): Notice? = when (n.kind) {
        Bridge.NoticeKind.NOTICE_KIND_COMPACTED -> Notice(Notice.Kind.Compacted)
        Bridge.NoticeKind.NOTICE_KIND_INTERRUPTED -> Notice(Notice.Kind.Interrupted)
        Bridge.NoticeKind.NOTICE_KIND_API_ERROR -> Notice(Notice.Kind.ApiError, n.text)
        else -> null
    }

    fun prompt(p: Bridge.ChatPrompt, terminal: String): Prompt = Prompt(
        terminal = terminal,
        requestId = p.requestId,
        createdAt = p.createdAt,
        content = when (p.contentCase) {
            Bridge.ChatPrompt.ContentCase.PERMISSION -> PromptContent.Permission(
                toolName = p.permission.toolName,
                summary = p.permission.summary,
                description = p.permission.description,
            )
            Bridge.ChatPrompt.ContentCase.QUESTION -> PromptContent.Questions(
                p.question.questionsList.map { q ->
                    Question(
                        question = q.question,
                        header = q.header,
                        options = q.optionsList.map { QuestionOption(it.label, it.description) },
                        multiSelect = q.multiSelect,
                    )
                },
            )
            else -> PromptContent.Unsupported
        },
    )

    /** Watch 流事件；形状不认识的事件返回 null（上层记日志跳过——易碎逻辑跳不崩）。 */
    fun watchEvent(ev: Bridge.AgentEvent): BridgeEvent? = when {
        ev.snapshotOrNull != null -> BridgeEvent.AgentsSnapshot(
            agents = ev.snapshot.agentsList.map(::agent),
            spaces = ev.snapshot.spacesList.map(::space),
        )
        ev.updatedOrNull != null -> BridgeEvent.AgentUpdated(agent(ev.updated))
        ev.hasGone() -> BridgeEvent.AgentGone(ev.gone)
        ev.statusOrNull != null -> BridgeEvent.BridgeStatusChanged(
            BridgeStatus(
                hcConnected = ev.status.hcConnected,
                bridgeVersion = ev.status.bridgeVersion,
                hcVersion = ev.status.hcVersion,
            ),
        )
        ev.usageOrNull != null -> BridgeEvent.AccountUsageChanged(
            AccountUsage(
                windows = ev.usage.windowsList.map { UsageWindow(kind = it.kind, percentUsed = it.percentUsed, resetsAtMs = it.resetsAtMs) },
                measuredAtMs = ev.usage.measuredAtMs,
            ),
        )
        else -> null
    }

    /** 新消息模型（message-model 07）HistoryProjected 回复 → 前插页；种类不认识的条目跳过（同整串）。 */
    fun projectedPage(reply: Bridge.ProjectedHistoryReply, terminal: String) = BridgeEvent.ProjectedPage(
        terminal = terminal,
        entries = reply.entriesList.mapNotNull { projectedEntry(it, terminal) },
        more = reply.more,
    )

    /** History 回复 → 前插页（带更早一页的不透明游标）。 */
    fun historyPage(reply: Bridge.HistoryReply, terminal: String) = BridgeEvent.HistoryPage(
        terminal = terminal,
        messages = reply.messagesList.map(::chatMessage),
        more = reply.more,
        before = reply.before,
    )

    /** Open 流事件。terminal 一律取流上下文——ChatMessage / ChatLive 里自带的那个不读。 */
    fun chatEvent(ev: Bridge.ChatEvent, terminal: String): BridgeEvent? = when {
        ev.snapshotOrNull != null -> BridgeEvent.ChatSnapshot(
            terminal = terminal,
            messages = ev.snapshot.messagesList.map(::chatMessage),
            more = ev.snapshot.more,
            before = ev.snapshot.before,
            modsConnected = ev.snapshot.modsConnected,
        )
        ev.appendOrNull != null -> BridgeEvent.ChatAppended(terminal, chatMessage(ev.append))
        ev.updateOrNull != null -> BridgeEvent.ChatUpdated(terminal, chatMessage(ev.update))
        ev.resetOrNull != null -> BridgeEvent.ChatReset(terminal)
        ev.promptOrNull != null -> BridgeEvent.PromptShown(prompt(ev.prompt, terminal))
        ev.resolvedOrNull != null -> BridgeEvent.PromptResolved(terminal, ev.resolved.requestId)
        ev.liveOrNull != null -> liveEvent(ev.live, terminal)
        else -> null
    }

    /**
     * 实时内容六种各归其位。认不出的归 null：没有种类或种类不认识、块的种类未填或不认识
     * （对端以后新增的分支）、commit 没带正式消息。
     */
    private fun liveEvent(live: Bridge.ChatLive, terminal: String): BridgeEvent? {
        val event = when (live.kindCase) {
            Bridge.ChatLive.KindCase.STARTED -> {
                val kind = blockKind(live.started.kind) ?: return null
                LiveEvent.Started(live.started.blockId, kind, live.started.toolName, live.started.summary)
            }
            Bridge.ChatLive.KindCase.DELTA -> LiveEvent.Delta(live.delta.blockId, live.delta.text)
            Bridge.ChatLive.KindCase.COMMIT ->
                if (live.commit.hasAppend()) {
                    LiveEvent.Commit(live.commit.dropBlockIdsList.toList(), chatMessage(live.commit.append), overwrite = false)
                } else if (live.commit.hasUpdate()) {
                    LiveEvent.Commit(live.commit.dropBlockIdsList.toList(), chatMessage(live.commit.update), overwrite = true)
                } else {
                    return null
                }
            Bridge.ChatLive.KindCase.DROP -> LiveEvent.Drop(live.drop.blockIdsList.toList())
            Bridge.ChatLive.KindCase.TURN_DONE -> LiveEvent.TurnDone
            Bridge.ChatLive.KindCase.MODS_STATE -> LiveEvent.ModsState(live.modsState.connected)
            else -> return null
        }
        return BridgeEvent.ChatLive(terminal, event)
    }

    private fun blockKind(kind: Bridge.LiveBlockKind): LiveEvent.BlockKind? = when (kind) {
        Bridge.LiveBlockKind.LIVE_BLOCK_KIND_TEXT -> LiveEvent.BlockKind.TEXT
        Bridge.LiveBlockKind.LIVE_BLOCK_KIND_THINKING -> LiveEvent.BlockKind.THINKING
        Bridge.LiveBlockKind.LIVE_BLOCK_KIND_TOOL -> LiveEvent.BlockKind.TOOL
        Bridge.LiveBlockKind.LIVE_BLOCK_KIND_USER_INPUT -> LiveEvent.BlockKind.USER_INPUT
        Bridge.LiveBlockKind.LIVE_BLOCK_KIND_UNSPECIFIED, Bridge.LiveBlockKind.UNRECOGNIZED -> null
    }

    /** 任务变更：只有 TaskCreate / TaskUpdate 的调用带；其余（含对端以后新增的分支）归 null。 */
    private fun taskChange(tool: Bridge.ToolCall): TaskChange? = when (tool.taskCase) {
        Bridge.ToolCall.TaskCase.TASK_CREATED -> TaskChange.Created(
            id = tool.taskCreated.id,
            title = tool.taskCreated.title,
            description = tool.taskCreated.description,
        )
        Bridge.ToolCall.TaskCase.TASK_STATUS -> TaskChange.Status(tool.taskStatus.id, tool.taskStatus.status)
        else -> null
    }

    private fun agentState(s: Bridge.AgentState): String? = when (s) {
        Bridge.AgentState.AGENT_STATE_IDLE -> "idle"
        Bridge.AgentState.AGENT_STATE_WORKING -> "working"
        Bridge.AgentState.AGENT_STATE_DONE -> "done"
        Bridge.AgentState.AGENT_STATE_BLOCKED -> "blocked"
        Bridge.AgentState.AGENT_STATE_ERROR -> "error"
        Bridge.AgentState.AGENT_STATE_UNSPECIFIED,
        Bridge.AgentState.UNRECOGNIZED,
        -> null
    }
}

/**
 * History 回游标失效：会话已切换（/clear、/resume、Claude 重启）或文件被重写。
 * 服务端约定 FAILED_PRECONDITION + message 前缀 `cursor_expired`（同码的 `not_an_agent` 不算）；
 * 客户端收到后重新打开会话回到最新一页。
 */
/** 确认已被处理（别的设备或电脑上先答、超时、被打断）：AnswerPrompt 的 ABORTED。 */
fun isPromptResolved(error: Throwable): Boolean =
    error is io.grpc.StatusException && error.status.code == io.grpc.Status.Code.ABORTED

fun isCursorExpired(error: Throwable): Boolean =
    error is io.grpc.StatusException &&
        error.status.code == io.grpc.Status.Code.FAILED_PRECONDITION &&
        error.status.description.orEmpty().startsWith("cursor_expired")
