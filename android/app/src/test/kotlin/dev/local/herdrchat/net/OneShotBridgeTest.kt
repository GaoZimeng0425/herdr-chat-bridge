package dev.local.herdrchat.net

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.net.InetAddress
import java.net.ServerSocket

/** 小部件刷新挨个试地址（multi-network）：第一个连不上不代表就完了，接着试下一个。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class OneShotBridgeTest {

    /**
     * 第二个地址只接受 TCP、不说话：试到它就得等满单个地址的超时才失败。
     * 对照：只有被拒的那个地址时立刻失败。两次耗时摆在一起，证明第二个真被试过。
     */
    @Test
    fun `第一个地址被拒 接着试第二个`() = runBlocking {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { silent ->
            val perAddress = 1_500L
            val refusedOnly = timed { fetchAgents(listOf("127.0.0.1:1"), "token", perAddressTimeoutMs = perAddress) }
            val thenSilent = timed {
                fetchAgents(listOf("127.0.0.1:1", "127.0.0.1:${silent.localPort}"), "token", perAddressTimeoutMs = perAddress)
            }
            assertTrue("只试被拒的地址应立刻失败，实际 ${refusedOnly.first}ms", refusedOnly.first < perAddress)
            assertTrue("应接着试第二个（等满单个地址的超时 ${perAddress}ms），实际 ${thenSilent.first}ms", thenSilent.first >= perAddress)
            assertTrue(thenSilent.second.isFailure)
        }
    }

    /** 一个地址到点就换下一个，不把总上限一个人吃完——不然排在后面的地址永远轮不到 */
    @Test
    fun `单个地址到点就换下一个 不吃掉总上限`() = runBlocking {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { first ->
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { second ->
                val (elapsedMs, result) = timed {
                    fetchAgents(
                        listOf("127.0.0.1:${first.localPort}", "127.0.0.1:${second.localPort}"),
                        "token",
                        timeoutMs = 10_000,
                        perAddressTimeoutMs = 800,
                    )
                }
                // 两个各等 800ms 左右就该结束；要是每个都等满总上限，至少 10 秒
                assertTrue("每个地址只等自己那一段，实际 ${elapsedMs}ms", elapsedMs in 1_600..4_000)
                assertTrue(result.isFailure)
            }
        }
    }

    /** 每个地址各等一段，但几个地址加起来不能超过总上限：到点就停，不再往下试 */
    @Test
    fun `几个地址加起来的上限管得住`() = runBlocking {
        ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { first ->
            ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { second ->
                val total = 2_000L
                val (elapsedMs, result) = timed {
                    fetchAgents(
                        listOf("127.0.0.1:${first.localPort}", "127.0.0.1:${second.localPort}"),
                        "token",
                        timeoutMs = total,
                        perAddressTimeoutMs = 1_500,
                    )
                }
                assertTrue("总上限 ${total}ms 到了就该停，实际 ${elapsedMs}ms", elapsedMs < total + 1_000)
                assertTrue("第一个地址的那一段要等满，实际 ${elapsedMs}ms", elapsedMs >= 1_500)
                assertTrue(result.isFailure)
            }
        }
    }

    private suspend fun timed(block: suspend () -> Result<List<Agent>>): Pair<Long, Result<List<Agent>>> {
        val started = System.nanoTime()
        val result = block()
        return (System.nanoTime() - started) / 1_000_000 to result
    }
}
