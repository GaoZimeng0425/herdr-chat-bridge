import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// AgentsService 服务端：Watch 流「首条 = 全量快照」契约在这里钉住。
struct AgentsService: Herdr_Chat_V1_AgentsService.SimpleServiceProtocol {
  let source: any AgentSource

  init(source: any AgentSource) {
    self.source = source
  }

  func watch(
    request: Herdr_Chat_V1_WatchRequest,
    response: RPCWriter<Herdr_Chat_V1_AgentEvent>,
    context: ServerContext
  ) async throws {
    // 先订阅再取快照：订阅后的增量进 AsyncStream 缓冲，
    // 快照必为首条且不丢事件（快照与事件可能重叠应用，updated 幂等）。
    let updates = await source.subscribe()
    let agents = await source.snapshot()
    try await response.write(
      .with { $0.snapshot = .with { $0.agents = agents } }
    )
    for await event in updates {
      try await response.write(.with { $0.kind = event })
    }
  }

  func label(
    request: Herdr_Chat_V1_LabelRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    guard
      await source.setLabel(terminal: request.terminal, labels: Dictionary(request.labels))
        != nil
    else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    return Google_Protobuf_Empty()
  }
}
