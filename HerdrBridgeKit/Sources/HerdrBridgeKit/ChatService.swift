import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// ChatService 服务端：把 gRPC RPC 映射到 ``ChatSource``。
/// Open 流的「首条 = 快照」契约在这里钉住（服务层，不是数据源）。
struct ChatService: Herdr_Chat_V1_ChatService.SimpleServiceProtocol {
  let source: any ChatSource

  init(source: any ChatSource) {
    self.source = source
  }

  func open(
    request: Herdr_Chat_V1_OpenRequest,
    response: RPCWriter<Herdr_Chat_V1_ChatEvent>,
    context: ServerContext
  ) async throws {
    guard
      let subscription = await source.open(
        terminal: request.terminal,
        limit: Int(request.limit)
      )
    else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    // 首条必为快照；open() 已原子取快照+订阅，此处事件已在缓冲中排队
    try await response.write(.with { $0.snapshot = subscription.snapshot })
    // 客户端关流/断开 → RPC 任务取消 → finish() 事件流，for-await 才能退出（退订）
    try await withTaskCancellationHandler {
      for await event in subscription.events.stream {
        try await response.write(.with { $0.kind = event })
      }
    } onCancel: {
      subscription.events.cancel()
    }
  }

  func history(
    request: Herdr_Chat_V1_HistoryRequest,
    context: ServerContext
  ) async throws -> Herdr_Chat_V1_HistoryReply {
    guard
      let reply = await source.history(
        terminal: request.terminal,
        before: request.before,
        limit: Int(request.limit)
      )
    else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    return reply
  }

  func send(
    request: Herdr_Chat_V1_SendRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.send(terminal: request.terminal, text: request.text)
    }
  }

  func interrupt(
    request: Herdr_Chat_V1_InterruptRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.interrupt(terminal: request.terminal)
    }
  }

  func answerPrompt(
    request: Herdr_Chat_V1_AnswerPromptRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.answerPrompt(terminal: request.terminal, keys: Array(request.keys))
    }
  }

  func readScreen(
    request: Herdr_Chat_V1_ReadScreenRequest,
    context: ServerContext
  ) async throws -> Herdr_Chat_V1_ReadScreenReply {
    // 步骤⑥实装读屏解析（promptParser）；先钉住占位语义 = UNIMPLEMENTED
    throw RPCError(code: .unimplemented, message: "screen.read 未实装（步骤⑥）")
  }

  private func mapError(_ body: () async throws -> Void) async throws -> Google_Protobuf_Empty {
    do {
      try await body()
      return Google_Protobuf_Empty()
    } catch ChatSourceError.noSuchTerminal(let terminal) {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(terminal)")
    }
  }
}
