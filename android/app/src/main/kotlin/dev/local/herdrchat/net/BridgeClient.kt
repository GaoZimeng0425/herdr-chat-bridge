package dev.local.herdrchat.net

import dev.local.herdrchat.chat.backoffMs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/**
 * bridge 的 WS 客户端（OkHttp）。
 * 重连序列固定（protocol.md 客户端契约）：连接 → auth → auth.ok 后 agents.list →
 * 对上次打开的会话 chat.open；断线按 backoffMs 退避重连。
 * 帧回调统一切到 scope 指定的线程（主线程），喂给 ChatStore.onFrame。
 */
class BridgeClient(
    private val scope: CoroutineScope,
    private val onFrame: (ServerFrame) -> Unit,
    private val onConnState: (State) -> Unit = {},
) {
    enum class State { Disconnected, Connecting, Authed }

    private companion object {
        const val TAG = "BridgeClient"
    }

    private val json = Json { ignoreUnknownKeys = true }
    private val http = OkHttpClient()
    private var ws: WebSocket? = null
    private var reconnectJob: Job? = null
    private var attempt = 0
    private var wantConnected = false
    private var lastTerminal: String? = null

    @Volatile var url: String = ""
    @Volatile var token: String = ""

    fun connect(url: String, token: String) {
        this.url = url
        this.token = token
        wantConnected = true
        attempt = 0
        reconnectJob?.cancel()
        open()
    }

    fun disconnect() {
        wantConnected = false
        reconnectJob?.cancel()
        ws?.close(1000, "bye")
        ws = null
        onConnState(State.Disconnected)
    }

    /** 重连后恢复会话用。 */
    fun rememberTerminal(terminal: String?) {
        lastTerminal = terminal
    }

    fun send(frame: ClientFrame): Boolean =
        ws?.send(json.encodeToString<ClientFrame>(frame)) ?: false

    private fun open() {
        android.util.Log.i(TAG, "open() url=$url")
        onConnState(State.Connecting)
        val request = Request.Builder().url(url).build()
        ws = http.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                android.util.Log.i(TAG, "onOpen，发 auth")
                webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.Auth(token = token, client = "android/0.1.0")))
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                android.util.Log.i(TAG, "onMessage ${text.take(80)}")
                val frame = runCatching { json.decodeFromString<ServerFrame>(text) }
                    .getOrElse { return } // 未知帧：忽略，不崩
                if (frame is ServerFrame.AuthOk) attempt = 0
                scope.launch { onFrame(frame) }
                if (frame is ServerFrame.AuthOk) {
                    scope.launch { onConnState(State.Authed) }
                    webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.AgentsList(rid = 1)))
                    lastTerminal?.let { t ->
                        webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.ChatOpen(rid = 2, terminal = t)))
                    }
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                android.util.Log.w(TAG, "onFailure: $t resp=${response?.code}")
                scheduleReconnect()
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                android.util.Log.i(TAG, "onClosed code=$code reason=$reason")
                scheduleReconnect()
            }
        })
    }

    private fun scheduleReconnect() {
        scope.launch { onConnState(State.Disconnected) }
        if (!wantConnected) return
        val wait = backoffMs(attempt)
        attempt += 1
        reconnectJob?.cancel()
        reconnectJob = scope.launch {
            delay(wait)
            if (wantConnected) open()
        }
    }
}
