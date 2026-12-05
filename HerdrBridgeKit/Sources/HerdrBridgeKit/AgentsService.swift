import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// AgentsService 服务端：Watch 流「首条 = 全量快照」契约在这里钉住。
struct AgentsService: Bridge_V1_AgentsService.SimpleServiceProtocol {
  let source: any AgentSource
  /// 账户用量板（session-info 03）；nil = 不推用量（测试不关心时省事）。
  let usage: AccountUsageBoard?

  init(source: any AgentSource, usage: AccountUsageBoard? = nil) {
    self.source = source
    self.usage = usage
  }

  func watch(
    request: Bridge_V1_WatchRequest,
    response: RPCWriter<Bridge_V1_AgentEvent>,
    context: ServerContext
  ) async throws {
    // 先订阅再取快照：订阅后的增量进 AsyncStream 缓冲，
    // 快照必为首条且不丢事件（快照与事件可能重叠应用，updated 幂等）。
    let updates = await source.subscribe()
    // 用量也先订阅再取当前读数：两步之间到的新读数可能推两遍（整份替换，无害），不会漏
    let usageUpdates = await usage?.subscribe()
    let view = await source.snapshot()
    try await response.write(
      .with {
        $0.snapshot = .with {
          $0.agents = view.agents
          $0.spaces = view.spaces
        }
      }
    )
    // 第二条恒为连接状态：hc 未连时手机据此提示「hc 未连接」（而非误判 Mac 离线）
    let status = await source.bridgeStatus()
    try await response.write(.with { $0.status = status })
    // 第三条：手上有读数时推当前账户用量；没有就不推（客户端不显示）
    if let reading = await usage?.current() {
      try await response.write(.with { $0.usage = Bridge_V1_AccountUsage(reading) })
    }
    // 客户端关流、断线、bridge 停机都会取消 RPC：事件流随之结束，订阅者才会从广播名单里退订
    // （否则每个 hc 事件都往没人读的流里再塞一份）
    try await merged(updates, usage: usageUpdates).relay(to: response, context: context) { event in
      .with { $0.kind = event }
    }
  }

  func label(
    request: Bridge_V1_LabelRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    do {
      guard
        try await source.setLabel(terminal: request.terminal, labels: request.labels) != nil
      else {
        throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
      }
    } catch ChatSourceError.notAnAgent(let terminal) {
      throw RPCError(code: .failedPrecondition, message: "not_an_agent: \(terminal)")
    }
    return Google_Protobuf_Empty()
  }

  func createSession(
    request: Bridge_V1_CreateSessionRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_CreateSessionReply {
    // new-space-and-session 01：协议先行，实现在同一张票里跟上
    throw RPCError(code: .unimplemented, message: "create_session: not implemented yet")
  }

  /// 把用量读数并进 agent 增量流：任何一路结束（退订、源停止）整条结束，两路一起清理。
  private func merged(
    _ agents: CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind>,
    usage: CancellableEventStream<AccountUsageReading>?
  ) -> CancellableEventStream<Bridge_V1_AgentEvent.OneOf_Kind> {
    guard let usage else { return agents }
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_AgentEvent.OneOf_Kind.self)
    let forwardAgents = Task {
      for await event in agents.stream { continuation.yield(event) }
      continuation.finish()
    }
    let forwardUsage = Task {
      for await reading in usage.stream { continuation.yield(.usage(Bridge_V1_AccountUsage(reading))) }
      continuation.finish()
    }
    continuation.onTermination = { _ in
      agents.cancel()
      usage.cancel()
      forwardAgents.cancel()
      forwardUsage.cancel()
    }
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }
}

extension Bridge_V1_AccountUsage {
  /// 读数 → 线上形态：时刻换成 Unix 毫秒，重置时刻未知记 0。
  init(_ reading: AccountUsageReading) {
    self.init()
    measuredAtMs = Int64((reading.measuredAt.timeIntervalSince1970 * 1000).rounded())
    windows = reading.windows.map { window in
      .with {
        $0.kind = window.kind
        $0.percentUsed = window.percentUsed
        $0.resetsAtMs = window.resetsAt.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
      }
    }
  }
}
