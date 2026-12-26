package dev.local.herdrchat.net

import dev.local.remotelink.client.DialException
import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.Pairing
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import kotlin.time.Duration.Companion.seconds
import kotlin.time.measureTimedValue

/** 小部件的一次性拉取：几个地址一起试（multi-network），任何情况都在总时限内给出结果。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class OneShotBridgeTest {

    @Test
    fun `第一个地址不说话 从第二个拿到`() = runBlocking {
        SilentAddress().use { silent ->
            FakeBridge(agent = "t9").use { bridge ->
                val agents = fetchAgents(pairing(silent.endpoint, bridge.endpoint)).getOrThrow()
                assertEquals(listOf("t9"), agents.map { it.terminal })
            }
        }
    }

    @Test
    fun `一个都不通 总时限管得住`() = runBlocking {
        SilentAddress().use { first ->
            SilentAddress().use { second ->
                val (result, elapsed) = measureTimedValue {
                    fetchAgents(pairing(first.endpoint, second.endpoint), timeout = 1.seconds)
                }
                assertTrue(result.isFailure)
                assertTrue("总时限 1 秒到了就该停，实际 $elapsed", elapsed < 3.seconds)
            }
        }
    }

    @Test
    fun `令牌不对 说得出是令牌不对`() = runBlocking {
        FakeBridge(token = "new").use { bridge ->
            val error = fetchAgents(pairing(bridge.endpoint, token = "old")).exceptionOrNull()
            assertTrue("实际 $error", error is DialException.Unauthorized)
        }
    }

    private fun pairing(vararg endpoints: Endpoint, token: String = "token") = Pairing.of(token, endpoints.toList())!!
}
