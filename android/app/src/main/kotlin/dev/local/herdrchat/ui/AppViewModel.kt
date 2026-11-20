package dev.local.herdrchat.ui

import android.content.Context
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import dev.local.herdrchat.chat.ChatStore
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeClient
import dev.local.herdrchat.net.ClientFrame
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ServerFrame
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

private val Context.prefs by preferencesDataStore("bridge")

/** UI 快照：ChatStore 的不可变投影，Compose 直接订阅。 */
data class Snapshot(
    val connState: BridgeClient.State = BridgeClient.State.Disconnected,
    val agents: List<Agent> = emptyList(),
    val openTerminal: String? = null,
    val messages: List<UiMessage> = emptyList(),
    val prompt: ServerFrame.Prompt? = null,
    val url: String = "",
    val token: String = "",
)

class AppViewModel(private val context: Context) : ViewModel() {
    private val store = ChatStore()
    private var connState = BridgeClient.State.Disconnected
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
    )

    private val _snapshot = MutableStateFlow(Snapshot())
    val snapshot: StateFlow<Snapshot> = _snapshot

    init {
        viewModelScope.launch {
            context.prefs.data.collect { prefs ->
                val url = prefs[stringPreferencesKey("url")].orEmpty()
                val token = prefs[stringPreferencesKey("token")].orEmpty()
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
            context.prefs.edit {
                it[stringPreferencesKey("url")] = url.trim()
                it[stringPreferencesKey("token")] = token.trim()
            }
        }
        client.connect(url.trim(), token.trim())
    }

    fun disconnect() = client.disconnect()

    fun openChat(terminal: String) {
        val rid = store.open(terminal)
        client.rememberTerminal(terminal)
        client.send(ClientFrame.ChatOpen(rid = rid, terminal = terminal))
        publish()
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
            openTerminal = store.openTerminal,
            messages = store.messages,
            prompt = store.prompt,
            url = url ?: _snapshot.value.url,
            token = token ?: _snapshot.value.token,
        )
    }
}
