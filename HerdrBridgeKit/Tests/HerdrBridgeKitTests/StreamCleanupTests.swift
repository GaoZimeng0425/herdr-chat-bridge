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

  // MARK: - bridge 优雅停机

  /// bridge 优雅停机（菜单「停止」）时，grpc-swift 对在飞的流走的也是 RPC 取消回调
  /// （`ChannelShouldQuiesceEvent` → cancelRPC）。handler 清理完若正常返回，流会被按 OK 收尾；
  /// 而客户端把「流正常结束」当终态（iOS 库 openLoop、Android openSession 都是），会话流从此
  /// 不再重开——原版是靠僵尸流撑到租约到期重发才恢复的。所以必须以出错收尾，客户端才会退避重开。
  ///
  /// 只断言「出错结束」，不钉具体状态码：停机时连接层的关闭与 handler 抛出的状态可能竞速。
  @Test func gracefulStopEndsTheOpenStreamWithAnError() async throws {
    let chat = InMemoryChatSource()
    await chat.seed(terminal: "t1", messages: [message("m1")])
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: chat)
    try await client(server) { chatClient, _ in
      let end = await howItEnds {
        try await chatClient.open(
          request: .init(message: .with { $0.terminal = "t1" }), options: base.options
        ) { stream in
          try await stopBridgeAfterFirstEvent(server, messages: stream.messages)
        }
      }
      #expect(end == .failed, "bridge 优雅停机后 Open 流应以出错收尾，不能按 OK 正常走完；实际：\(end)")
    }
  }

  @Test func gracefulStopEndsTheWatchStreamWithAnError() async throws {
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource())
    try await client(server) { _, agentsClient in
      let end = await howItEnds {
        try await agentsClient.watch(request: .init(message: .init()), options: base.options) { stream in
          try await stopBridgeAfterFirstEvent(server, messages: stream.messages)
        }
      }
      #expect(end == .failed, "bridge 优雅停机后 Watch 流应以出错收尾，不能按 OK 正常走完；实际：\(end)")
    }
  }

  // MARK: - 辅助

  private func message(_ id: String) -> Bridge_V1_ChatMessage {
    .with {
      $0.id = id
      $0.terminal = "t1"
      $0.role = .user
      $0.ts = "2026-11-20T12:00:00Z"
      $0.parts = [.with { $0.text = "在" }]
    }
  }

  /// 读一条流：收到首事件后停机（菜单「停止 bridge」的等价物），之后把流读到结束。
  ///
  /// 首事件之后先停一会儿再停机：让服务端 handler 停稳在事件流的 for-await 上，停机一定落在取消
  /// 回调上。停得太早（handler 还在写快照）时写失败也会让流出错，就分不清是不是这条保证在起作用。
  private func stopBridgeAfterFirstEvent<Message: Sendable>(
    _ server: BridgeServer, messages: RPCAsyncSequence<Message, any Error>
  ) async throws {
    var first = true
    for try await _ in messages {
      if first {
        first = false
        try? await Task.sleep(for: .milliseconds(300))
        server.stop()
      }
    }
  }

  /// 一条客户端流怎么结束的。
  private enum StreamEnd: Equatable {
    /// 5 秒内没结束。
    case open
    /// `for try await` 正常走完 = 服务端按 OK 收尾。
    case closedCleanly
    /// 抛错结束。
    case failed
  }

  /// 跑一条客户端流直到它结束（最多等 5 秒），报告它怎么结束的。
  private func howItEnds(_ stream: @escaping @Sendable () async throws -> Void) async -> StreamEnd {
    await withTaskGroup(of: StreamEnd.self) { group in
      group.addTask {
        do {
          try await stream()
          return .closedCleanly
        } catch is CancellationError {
          return .open  // 只可能来自下面的超时收尾：没有自然结束
        } catch {
          return .failed
        }
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(5))
        return .open
      }
      let first = await group.next() ?? .open
      group.cancelAll()
      return first
    }
  }
}
