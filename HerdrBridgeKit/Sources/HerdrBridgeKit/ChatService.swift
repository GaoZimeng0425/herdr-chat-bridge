import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// ChatService 服务端：把 gRPC RPC 映射到 ``ChatSource``。
/// Open 流的「首条 = 快照」契约在这里钉住（服务层，不是数据源）。
struct ChatService: Bridge_V1_ChatService.SimpleServiceProtocol {
  let source: any ChatSource

  init(source: any ChatSource) {
    self.source = source
  }

  func open(
    request: Bridge_V1_OpenRequest,
    response: RPCWriter<Bridge_V1_ChatEvent>,
    context: ServerContext
  ) async throws {
    // proto int32 表达不了「未传」：limit<=0 时取服务端默认（对齐 bun historyLimit=50，
    // 防长会话全量首推——spec Further Notes 的 4MB 风险）
    let limit = request.limit > 0 ? Int(request.limit) : 50
    let subscription: ChatSubscription?
    do {
      subscription = try await source.open(
        terminal: request.terminal,
        limit: limit
      )
    } catch ChatSourceError.notAnAgent(let terminal) {
      throw RPCError(code: .failedPrecondition, message: "not_an_agent: \(terminal)")
    }
    guard let subscription else {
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
    request: Bridge_V1_HistoryRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_HistoryReply {
    let limit = request.limit > 0 ? Int(request.limit) : 50
    guard
      let reply = try await source.history(
        terminal: request.terminal,
        before: request.before,
        limit: limit
      )
    else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    return reply
  }

  func send(
    request: Bridge_V1_SendRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.send(terminal: request.terminal, text: request.text)
    }
  }

  func interrupt(
    request: Bridge_V1_InterruptRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.interrupt(terminal: request.terminal)
    }
  }

  func answerPrompt(
    request: Bridge_V1_AnswerPromptRequest,
    context: ServerContext
  ) async throws -> Google_Protobuf_Empty {
    try await mapError {
      try await source.answerPrompt(
        terminal: request.terminal, requestId: request.requestID, answer: request.answer
      )
    }
  }

  func readScreen(
    request: Bridge_V1_ReadScreenRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ReadScreenReply {
    let screen = try await mapError {
      try await source.readScreen(terminal: request.terminal, lines: Int(request.lines))
    }
    return .with { $0.screen = screen }
  }

  private func mapError(_ body: () async throws -> Void) async throws -> Google_Protobuf_Empty {
    try await mapError { () async throws -> Google_Protobuf_Empty in
      try await body()
      return Google_Protobuf_Empty()
    }
  }

  private func mapError<T>(_ body: () async throws -> T) async throws -> T {
    do {
      return try await body()
    } catch ChatSourceError.noSuchTerminal(let terminal) {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(terminal)")
    } catch ChatSourceError.notAnAgent(let terminal) {
      throw RPCError(code: .failedPrecondition, message: "not_an_agent: \(terminal)")
    }
  }
}
