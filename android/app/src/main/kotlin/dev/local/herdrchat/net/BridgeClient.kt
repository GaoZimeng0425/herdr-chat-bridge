package dev.local.herdrchat.net

import dev.local.herdrchat.chat.backoffMs
import kotlinx.coroutines.CoroutineScope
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
import java.util.concurrent.TimeUnit

/**
 * bridge 的 WS 客户端（OkHttp）。
 * 重连序列固定（protocol.md 客户端契约）：连接 → auth → auth.ok 后 agents.list +
 * onAuthed（上层用当前 rid 重发 chat.open，恢复上次打开的会话）；断线按 backoffMs 退避重连。
 * 帧回调统一切到 scope 指定的线程（主线程），喂给 ChatStore.onFrame。
 *
 * socket 卫生：open() 先 cancel 上一个 socket（含还在连接中的），被替换 socket 的
 * 回调用 generation 令牌一律作废——否则断网风暴下多个 socket 并存，广播帧重复进 store、
 * 僵尸连接在 bridge 侧占着 chat 订阅（实测：一次断流后 3 条并发 authed 连接）。
 */
class BridgeClient(
    private val scope: CoroutineScope,
    private val onFrame: (ServerFrame) -> Unit,
    private val onConnState: (State) -> Unit = {},
    /** auth.ok 后回调（OkHttp 线程）：上层在此用新 rid 重开上次会话。 */
    private val onAuthed: () -> Unit = {},
) {
    enum class State { Disconnected, Connecting, Authed }

    private companion object {
        const val TAG = "BridgeClient"
    }

    private val json = Json { ignoreUnknownKeys = true }

    /** 协议级心跳：OkHttp 周期发 ping、自动回 bridge 的 ping；pong 超时会触发 onFailure
     *  → 走既有退避重连 + onAuthed 重开——半开连接不再等流量超时才判死。 */
    private val http = OkHttpClient.Builder()
        .pingInterval(15, TimeUnit.SECONDS)
        .build()
    private var ws: WebSocket? = null
    private var reconnectJob: Job? = null
    private var attempt = 0
    private var wantConnected = false
    private var generation = 0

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
        generation += 1 // 作废在途 socket 的回调
        reconnectJob?.cancel()
        ws?.close(1000, "bye")
        ws = null
        onConnState(State.Disconnected)
    }

    fun send(frame: ClientFrame): Boolean =
        ws?.send(json.encodeToString<ClientFrame>(frame)) ?: false

    private fun open() {
        android.util.Log.i(TAG, "open() url=$url")
        onConnState(State.Connecting)
        val myGen = ++generation
        ws?.cancel() // 旧 socket（含连接中的）：作废 + 释放，避免并存
        ws = null
        val request = Request.Builder().url(url).build()
        ws = http.newWebSocket(
            request,
            object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    if (myGen != generation) return
                    android.util.Log.i(TAG, "onOpen，发 auth")
                    webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.Auth(token = token, client = "android/0.1.0")))
                }

                override fun onMessage(webSocket: WebSocket, text: String) {
                    if (myGen != generation) return
                    android.util.Log.i(TAG, "onMessage ${text.take(80)}")
                    val frame = runCatching { json.decodeFromString<ServerFrame>(text) }
                        .getOrElse {
                            // 未知帧按协议忽略，但留一条日志：静默丢帧曾经让排查走弯路
                            android.util.Log.w(TAG, "帧解码失败，丢弃: ${text.take(120)}")
                            return
                        }
                    if (frame is ServerFrame.AuthOk) attempt = 0
                    scope.launch { onFrame(frame) }
                    if (frame is ServerFrame.AuthOk) {
                        scope.launch { onConnState(State.Authed) }
                        webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.AgentsList(rid = 1)))
                        webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.SpacesList(rid = 2)))
                        onAuthed()
                    }
                }

                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    if (myGen != generation) return // 被替换的旧 socket 失败：不触发重连
                    android.util.Log.w(TAG, "onFailure: $t resp=${response?.code}")
                    scheduleReconnect()
                }

                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                    if (myGen != generation) return
                    android.util.Log.i(TAG, "onClosed code=$code reason=$reason")
                    scheduleReconnect()
                }
            },
        )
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
