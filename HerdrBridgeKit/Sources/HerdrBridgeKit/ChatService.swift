import GRPCCore
import HerdrBridgeKitProto
import SwiftProtobuf

/// ChatService 服务端：把 gRPC RPC 映射到 ``ChatSource``。
/// Open 流的「首条 = 快照」契约在这里钉住（服务层，不是数据源）。
struct ChatService: Bridge_V1_ChatService.SimpleServiceProtocol {
  let source: any ChatSource

  /// 打开会话时 OpenRequest.limit 没给（<= 0）取的条数：防长会话全量首推（对齐 bun historyLimit=50，spec Further Notes 的 4MB 风险）。
  static let defaultOpenLimit = 50

  /// OpenProjected 的 limit 没给时取的条数（message-model 07）：打开给最后一屏够用的条数，更早的滑到顶自动翻。
  /// 一条至少占一行（AI 条目常是好几块），50 条盖得住 Pad 横竖屏一整屏还有余量，滑到顶的触发不会在打开时就点着。
  static let defaultProjectedLimit = 50

  /// HistoryProjected 的 limit 没给时一页取的条数（spec：翻页取之前 50 条）。
  static let defaultProjectedPageLimit = 50

  init(source: any ChatSource) {
    self.source = source
  }

  func open(
    request: Bridge_V1_OpenRequest,
    response: RPCWriter<Bridge_V1_ChatEvent>,
    context: ServerContext
  ) async throws {
    // proto int32 表达不了「未传」：limit<=0 时取服务端默认
    let limit = request.limit > 0 ? Int(request.limit) : Self.defaultOpenLimit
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
    // 客户端关流、断线、bridge 停机都会取消 RPC：事件流随之结束，这条流的确认卡订阅才会退
    // （否则每个旧订阅都留在广播名单里，之后每张确认卡都往没人读的流里再塞一份）
    try await subscription.events.relay(to: response, context: context) { event in
      .with { $0.kind = event }
    }
  }

  func openProjected(
    request: Bridge_V1_OpenRequest,
    response: RPCWriter<Bridge_V1_ProjectedEvent>,
    context: ServerContext
  ) async throws {
    let limit = request.limit > 0 ? Int(request.limit) : Self.defaultProjectedLimit
    let subscription: ProjectedSubscription?
    do {
      subscription = try await source.openProjected(terminal: request.terminal, limit: limit)
    } catch ChatSourceError.notAnAgent(let terminal) {
      throw RPCError(code: .failedPrecondition, message: "not_an_agent: \(terminal)")
    }
    guard let subscription else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    // 首条必为整串，之后转发确认卡事件（取消与收尾同 Open）
    try await response.write(.with { $0.list = subscription.list })
    try await subscription.events.relay(to: response, context: context) { event in
      .with { $0.kind = event }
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

  func historyProjected(
    request: Bridge_V1_ProjectedHistoryRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ProjectedHistoryReply {
    let limit = request.limit > 0 ? Int(request.limit) : Self.defaultProjectedPageLimit
    let reply = try await mapError {
      try await source.historyProjected(terminal: request.terminal, before: request.beforeID, limit: limit)
    }
    guard let reply else {
      throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)")
    }
    return reply
  }

  func imageProjected(
    request: Bridge_V1_ProjectedImageRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_ProjectedImageReply {
    let reply = try await mapError {
      try await source.imageProjected(terminal: request.terminal, ref: request.ref)
    }
    guard let reply else {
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

  func sessionInfo(
    request: Bridge_V1_SessionInfoRequest,
    context: ServerContext
  ) async throws -> Bridge_V1_SessionInfoReply {
    let reply = try await mapError { try await source.sessionInfo(terminal: request.terminal) }
    guard let reply else { throw RPCError(code: .notFound, message: "no_such_terminal: \(request.terminal)") }
    return reply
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
