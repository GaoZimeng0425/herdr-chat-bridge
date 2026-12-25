package dev.local.herdrchat.net

import bridge.v1.AgentsServiceGrpcKt.AgentsServiceCoroutineStub
import bridge.v1.Bridge
import dev.local.remotelink.client.Dialer
import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.Pairing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeout
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * widget 刷新用的一次性拉取（短连接）：几个地址错开着一起试，哪个先给出 Watch 的首条（全量快照）就用哪个，拿到就关。
 * 与 [GrpcBridgeClient] 不共享状态。几个地址加起来不超过 [timeout]；失败（断连、超时、令牌不对、首条非快照）一律
 * Result.failure；任何路径都关 channel。
 */
suspend fun fetchAgents(pairing: Pairing, timeout: Duration = 10.seconds, dialer: Dialer = Dialer()): Result<List<Agent>> =
    try {
        val reached = withTimeout(timeout) {
            dialer.firstReachable(pairing.endpoints) { fetchAgentsOnce(it, pairing.token) }
        }
        Result.success(reached.value)
    } catch (e: TimeoutCancellationException) {
        Result.failure(e)
    } catch (e: CancellationException) {
        throw e // 调用方取消要透传，不能吞成 failure
    } catch (e: Exception) {
        Result.failure(e)
    }

private suspend fun fetchAgentsOnce(endpoint: Endpoint, token: String): List<Agent> {
    val channel = bridgeChannel(endpoint)
    try {
        val event = AgentsServiceCoroutineStub(channel)
            .watch(Bridge.WatchRequest.getDefaultInstance(), authMetadataFor(token))
            .first()
        val snapshot = ProtoMapping.watchEvent(event) as? BridgeEvent.AgentsSnapshot
        return checkNotNull(snapshot) { "首条不是快照" }.agents
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        throw e.asLinkRejection()
    } finally {
        channel.shutdownNow()
    }
}
