import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// AgentsService 服务端：Watch 流「首条 = 全量快照」契约在这里钉住。
struct AgentsService: Bridge_V1_AgentsService.SimpleServiceProtocol {
  let source: any AgentSource

  init(source: any AgentSource) {
    self.source = source
  }

  func watch(
    request: Bridge_V1_WatchRequest,
    response: RPCWriter<Bridge_V1_AgentEvent>,
    context: ServerContext
  ) async throws {
    // 先订阅再取快照：订阅后的增量进 AsyncStream 缓冲，
    // 快照必为首条且不丢事件（快照与事件可能重叠应用，updated 幂等）。
    let updates = await source.subscribe()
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
    // 客户端关流/断开 → RPC 被取消 → 结束事件流 → for-await 退出并退订。注意 gRPC **不取消**这个
    // 处理任务的 Task，只经 ServerContext.cancellation 报告取消：任务级的取消回调永远等不到它，
    // 旧订阅者就会留在广播名单里，每个 hc 事件都往没人读的流里再塞一份。
    try await withRPCCancellationHandler {
      // 写失败或流走完也照样退订，不只靠取消回调
      defer { updates.cancel() }
      for await event in updates.stream {
        try await response.write(.with { $0.kind = event })
      }
    } onCancelRPC: {
      updates.cancel()
    }
    // 事件流因 RPC 被取消而结束：这里照常返回会被 gRPC 按 OK 收尾，而客户端把「流正常结束」当终态
    // （iOS 库 openLoop、Android openSession 都是），会话流从此不再重开。bridge 优雅停机触发的也是
    // 这个取消回调、连接还通着——以 UNAVAILABLE（可重试）收尾，客户端才会退避重开。客户端自己取消时
    // 这个状态没人收，无副作用；事件流自己走完（RPC 没被取消）不受影响。
    if context.cancellation.isCancelled {
      throw RPCError(code: .unavailable, message: "stream_cancelled: bridge 正在停机，请重连")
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
}
