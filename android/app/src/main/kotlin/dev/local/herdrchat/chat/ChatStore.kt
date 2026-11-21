package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.ChatMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ServerFrame

/** 本地占位气泡的发送状态（protocol.md 客户端契约：发送中 → 已发出 → 回声替换）。 */
enum class SendState { Sending, Sent, Failed }

/** 渲染用消息：服务端消息 sendState=null；本地占位带发送状态。 */
data class UiMessage(
    val id: String,
    val role: String,
    val ts: String,
    val parts: List<Part>,
    val sendState: SendState? = null,
)

/**
 * 客户端状态归约：agent 列表 + 当前打开的会话 + 发送对账。
 * 纯逻辑不碰网络，UI 用 StateFlow 包它，网络层（BridgeClient）只喂 onFrame。
 */
class ChatStore {
    var agents: List<Agent> = emptyList()
        private set
    var spaces: List<dev.local.herdrchat.net.Space> = emptyList()
        private set
    var authed: Boolean = false
        private set
    var openTerminal: String? = null
        private set
    var messages: List<UiMessage> = emptyList()
        private set
    var prompt: ServerFrame.Prompt? = null
        private set

    /** 快照请求进行中（UI 转圈）；chat.messages(rid 匹配) 或失败清除。 */
    var loading: Boolean = false
        private set

    /** 快照没回来（发送失败/错误 ack/超时）——UI 给错误 + 重试入口。 */
    var openFailed: Boolean = false
        private set

    private var openRid = -1L
    private var historyRid = -1L
    private var nextRid = 1L
    private val pendingByRid = mutableMapOf<Long, PendingSend>()

    private class PendingSend(val text: String)

    /** 打开会话：记录 rid 供 ChatMessages(rid) 匹配；返回 rid 供网络层发 chat.open。 */
    fun open(terminal: String, rid: Long = takeRid()): Long {
        openTerminal = terminal
        openRid = rid
        messages = emptyList()
        prompt = null
        loading = true
        openFailed = false
        return rid
    }

    /** 快照没回来（发送失败/超时）：停转圈，UI 出错误 + 重试。 */
    fun markOpenFailed() {
        if (!loading) return
        loading = false
        openFailed = true
    }

    /** 本地占位一条 sending 气泡；返回 rid，等 Ack 对账。 */
    fun send(text: String, rid: Long = takeRid()): Long {
        val terminal = openTerminal ?: return rid
        pendingByRid[rid] = PendingSend(text)
        messages = messages + UiMessage(
            id = "local:$rid",
            role = "user",
            ts = "",
            parts = listOf(Part.Text(text)),
            sendState = SendState.Sending,
        )
        return rid
    }

    /** 失败重发：清掉 failed 占位重新走 send。 */
    fun retry(text: String): Long {
        messages = messages.filterNot { it.sendState == SendState.Failed }
        return send(text)
    }

    fun takeRid(): Long = nextRid++

    /** 请求往更早翻页：返回 (rid, 当前最旧消息 id)，无消息时 null。 */
    fun requestHistory(): Pair<Long, String>? {
        val oldest = messages.firstOrNull()?.id ?: return null
        historyRid = takeRid()
        return historyRid to oldest
    }

    fun onFrame(frame: ServerFrame) {
        when (frame) {
            is ServerFrame.AuthOk -> authed = true
            is ServerFrame.Agents -> agents = frame.agents
            is ServerFrame.Spaces -> spaces = frame.spaces
            is ServerFrame.AgentUpdate -> {
                val idx = agents.indexOfFirst { it.terminal == frame.agent.terminal }
                agents = if (idx >= 0) agents.toMutableList().also { it[idx] = frame.agent } else agents + frame.agent
            }
            is ServerFrame.AgentGone -> agents = agents.filterNot { it.terminal == frame.terminal }
            is ServerFrame.ChatMessages -> when (frame.rid) {
                openRid -> {
                    messages = frame.messages.map { it.toUi() }
                    loading = false
                    openFailed = false
                }
                historyRid -> {
                    val older = frame.messages.map { it.toUi() }
                    val existingIds = messages.map { it.id }.toSet()
                    messages = older.filter { it.id !in existingIds } + messages
                }
            }
            is ServerFrame.ChatAppend -> {
                if (frame.terminal != openTerminal) return
                val pending = pendingByRid.entries.firstOrNull { (_, p) ->
                    frame.message.role == "user" && textOf(frame.message.parts) == p.text
                }
                if (pending != null && frame.message.role == "user") {
                    pendingByRid.remove(pending.key)
                    // 用规范消息替换本地占位（按文本找到那条）
                    messages = messages.map {
                        if (it.sendState != null && textOf(it.parts) == pending.value.text) {
                            it.copy(id = frame.message.id, ts = frame.message.ts, sendState = null)
                        } else {
                            it
                        }
                    }
                } else {
                    messages = messages + frame.message.toUi()
                }
            }
            is ServerFrame.ChatUpdate -> {
                if (frame.terminal != openTerminal) return
                val idx = messages.indexOfFirst { it.id == frame.message.id }
                if (idx >= 0) messages = messages.toMutableList().also { it[idx] = frame.message.toUi() }
            }
            is ServerFrame.ChatReset -> if (frame.terminal == openTerminal) {
                messages = emptyList()
                prompt = null
            }
            is ServerFrame.Prompt -> if (frame.terminal == openTerminal) prompt = frame
            is ServerFrame.Ack -> {
                // chat.open 被服务端拒（no_such_terminal 等）：立即失败，不等超时
                if (frame.rid == openRid && !frame.ok) markOpenFailed()
                val pending = pendingByRid[frame.rid] ?: return
                val state = if (frame.ok) SendState.Sent else SendState.Failed
                messages = messages.map {
                    if (it.id == "local:${frame.rid}") it.copy(sendState = state) else it
                }
            }
        }
    }

    private fun textOf(parts: List<Part>): String =
        parts.filterIsInstance<Part.Text>().joinToString("\n") { it.text }

    private fun ChatMessage.toUi() = UiMessage(id = id, role = role, ts = ts, parts = parts)
}

/** 重连退避：1s 起、翻倍、封顶 30s（protocol.md 客户端契约）。 */
fun backoffMs(attempt: Int): Long = minOf(1000L shl attempt.coerceIn(0, 5), 30_000L)
