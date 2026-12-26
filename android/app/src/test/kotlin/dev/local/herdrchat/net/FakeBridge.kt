package dev.local.herdrchat.net

import bridge.v1.AgentsServiceGrpcKt.AgentsServiceCoroutineImplBase
import bridge.v1.Bridge
import dev.local.remotelink.core.Endpoint
import io.grpc.InsecureServerCredentials
import io.grpc.Metadata
import io.grpc.ServerCall
import io.grpc.ServerCallHandler
import io.grpc.ServerInterceptor
import io.grpc.Status
import io.grpc.okhttp.OkHttpServerBuilder
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicInteger

/** 本机上的假 bridge：真的 gRPC 服务端。令牌对才放行，Watch 给一条快照（里面一个叫 [agent] 的终端）以后挂着。 */
internal class FakeBridge(private val token: String = "token", private val agent: String = "t1") : AutoCloseable {
    /** 收到过几次请求，被拒的也算 */
    val calls = AtomicInteger()

    private val server = OkHttpServerBuilder
        .forPort(InetSocketAddress(InetAddress.getByName("127.0.0.1"), 0), InsecureServerCredentials.create())
        .addService(Agents())
        .intercept(Admission())
        .build()
        .start()

    val endpoint: Endpoint = Endpoint.of("127.0.0.1", server.port)!!

    /** 说一声要停机（GOAWAY），已经开着的流不断：真的 bridge 停机时就是这样 */
    fun announceShutdown() {
        server.shutdown()
    }

    override fun close() {
        server.shutdownNow()
    }

    private inner class Agents : AgentsServiceCoroutineImplBase() {
        override fun watch(request: Bridge.WatchRequest): Flow<Bridge.AgentEvent> = flow {
            val snapshot = Bridge.AgentSnapshot.newBuilder().addAgents(Bridge.Agent.newBuilder().setTerminal(agent))
            emit(Bridge.AgentEvent.newBuilder().setSnapshot(snapshot).build())
            awaitCancellation()
        }
    }

    private inner class Admission : ServerInterceptor {
        override fun <Q, A> interceptCall(
            call: ServerCall<Q, A>,
            headers: Metadata,
            next: ServerCallHandler<Q, A>,
        ): ServerCall.Listener<Q> {
            calls.incrementAndGet()
            val presented = headers.get(Metadata.Key.of("authorization", Metadata.ASCII_STRING_MARSHALLER))
            if (presented == token) return next.startCall(call, headers)
            call.close(Status.UNAUTHENTICATED, Metadata())
            return object : ServerCall.Listener<Q>() {}
        }
    }
}

/** 只接受 TCP、不说话的地址：连它要等满时限才知道不行 */
internal class SilentAddress : AutoCloseable {
    private val socket = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))

    val endpoint: Endpoint = Endpoint.of("127.0.0.1", socket.localPort)!!

    override fun close() = socket.close()
}
