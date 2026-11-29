import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 2026-11-29 真机回归：客户端取消流之后，服务端必须把它那一份资源清掉。
///
/// gRPC 库只通过 `ServerContext.cancellation` 报告「RPC 被取消」，**不取消处理任务的 Task**——
/// 任务级的取消回调永远等不到它。真机上客户端每 45s 例行重发一次 Open 流，旧的各留下一个跟随器
/// （每个约 1% CPU、几 MB，直到 bridge 重启：实测稳态 0.7% → 1.7% → 2.4%，客户端断开也不回落）；
/// Watch 流同理，旧订阅者留在广播名单里，每个 hc 事件都往没人读的流里再塞一份。
@Suite
struct StreamCleanupTests {

  let base = HcChatSourceTests()

  func client<R: Sendable>(
    _ server: BridgeServer,
    _ body: (
      Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>,
      Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>
    ) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
      )
    ) { grpc in
      try await body(
        Bridge_V1_ChatService.Client(wrapping: grpc), Bridge_V1_AgentsService.Client(wrapping: grpc))
    }
  }

  @Test func cancellingTheOpenStreamStopsItsFollower() async throws {
    try await base.withSources(lines: [base.userMsg("在", "0001")]) { server, _, _, chat, _ in
      try await client(server) { chatClient, _ in
        let (arrived, sink) = AsyncStream.makeStream(of: Void.self)
        // 开一条 Open 流；快照到手后取消这条 RPC（= 手机关会话、45s 租约重发、断线）
        let open = Task {
          try await chatClient.open(
            request: .init(message: .with { $0.terminal = "t1" }), options: base.options
          ) { stream in
            for try await _ in stream.messages { sink.yield(()) }
          }
        }
        for await _ in arrived { break }
        #expect(await chat.activeSessions == 1)
        open.cancel()
        // 回归时跟随器永远停不下来：继续 2 秒一拍轮询、500ms 一次定位会话
        #expect(
          await awaitUntil { await chat.activeSessions == 0 },
          "客户端取消 Open 流后，服务端的跟随器应停下")
        sink.finish()
      }
    }
  }

  @Test func cancellingTheWatchStreamUnsubscribes() async throws {
    try await base.withSources(lines: []) { server, _, _, _, agents in
      try await client(server) { _, agentsClient in
        let (arrived, sink) = AsyncStream.makeStream(of: Void.self)
        let watch = Task {
          try await agentsClient.watch(request: .init(message: .init()), options: base.options) { stream in
            for try await _ in stream.messages { sink.yield(()) }
          }
        }
        for await _ in arrived { break }
        #expect(await agents.subscriberCount == 1)
        watch.cancel()
        // 回归时订阅者永远留在广播名单里
        #expect(
          await awaitUntil { await agents.subscriberCount == 0 },
          "客户端取消 Watch 流后，服务端应退订")
        sink.finish()
      }
    }
  }
}
