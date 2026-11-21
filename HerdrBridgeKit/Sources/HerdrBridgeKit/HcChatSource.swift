import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// ChatSource 的真 hc 实现（01 票内存假源的生产替代）：
/// hc 终端表查 pid → ChatHub（resolver/reader/normalize）出快照与增量，
/// Open 流事件 = hub 事件的协议映射；reset 后按各订阅的 limit 同参推新快照
/// （01 票契约：reset 后同一条流推新快照，客户端无需重开）。
/// 写路径（send/interrupt/answerPrompt）透传 hc，错误语义对齐 bun forwardToHc。
public actor HcChatSource: ChatSource {

  private struct Subscriber {
    let continuation: AsyncStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>.Continuation
    let limit: Int
    let dropHub: @Sendable () async -> Void
  }

  private let hc: HcClient
  private let hub: ChatHub
  private var subscribers: [String: [UUID: Subscriber]] = [:]

  public init(hc: HcClient, hub: ChatHub) {
    self.hc = hc
    self.hub = hub
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    // 对齐 bun requireAgent 两档：不在表 → nil（NOT_FOUND）；
    // 在表但 status 没上报过（非 agent）→ notAnAgent（FAILED_PRECONDITION）
    guard let row = await hc.get(terminal) else { return nil }
    guard row.status != nil else { throw ChatSourceError.notAnAgent(terminal) }
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: Herdr_Chat_V1_ChatEvent.OneOf_Kind.self)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(terminal: terminal, id: id) }
    }
    // 原子「快照 + 订阅」：hub 单次 actor 调用内完成（open/subscribe 分两跳的
    // 间隙里 poll 到的增量会 emit 给零个 listener，之后永不再推）
    guard
      let opened = await hub.openAndSubscribe(
        terminal: terminal,
        pid: row.foreground?.pid ?? 0,
        limit: limit,
        listener: { [weak self] event in
          await self?.handle(terminal: terminal, event: event)
        }
      )
    else {
      // jsonl 未落盘（claude 刚起还没说过话）：对齐 bun 的「空会话页」语义——
      // 空快照 + 无订阅（不建 hub entry），客户端可发消息，落盘后重开才有历史
      let (emptyStream, _) = AsyncStream.makeStream(of: Herdr_Chat_V1_ChatEvent.OneOf_Kind.self)
      return ChatSubscription(
        snapshot: .with {
          $0.messages = []
          $0.more = false
        },
        events: CancellableEventStream(stream: emptyStream) {}
      )
    }
    subscribers[terminal, default: [:]][id] = Subscriber(
      continuation: continuation,
      limit: limit,
      dropHub: opened.drop
    )
    return ChatSubscription(
      snapshot: .with {
        $0.messages = opened.page.messages.map(toProto)
        $0.more = opened.page.hasMore
      },
      events: CancellableEventStream(stream: stream) { continuation.finish() }
    )
  }

  public func history(
    terminal: String, before: String, limit: Int
  ) async throws -> Herdr_Chat_V1_HistoryReply? {
    // 终端不存在 → nil（服务层 NOT_FOUND）；存在但会话未打开/未落盘 →
    // INVALID_ARGUMENT（对齐 bun「会话未打开」bad_request，而非误报终端不存在）
    guard await hc.get(terminal) != nil else { return nil }
    guard let page = await hub.history(terminal: terminal, before: before, limit: limit) else {
      throw RPCError(code: .invalidArgument, message: "会话未打开: \(terminal)")
    }
    return .with {
      $0.messages = page.messages.map(toProto)
      $0.more = page.hasMore
    }
  }

  public func send(terminal: String, text: String) async throws {
    try await forwardToHc(
      terminal: terminal, method: "terminal.send", failPrefix: "hc send",
      params: ["terminal": .string(terminal), "text": .string(text)]
    )
  }

  public func interrupt(terminal: String) async throws {
    try await forwardToHc(
      terminal: terminal, method: "terminal.interrupt", failPrefix: "hc interrupt",
      params: ["terminal": .string(terminal)]
    )
  }

  public func answerPrompt(terminal: String, keys: [String]) async throws {
    try await forwardToHc(
      terminal: terminal, method: "terminal.keys", failPrefix: "hc keys",
      params: ["terminal": .string(terminal), "keys": .array(keys.map { .string($0) })]
    )
  }

  /// 写路径统一透传（对齐 bun forwardToHc）：requireAgent 两档错误 →
  /// noSuchTerminal / notAnAgent（查的是本地终端表，不发 RPC——表空即 hc 未连时
  /// 同 bun 一样按 NOT_FOUND，不会是 UNAVAILABLE）；hc 请求失败（断线或 JSON-RPC
  /// 错误）→ UNAVAILABLE，message 前缀带方法来源（bun 的 send_failed /
  /// hc_unavailable 合并档）。取消重抛见 HcClient.passthrough。
  private func forwardToHc(
    terminal: String, method: String, failPrefix: String, params: HcJSON
  ) async throws {
    guard let row = await hc.get(terminal) else { throw ChatSourceError.noSuchTerminal(terminal) }
    guard row.status != nil else { throw ChatSourceError.notAnAgent(terminal) }
    try await hc.passthrough(method, params: params, failPrefix: failPrefix)
  }

  // MARK: - 内部

  private func handle(terminal: String, event: HubEvent) async {
    switch event {
    case .append(let m):
      broadcast(terminal, .append(toProto(m)))
    case .update(let m):
      broadcast(terminal, .update(toProto(m)))
    case .reset(let fresh):
      // reset 事件自带新会话全量（ChatHub 已换好 reader）：同步广播 reset + 新快照，
      // 中间无挂起点，并发事件插不进来（01 契约：reset 后同流推按订阅 limit 截断的快照）
      broadcast(terminal, .reset(Herdr_Chat_V1_ChatReset()))
      for subscriber in (subscribers[terminal] ?? [:]).values {
        let taken = subscriber.limit > 0 ? fresh.suffix(subscriber.limit) : fresh[...]
        subscriber.continuation.yield(
          .snapshot(.with {
            $0.messages = taken.map(toProto)
            $0.more = taken.count < fresh.count
          })
        )
      }
    }
  }

  private func broadcast(_ terminal: String, _ event: Herdr_Chat_V1_ChatEvent.OneOf_Kind) {
    for subscriber in (subscribers[terminal] ?? [:]).values {
      subscriber.continuation.yield(event)
    }
  }

  private func drop(terminal: String, id: UUID) {
    if let subscriber = subscribers[terminal]?[id] {
      Task { await subscriber.dropHub() }
    }
    subscribers[terminal]?[id] = nil
    if subscribers[terminal]?.isEmpty == true {
      subscribers[terminal] = nil
    }
  }
}
