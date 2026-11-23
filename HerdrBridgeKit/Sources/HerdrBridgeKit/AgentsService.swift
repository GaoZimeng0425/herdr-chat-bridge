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
    // 客户端关流/断开 → RPC 任务取消 → finish() 事件流，for-await 才能退出（退订）
    try await withTaskCancellationHandler {
      for await event in updates.stream {
        try await response.write(.with { $0.kind = event })
      }
    } onCancel: {
      updates.cancel()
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
