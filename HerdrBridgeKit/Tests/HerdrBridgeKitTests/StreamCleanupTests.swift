import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 2026-11-29 真机回归：客户端取消流之后，服务端必须把它那一份资源清掉。
///
/// gRPC 库只通过 `ServerContext.cancellation` 报告「RPC 被取消」，**不取消处理任务的 Task**——
/// 任务级的取消回调永远等不到它。真机上 iOS 客户端库每 45s 例行重发一次 Open 流，旧的各留下一个
/// 跟随器（每个约 1% CPU、几 MB，直到 bridge 重启：实测稳态 0.7% → 1.7% → 2.4%，客户端断开也不
/// 回落）；Watch 流同理，旧订阅者留在广播名单里，每个 hc 事件都往没人读的流里再塞一份。
/// 跟随器已随票 08（2026-11-29）删除；OpenProjected 流现在的服务端资源是它的确认卡订阅与实时会话台上的订阅（常驻的整投影
/// 跟着它），同样要在取消后退掉。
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

  @Test func cancellingTheOpenStreamDropsItsSubscriptions() async throws {
    try await base.withSources(lines: [base.userMsg("在", "0001")]) { server, _, _, chat, _ in
      try await client(server) { chatClient, _ in
        let (arrived, sink) = AsyncStream.makeStream(of: Void.self)
        // 开一条 OpenProjected 流；整串到手后取消这条 RPC（= 手机关会话、45s 租约重发、断线）
        let open = Task {
          try await chatClient.openProjected(
            request: .init(message: .with { $0.terminal = "t1" }), options: base.options
          ) { stream in
            for try await _ in stream.messages { sink.yield(()) }
          }
        }
        // 首事件 5 秒内必须到：等不到要变红，不能永远挂着
        #expect(await firstEventArrived(arrived), "5 秒内没等到首事件（整串）")
        #expect(await chat.promptSubscriberCount == 1)
        #expect(await chat.live.subscriberCount == 1)
        open.cancel()
        // 回归时这条流的订阅永远退不掉：之后每个确认卡事件都往没人读的流里再塞一份
        #expect(
          await awaitUntil { await chat.promptSubscriberCount == 0 },
          "客户端取消 OpenProjected 流后，服务端应退掉它的确认卡订阅")
        // 实时会话台上的订阅（连同它常驻的整投影）也要退掉，不随开过的流数涨
        #expect(
          await awaitUntil { await chat.live.subscriberCount == 0 },
          "客户端取消 OpenProjected 流后，服务端应退掉它在实时会话台上的订阅")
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
        // 首事件 5 秒内必须到：等不到要变红，不能永远挂着
        #expect(await firstEventArrived(arrived), "5 秒内没等到首事件（快照）")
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
  /// （`ChannelShouldQuiesceEvent` → cancelRPC），服务端据此收尾，见 `CancellableEventStream.relay`。
  /// 这里钉住：流必须结束，而且是出错结束、状态码是 UNAVAILABLE，不能按 OK 正常走完——OpenProjected 流的
  /// 客户端把「流正常结束」当终态，会话流会从此不再重开；Watch 流的客户端两种都会重开，钉住是为了
  /// 两条流同一契约。状态码可以钉死：GOAWAY 不关在飞的流，trailer 先于连接关闭下发，不会和连接层
  /// 的关闭竞速。
  @Test func gracefulStopEndsTheOpenStreamWithAnError() async throws {
    let chat = InMemoryChatSource()
    await chat.seed(terminal: "t1", entries: [entry("m1")])
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: chat)
    try await client(server) { chatClient, _ in
      let end = await howItEnds {
        try await chatClient.openProjected(
          request: .init(message: .with { $0.terminal = "t1" }), options: base.options
        ) { stream in
          try await stopBridgeAfterFirstEvent(server, messages: stream.messages)
        }
      }
      let error = try #require(
        end.failure, "bridge 优雅停机后 OpenProjected 流应以出错收尾，不能按 OK 正常走完；实际：\(end)")
      #expect((error as? RPCError)?.code == .unavailable, "停机收尾应是 UNAVAILABLE；实际：\(error)")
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
      let error = try #require(
        end.failure, "bridge 优雅停机后 Watch 流应以出错收尾，不能按 OK 正常走完；实际：\(end)")
      #expect((error as? RPCError)?.code == .unavailable, "停机收尾应是 UNAVAILABLE；实际：\(error)")
    }
  }

  // MARK: - 辅助

  private func entry(_ id: String) -> Bridge_V1_ProjectedEntry {
    .with {
      $0.id = id
      $0.ts = "2026-11-20T12:00:00Z"
      $0.user = .with { $0.text = "在" }
    }
  }

  /// 读一条流：收到首事件后停机（菜单「停止 bridge」的等价物），之后把流读到结束。
  ///
  /// 首事件之后先停一会儿再停机：让服务端 handler 停稳在事件流的 for-await 上，停机一定落在取消
  /// 回调上。停得太早（handler 还在写整串）时写失败也会让流出错，就分不清是不是这条保证在起作用。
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
  private enum StreamEnd: Sendable {
    /// 5 秒内没结束。
    case open
    /// `for try await` 正常走完 = 服务端按 OK 收尾。
    case closedCleanly
    /// 抛错结束。
    case failed(any Error)

    /// 抛错结束时的那个错误；其余情况为 nil。
    var failure: (any Error)? {
      if case .failed(let error) = self { return error }
      return nil
    }
  }

  /// 等流里的第一条事件；5 秒内没等到返回 false。
  private func firstEventArrived(_ arrived: AsyncStream<Void>) async -> Bool {
    let first: Bool? = await within5Seconds {
      for await _ in arrived { return true }
      return false
    }
    return first == true
  }

  /// 跑一条客户端流直到它结束，报告它怎么结束的；5 秒内没结束算 `.open`。
  private func howItEnds(_ stream: @escaping @Sendable () async throws -> Void) async -> StreamEnd {
    await within5Seconds {
      do {
        try await stream()
        return .closedCleanly
      } catch is CancellationError {
        return .open  // 只可能来自超时收尾：没有自然结束
      } catch {
        return .failed(error)
      }
    } ?? .open
  }

  /// 最多等 5 秒 `body` 的结果；到点没结果就取消它并返回 nil。首事件不到、流不结束都要变红，
  /// 不能让测试永远挂着。
  private func within5Seconds<T: Sendable>(_ body: @escaping @Sendable () async -> T) async -> T? {
    await withTaskGroup(of: T?.self) { group in
      group.addTask { await body() }
      group.addTask {
        try? await Task.sleep(for: .seconds(5))
        return nil
      }
      let first = await group.next() ?? nil
      group.cancelAll()
      return first
    }
  }
}
