package dev.local.herdrchat.ui

import android.content.Context
import androidx.datastore.preferences.core.edit
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.local.herdrchat.bridgePrefs
import dev.local.herdrchat.bridgeTokenKey
import dev.local.herdrchat.bridgeUrlKey
import dev.local.herdrchat.chat.ChatStore
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeClient
import dev.local.herdrchat.net.ClientFrame
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ServerFrame
import dev.local.herdrchat.widget.WidgetState
import dev.local.herdrchat.widget.WidgetRenderer
import dev.local.herdrchat.widget.writeWidgetState
import dev.local.herdrchat.widget.widgetRows
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** UI 快照：ChatStore 的不可变投影，Compose 直接订阅。 */
data class Snapshot(
    val connState: BridgeClient.State = BridgeClient.State.Disconnected,
    val agents: List<Agent> = emptyList(),
    val spaces: List<dev.local.herdrchat.net.Space> = emptyList(),
    val openTerminal: String? = null,
    val messages: List<UiMessage> = emptyList(),
    val prompt: ServerFrame.Prompt? = null,
    val loading: Boolean = false,
    val openFailed: Boolean = false,
    val url: String = "",
    val token: String = "",
)

class AppViewModel(private val context: Context) : ViewModel() {
    private companion object {
        /** chat.open 快照超时（实测断流后回包可黑洞 20s+；超时给错误 + 重试，晚到的快照仍会被采纳） */
        const val OPEN_TIMEOUT_MS = 15_000L

        /** widget 落盘节流：widget 不是实时 UI，1 档/秒足够 */
        const val WIDGET_WRITE_INTERVAL_MS = 1_000L
    }

    private var lastWidgetWriteAt = 0L
    private var widgetTailWrite: Job? = null

    private val store = ChatStore()
    private var connState = BridgeClient.State.Disconnected
    private var openTimeoutJob: Job? = null
    private val client = BridgeClient(
        viewModelScope,
        onFrame = { frame ->
            store.onFrame(frame)
            publish()
        },
        onConnState = { state ->
            connState = state
            publish()
        },
        onAuthed = {
            // 重连成功：用新 rid 重开当前会话（快照回来前 UI 转圈）
            viewModelScope.launch { store.openTerminal?.let(::openChat) }
        },
    )

    private val _snapshot = MutableStateFlow(Snapshot())
    val snapshot: StateFlow<Snapshot> = _snapshot

    /** widget deep link 的待开会话：MainActivity 收 intent 填，RootNav 配置就绪后消费。 */
    val pendingTerminal = MutableStateFlow<String?>(null)

    init {
        viewModelScope.launch {
            context.bridgePrefs.data.collect { prefs ->
                val url = prefs[bridgeUrlKey].orEmpty()
                val token = prefs[bridgeTokenKey].orEmpty()
                val connected = url.isNotBlank() && token.isNotBlank()
                if (connected && connState == BridgeClient.State.Disconnected) {
                    client.connect(url, token)
                }
                publish(url = url, token = token)
            }
        }
    }

    fun connect(url: String, token: String) {
        viewModelScope.launch {
            context.bridgePrefs.edit {
                it[bridgeUrlKey] = url.trim()
                it[bridgeTokenKey] = token.trim()
            }
        }
        client.connect(url.trim(), token.trim())
    }

    fun disconnect() = client.disconnect()

    fun openChat(terminal: String) {
        val rid = store.open(terminal)
        openTimeoutJob?.cancel()
        if (!client.send(ClientFrame.ChatOpen(rid = rid, terminal = terminal))) {
            store.markOpenFailed() // 没有活动连接：立即给错误态而不是无声空白
        } else {
            openTimeoutJob = viewModelScope.launch {
                delay(OPEN_TIMEOUT_MS)
                store.markOpenFailed() // 快照已到则内部无操作；晚到的快照仍会清掉失败态
                publish()
            }
        }
        publish()
    }

    /** 加载失败后的「重试」：重新打开当前会话。 */
    fun reopenChat() {
        store.openTerminal?.let(::openChat)
    }

    fun sendText(text: String) {
        val terminal = store.openTerminal ?: return
        val rid = store.send(text)
        sendOrFakeFail(ClientFrame.ChatSend(rid = rid, terminal = terminal, text = text), rid)
    }

    fun retrySend() {
        val failed = store.messages.lastOrNull { it.sendState == SendState.Failed } ?: return
        val text = (failed.parts.firstOrNull() as? Part.Text)?.text ?: return
        val terminal = store.openTerminal ?: return
        val rid = store.retry(text)
        sendOrFakeFail(ClientFrame.ChatSend(rid = rid, terminal = terminal, text = text), rid)
    }

    /** 往更早翻一页（chat.history）。 */
    fun loadEarlier() {
        val terminal = store.openTerminal ?: return
        val (rid, before) = store.requestHistory() ?: return
        client.send(ClientFrame.ChatHistory(rid = rid, terminal = terminal, before = before, limit = 30))
    }

    /** 看板分类：index 传 null = 清除（labels 空串即 hc 的删除语义）。 */
    fun setIndex(terminal: String, index: String?) {
        client.send(ClientFrame.AgentLabel(rid = store.takeRid(), terminal = terminal, labels = mapOf("index" to (index ?: ""))))
    }

    fun answerPrompt(keys: List<String>) {
        val terminal = store.openTerminal ?: return
        client.send(ClientFrame.PromptAnswer(rid = store.takeRid(), terminal = terminal, keys = keys))
    }

    fun interrupt() {
        val terminal = store.openTerminal ?: return
        client.send(ClientFrame.AgentInterrupt(rid = store.takeRid(), terminal = terminal))
    }

    private fun sendOrFakeFail(frame: ClientFrame, rid: Long) {
        if (!client.send(frame)) store.onFrame(ServerFrame.Ack(rid = rid, ok = false))
        publish()
    }

    private fun publish(url: String? = null, token: String? = null) {
        _snapshot.value = Snapshot(
            connState = connState,
            agents = store.agents,
            spaces = store.spaces,
            openTerminal = store.openTerminal,
            messages = store.messages,
            prompt = store.prompt,
            loading = store.loading,
            openFailed = store.openFailed,
            url = url ?: _snapshot.value.url,
            token = token ?: _snapshot.value.token,
        )
        maybeWriteWidget()
    }

    /** widget 快照落盘（通路 1）：节流 + 尾帧补写（窗口内最后一帧不丢，如 blocked 刚落定）。 */
    private fun maybeWriteWidget() {
        val now = System.currentTimeMillis()
        val since = now - lastWidgetWriteAt
        if (since >= WIDGET_WRITE_INTERVAL_MS) {
            lastWidgetWriteAt = now
            writeWidgetSnapshot()
        } else {
            widgetTailWrite?.cancel()
            widgetTailWrite = viewModelScope.launch {
                delay(WIDGET_WRITE_INTERVAL_MS - since)
                lastWidgetWriteAt = System.currentTimeMillis()
                writeWidgetSnapshot()
            }
        }
    }

    private fun writeWidgetSnapshot() {
        // 对齐 Worker 失败路径的语义：连不上且本地无 agent 时，不把最后已知好数据冲掉
        if (connState != BridgeClient.State.Authed && store.agents.isEmpty()) return
        val state = WidgetState(
            online = connState == BridgeClient.State.Authed,
            snapshotAt = System.currentTimeMillis(),
            rows = widgetRows(store.agents),
        )
        viewModelScope.launch(Dispatchers.IO) {
            context.writeWidgetState(state)
            WidgetRenderer.push(context) // app 存活期 WS 推送秒级刷 widget（真机返修）
        }
    }
}
