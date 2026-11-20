package dev.local.herdrchat.net

import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.io.IOException
import kotlin.coroutines.resume

/** 连接池/线程复用；daemon 线程不阻碍测试进程退出。 */
private val httpClient by lazy { OkHttpClient() }

/**
 * widget 刷新用的一次性 bridge 连接（protocol.md 客户端契约的短连接形态）：
 * connect → auth → auth.ok 后 agents.list → 收到 Agents 帧即 resolve 并主动 close。
 * 与 [BridgeClient] 不共享任何状态（长连接模型不动），只复用 Frame 编解码。
 * 失败（错 token 4401 / 断连 / 超时 / bad ack）一律 Result.failure；任何路径都收连接。
 */
suspend fun fetchAgents(url: String, token: String, timeoutMs: Long = 10_000): Result<List<Agent>> =
    try {
        withTimeout(timeoutMs) { exchange(url, token) }
    } catch (e: TimeoutCancellationException) {
        Result.failure(e)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e // 调用方取消要透传，不能吞成 failure
    }

private suspend fun exchange(url: String, token: String): Result<List<Agent>> =
    suspendCancellableCoroutine { cont ->
        val json = Json { ignoreUnknownKeys = true }
        var settled = false

        fun finish(result: Result<List<Agent>>) {
            if (settled) return
            settled = true
            cont.resume(result)
        }

        val ws = httpClient.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.Auth(token = token, client = "android-widget/0.1.0")))
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val frame = runCatching { json.decodeFromString<ServerFrame>(text) }.getOrNull() ?: return
                when (frame) {
                    is ServerFrame.AuthOk ->
                        webSocket.send(json.encodeToString<ClientFrame>(ClientFrame.AgentsList(rid = 1)))
                    is ServerFrame.Agents -> {
                        webSocket.close(1000, "got agents")
                        finish(Result.success(frame.agents))
                    }
                    is ServerFrame.Ack ->
                        if (!frame.ok) {
                            webSocket.cancel() // 失败即收连接，不留悬挂
                            finish(Result.failure(IOException("ack: ${frame.error}")))
                        }
                    else -> {}
                }
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                // 4401 等服务端拒绝：立即失败并补回握手，不等超时兜底
                finish(Result.failure(IOException("closed: $code $reason")))
                webSocket.close(1000, null)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                finish(Result.failure(t))
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                // 正常路径在 Agents 帧已 finish，settled 挡掉重复
                finish(Result.failure(IOException("closed: $code $reason")))
            }
        })

        cont.invokeOnCancellation { ws.cancel() }
    }
