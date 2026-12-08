package dev.local.herdrchat.net

import bridge.v1.AgentsServiceGrpcKt
import bridge.v1.Bridge
import io.grpc.okhttp.OkHttpChannelBuilder
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeout
import java.util.concurrent.TimeUnit

/**
 * widget 刷新用的一次性拉取（短连接，gRPC 版）：临时 channel + AgentsService.Watch
 * 取首事件（=全量快照）即 shutdown——语义等价 WS 时代的 agents.list 短连接。
 * 与 [GrpcBridgeClient] 不共享状态；失败（断连/超时/错 token/首事件非快照）一律
 * Result.failure；任何路径都关 channel。
 */
suspend fun fetchAgents(url: String, token: String, timeoutMs: Long = 10_000): Result<List<Agent>> {
    val target = parseTarget(url) ?: return Result.failure(IllegalArgumentException("地址解析失败: $url"))
    // 与主客户端同一套传输参数：大快照场景不能一边收得下、一边 32MiB 默认上限被拒。
    val channel = OkHttpChannelBuilder.forAddress(target.first, target.second)
        .usePlaintext()
        .keepAliveTime(KEEPALIVE_SECONDS, TimeUnit.SECONDS)
        .keepAliveTimeout(10, TimeUnit.SECONDS)
        .keepAliveWithoutCalls(true)
        .maxInboundMessageSize(MAX_INBOUND_BYTES)
        .build()
    return try {
        withTimeout(timeoutMs) {
            val ev = AgentsServiceGrpcKt.AgentsServiceCoroutineStub(channel)
                .watch(Bridge.WatchRequest.getDefaultInstance(), authMetadataFor(token))
                .first()
            val snapshot = ProtoMapping.watchEvent(ev) as? BridgeEvent.AgentsSnapshot
                ?: return@withTimeout Result.failure(IllegalStateException("首事件不是快照"))
            Result.success(snapshot.agents)
        }
    } catch (e: TimeoutCancellationException) {
        Result.failure(e)
    } catch (e: kotlinx.coroutines.CancellationException) {
        throw e // 调用方取消要透传，不能吞成 failure
    } catch (e: Exception) {
        Result.failure(e)
    } finally {
        channel.shutdownNow()
    }
}
