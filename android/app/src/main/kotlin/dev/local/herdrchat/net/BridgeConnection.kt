package dev.local.herdrchat.net

import android.util.Log
import bridge.v1.AgentsServiceGrpcKt.AgentsServiceCoroutineStub
import bridge.v1.Bridge
import dev.local.remotelink.client.LinkConnection
import dev.local.remotelink.core.Endpoint
import io.grpc.ConnectivityState
import io.grpc.ManagedChannel
import io.grpc.Metadata
import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/**
 * 连着 bridge 的一条连接：一条 channel，加上它上面的 Watch 流。
 * Watch 的首条（快照）到了才算连上：令牌与来源准入在每个 RPC 上判，首条到了就是放行了。
 * Watch 断了、channel 离开 READY，都算这条连接断了，不在原地自己恢复；重连、换地址由 remote-link 管。
 */
internal class BridgeConnection private constructor(
    val channel: ManagedChannel,
    private val token: String,
    scope: CoroutineScope,
) : LinkConnection {
    private val received = Channel<Bridge.AgentEvent>(Channel.UNLIMITED)
    private val ready = CompletableDeferred<Unit>()

    /** Watch 上来的事件，从首条快照起；断开时结束 */
    val events: ReceiveChannel<Bridge.AgentEvent> = received

    private val watching = scope.launch {
        try {
            watch().collect { event ->
                received.send(event)
                ready.complete(Unit)
            }
            ready.completeExceptionally(StatusException(Status.UNAVAILABLE.withDescription("一条都没来就收了 Watch")))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "Watch 断开: ${e.message}")
            ready.completeExceptionally(e.asLinkRejection())
        } finally {
            received.close()
            channel.shutdownNow()
        }
    }

    fun authMetadata(): Metadata = authMetadataFor(token)

    override suspend fun awaitClosed() = watching.join()

    override suspend fun close() {
        watching.cancel()
        channel.shutdownNow()
    }

    override suspend fun stillAnswers(): Boolean {
        watch().first()
        return true
    }

    private fun watch(): Flow<Bridge.AgentEvent> =
        AgentsServiceCoroutineStub(channel).watch(Bridge.WatchRequest.getDefaultInstance(), authMetadata())

    companion object {
        private const val TAG = "GrpcBridge"

        /** 连上并且 bridge 放行了才返回；没成、或中途被取消，channel 都关掉 */
        suspend fun open(endpoint: Endpoint, token: String, scope: CoroutineScope): BridgeConnection {
            val connection = BridgeConnection(bridgeChannel(endpoint), token, scope)
            try {
                connection.ready.await()
            } catch (e: Exception) {
                connection.close()
                throw e
            }
            // 真机踩过：服务端发 GOAWAY 以后，在飞的 RPC 会停在排空了的传输上，永远不终止。离开 READY 就当断了
            connection.channel.notifyWhenStateChanged(ConnectivityState.READY) { connection.channel.shutdownNow() }
            return connection
        }
    }
}
