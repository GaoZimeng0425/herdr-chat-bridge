package dev.local.herdrchat.net

import dev.local.remotelink.client.Dialer
import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.Pairing
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.time.Duration.Companion.seconds

/** 主客户端接上 remote-link 的那几处：什么算连上、什么算断了、令牌被拒怎么办。挑地址与重连的规则在 remote-link 里测。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class GrpcBridgeClientTest {

    @OptIn(ExperimentalCoroutinesApi::class)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default.limitedParallelism(1))
    private val states = CopyOnWriteArrayList<BridgeState>()
    private val agents = CopyOnWriteArrayList<String>()
    private val readies = CopyOnWriteArrayList<Unit>()
    private val reached = CopyOnWriteArrayList<Pairing>()

    private val client = client(Dialer())

    /** 第一个地址成不了才轮到第二个：机器再忙，也是第一个先连上 */
    private val inOrder by lazy { client(Dialer(stagger = 60.seconds)) }

    private fun client(dialer: Dialer) = GrpcBridgeClient(
        scope,
        onEvent = { event -> if (event is BridgeEvent.AgentsSnapshot) agents += event.agents.map { it.terminal } },
        onState = { states += it },
        onReady = { readies += Unit },
        onReached = { reached += it },
        dialer = dialer,
    )

    @After
    fun tearDown() = scope.cancel()

    @Test
    fun `第一个地址不说话 就用第二个 并报上去记住`() = runBlocking {
        SilentAddress().use { silent ->
            FakeBridge(agent = "second").use { bridge ->
                client.connect(pairing(silent.endpoint, bridge.endpoint))
                awaitUntil("连上第二个") { agents.toList() == listOf("second") }
                assertEquals(BridgeState.Ready, states.last())
                assertEquals(listOf(bridge.endpoint, silent.endpoint), reached.single().endpoints)
            }
        }
    }

    @Test
    fun `连着的那个地址断了 自动换到另一个`() = runBlocking {
        FakeBridge(agent = "first").use { first ->
            FakeBridge(agent = "second").use { second ->
                inOrder.connect(pairing(first.endpoint, second.endpoint))
                awaitUntil("连上第一个") { agents.toList() == listOf("first") }
                first.close()
                awaitUntil("换到第二个") { agents.toList() == listOf("first", "second") }
                assertEquals(2, readies.size)
                assertEquals(BridgeState.Ready, states.last())
            }
        }
    }

    /** 那之后开着的流停在排空了的传输上，自己永远不会断：不能干等 */
    @Test
    fun `对方说要停机了 不等流自己断 就换地址`() = runBlocking {
        FakeBridge(agent = "first").use { first ->
            FakeBridge(agent = "second").use { second ->
                inOrder.connect(pairing(first.endpoint, second.endpoint))
                awaitUntil("连上第一个") { agents.toList() == listOf("first") }
                first.announceShutdown()
                awaitUntil("换到第二个") { agents.toList() == listOf("first", "second") }
            }
        }
    }

    @Test
    fun `令牌不对 停下来等重新配对 换了令牌接着连`() = runBlocking {
        FakeBridge(token = "new").use { bridge ->
            client.connect(pairing(bridge.endpoint, token = "old"))
            awaitUntil("报令牌不对") { states.lastOrNull() == BridgeState.Unauthorized }
            delay(1_500) // 重试的话 1 秒后就会来
            assertEquals(1, bridge.calls.get())

            client.connect(pairing(bridge.endpoint, token = "new"))
            awaitUntil("连上") { states.last() == BridgeState.Ready }
        }
    }

    /** 手机换了网、从后台回来都会问一声：还通就接着用，会话不用重开 */
    @Test
    fun `换网以后还通 就接着用这条`() = runBlocking {
        FakeBridge().use { bridge ->
            client.connect(pairing(bridge.endpoint))
            awaitUntil("连上") { agents.isNotEmpty() }
            client.networkChanged()
            awaitUntil("问过一声") { bridge.calls.get() == 2 }
            delay(500)
            assertEquals(listOf(BridgeState.Connecting, BridgeState.Ready), states.toList())
            assertEquals(1, readies.size)
        }
    }

    /** 连上以后会把连着的地址存成排第一的，配置跟着重发一遍：那不是换了一台 Mac */
    @Test
    fun `同一组地址只换了排序 不重连`() = runBlocking {
        FakeBridge().use { bridge ->
            SilentAddress().use { silent ->
                client.connect(pairing(bridge.endpoint, silent.endpoint))
                awaitUntil("连上") { agents.isNotEmpty() }
                client.connect(pairing(silent.endpoint, bridge.endpoint))
                delay(500)
                assertEquals(1, bridge.calls.get())
                assertEquals(BridgeState.Ready, states.last())
            }
        }
    }

    /** 真去连是在后台起的，慢的时候界面已经画出来了：那会儿不能还说「未连接」 */
    @Test
    fun `一叫它连 当场就算正在连`() = runBlocking {
        FakeBridge().use { bridge ->
            client.connect(pairing(bridge.endpoint))
            assertEquals(BridgeState.Connecting, states.firstOrNull())
            awaitUntil("连上") { agents.isNotEmpty() }
            assertEquals(listOf(BridgeState.Connecting, BridgeState.Ready), states.toList())
        }
    }

    @Test
    fun `刚叫它连就断开 停在未连接`() = runBlocking {
        SilentAddress().use { silent ->
            client.connect(pairing(silent.endpoint))
            client.disconnect()
            awaitUntil("断开") { states.lastOrNull() == BridgeState.Disconnected }
            delay(500)
            assertEquals(BridgeState.Disconnected, states.last())
        }
    }

    @Test
    fun `断开以后不再连`() = runBlocking {
        FakeBridge().use { bridge ->
            client.connect(pairing(bridge.endpoint))
            awaitUntil("连上") { agents.isNotEmpty() }
            client.disconnect()
            awaitUntil("断开") { states.last() == BridgeState.Disconnected }
            delay(1_500)
            assertEquals(1, bridge.calls.get())
        }
    }

    private fun pairing(vararg endpoints: Endpoint, token: String = "token") = Pairing.of(token, endpoints.toList())!!

    private suspend fun awaitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.nanoTime() + 10_000_000_000
        while (!condition()) {
            if (System.nanoTime() > deadline) fail("等「$what」超时：状态 $states，收到 $agents")
            delay(20)
        }
    }
}
