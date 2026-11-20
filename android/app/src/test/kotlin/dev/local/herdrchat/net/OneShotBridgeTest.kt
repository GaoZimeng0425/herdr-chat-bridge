package dev.local.herdrchat.net

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** 短连接拉取：auth → agents.list → 收齐即 close，失败路径全兜（不留悬挂连接）。 */
class OneShotBridgeTest {

    private val json = Json { ignoreUnknownKeys = true }
    private lateinit var server: MockWebServer

    @Before fun setUp() { server = MockWebServer(); server.start() }
    @After fun tearDown() { server.shutdown() }

    /** 假 bridge：auth.ok → agents.list → Agents，记录客户端何时 close。 */
    private fun enqueueBridge(agents: List<Agent>, closeLatch: CountDownLatch) {
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    when (val f = runCatching { json.decodeFromString<ClientFrame>(text) }.getOrNull()) {
                        is ClientFrame.Auth ->
                            webSocket.send(json.encodeToString<ServerFrame>(ServerFrame.AuthOk(bridgeVersion = "t", hcVersion = "t")))
                        is ClientFrame.AgentsList ->
                            webSocket.send(json.encodeToString<ServerFrame>(ServerFrame.Agents(rid = f.rid, agents = agents)))
                        else -> {}
                    }
                }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    webSocket.close(1000, null) // 补回 close 完成握手（okhttp 不自动回）
                    closeLatch.countDown() // 客户端发出 close 的直接证据
                }
                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = closeLatch.countDown()
            }),
        )
    }

    @Test
    fun `happy path auth 后 agents list 收齐 resolve 并主动 close`() {
        val agents = listOf(Agent(terminal = "t1", state = "blocked"), Agent(terminal = "t2", state = "working"))
        val closedByClient = CountDownLatch(1)
        enqueueBridge(agents, closedByClient)

        val result = runBlocking { fetchAgents(server.url("/v1").toString(), "tok") }

        assertTrue(result.toString(), result.isSuccess)
        assertEquals(listOf("t1", "t2"), result.getOrThrow().map { it.terminal })
        assertTrue("客户端收齐后应主动 close", closedByClient.await(1, TimeUnit.SECONDS))
    }

    @Test
    fun `错 token 被 4401 关闭 返回 failure 不抛`() {
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) { webSocket.close(4401, "bad token") }
            }),
        )
        val result = runBlocking { fetchAgents(server.url("/v1").toString(), "wrong") }
        assertTrue(result.isFailure)
    }

    @Test
    fun `超时 返回 failure 且连接收干净`() {
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {} // 收 auth 后闭嘴
            }),
        )
        val result = runBlocking { fetchAgents(server.url("/v1").toString(), "tok", timeoutMs = 200) }
        assertTrue(result.isFailure)
        // teardown 里 server.shutdown() 能过 = 连接被 cancel 干净，不留悬挂
    }

    @Test
    fun `Agents 到达前断连 返回 failure`() {
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) = webSocket.cancel() // 回 auth.ok 前直接断
            }),
        )
        val result = runBlocking { fetchAgents(server.url("/v1").toString(), "tok") }
        assertTrue(result.isFailure)
    }

    @Test
    fun `agents list 回 bad ack 返回 failure 且连接收干净`() {
        server.enqueue(
            MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    when (val f = runCatching { json.decodeFromString<ClientFrame>(text) }.getOrNull()) {
                        is ClientFrame.Auth ->
                            webSocket.send(json.encodeToString<ServerFrame>(ServerFrame.AuthOk(bridgeVersion = "t", hcVersion = "t")))
                        is ClientFrame.AgentsList ->
                            webSocket.send(json.encodeToString<ServerFrame>(ServerFrame.Ack(rid = f.rid, ok = false)))
                        else -> {}
                    }
                }
            }),
        )
        val result = runBlocking { fetchAgents(server.url("/v1").toString(), "tok") }
        assertTrue(result.isFailure)
        // teardown shutdown 不抛 = 客户端 cancel 干净
    }
}
