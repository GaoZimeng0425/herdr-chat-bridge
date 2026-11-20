import Foundation
import HerdrBridgeKitProto

/// 会话数据后端 seam。
/// 01 为内存假实现（``InMemoryChatSource``）；02/03 票换成真 ChatHub
/// （resolveSession → TranscriptReader → normalize，快照与增量同源）。
public protocol ChatSource: Sendable {
  /// 打开会话：原子地取快照（已按 limit 截断，带 more）并订阅增量。
  /// 消费方释放流或调用 cancel() = 退订（真实现里最后一个订阅者离开即拆 reader）。
  /// 返回 nil = 无此终端；终端在但非 agent 抛 ``ChatSourceError/notAnAgent``（04 票
  /// 对齐 bun requireAgent 的两档错误；服务层映射 NOT_FOUND / FAILED_PRECONDITION）。
  func open(terminal: String, limit: Int) async throws -> ChatSubscription?

  /// 往上翻页。before = 客户端持有的最旧消息 id；空串 = 取最新一页。
  /// 返回 nil = 无此终端；会话未打开等可抛错（服务层映射状态码）。
  func history(terminal: String, before: String, limit: Int) async throws -> Herdr_Chat_V1_HistoryReply?

  /// 发一句话（04 票起真实现透传 hc terminal.send；假源只记账）。
  func send(terminal: String, text: String) async throws

  /// 打断（04 票起真实现透传 hc terminal.interrupt）。
  func interrupt(terminal: String) async throws

  /// 回答确认卡（04 票起真实现透传 hc terminal.keys）。
  func answerPrompt(terminal: String, keys: [String]) async throws
}

/// open() 的原子产物：先落快照、后消费事件流。
public struct ChatSubscription: Sendable {
  public let snapshot: Herdr_Chat_V1_ChatSnapshot
  public let events: CancellableEventStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>

  public init(
    snapshot: Herdr_Chat_V1_ChatSnapshot,
    events: CancellableEventStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>
  ) {
    self.snapshot = snapshot
    self.events = events
  }
}

/// 数据源错误 → gRPC 状态码映射（服务层做；Chat/Agent 两个 source 共用）。
/// 对照 WS v1.1 的 ack error code 清单：no_such_terminal / not_an_agent /
/// hc_unavailable / send_failed / bad_request（后三者由 RPCError 直接表达）。
public enum ChatSourceError: Error, Equatable, Sendable {
  case noSuchTerminal(String)
  case notAnAgent(String)
}

/// 内存假会话源：loopback 测试用。append/update/reset/prompt 是测试驱动口，
/// 对应真实现里 TranscriptReader 的增量产出与 hc blocked 事件。
public actor InMemoryChatSource: ChatSource {
  /// 一个订阅：续流句柄 + 该订阅的快照窗口（reset 后的新快照按同参截断）。
  private struct Subscriber {
    let continuation: AsyncStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>.Continuation
    let limit: Int
  }

  private var messages: [String: [Herdr_Chat_V1_ChatMessage]] = [:]
  private var subscribers: [String: [UUID: Subscriber]] = [:]

  /// 写路径记账（断言透传用；02/04 换真 hc 后由那边的事件对账）。
  public private(set) var sentTexts: [String: [String]] = [:]
  public private(set) var interrupted: [String] = []
  public private(set) var answeredPrompts: [String: [String]] = [:]

  public init() {}

  /// 预置一个会话的全量消息（旧 → 新）。
  public func seed(terminal: String, messages: [Herdr_Chat_V1_ChatMessage]) {
    self.messages[terminal] = messages
  }

  public func open(terminal: String, limit: Int) async -> ChatSubscription? {
    guard let all = messages[terminal] else { return nil }
    let snapshot = Herdr_Chat_V1_ChatSnapshot.with {
      let taken = limit > 0 ? all.suffix(limit) : all[...]
      $0.messages = Array(taken)
      $0.more = taken.count < all.count
    }
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: Herdr_Chat_V1_ChatEvent.OneOf_Kind.self
    )
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(terminal: terminal, id: id) }
    }
    subscribers[terminal, default: [:]][id] = Subscriber(
      continuation: continuation,
      limit: limit
    )
    let events = CancellableEventStream(stream: stream) { continuation.finish() }
    return ChatSubscription(snapshot: snapshot, events: events)
  }

  public func history(
    terminal: String, before: String, limit: Int
  ) async throws -> Herdr_Chat_V1_HistoryReply? {
    guard let all = messages[terminal] else { return nil }
    // all 旧 → 新；before 为空 = 最新一页
    let older: ArraySlice<Herdr_Chat_V1_ChatMessage>
    if let cursor = all.firstIndex(where: { $0.id == before }) {
      older = all[..<cursor]
    } else if before.isEmpty {
      older = all[...]
    } else {
      older = []  // 游标不在本会话（已过期）：按空页处理，客户端以快照重建
    }
    let page = limit > 0 ? older.suffix(limit) : older[...]
    return Herdr_Chat_V1_HistoryReply.with {
      $0.messages = Array(page)
      $0.more = page.count < older.count
    }
  }

  public func send(terminal: String, text: String) async throws {
    guard messages[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    sentTexts[terminal, default: []].append(text)
  }

  public func interrupt(terminal: String) async throws {
    guard messages[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    interrupted.append(terminal)
  }

  public func answerPrompt(terminal: String, keys: [String]) async throws {
    guard messages[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    answeredPrompts[terminal, default: []].append(contentsOf: keys)
  }

  /// 新消息 → append 事件。
  public func append(terminal: String, message: Herdr_Chat_V1_ChatMessage) {
    var list = messages[terminal] ?? []
    list.append(message)
    messages[terminal] = list
    broadcast(terminal, .append(message))
  }

  /// 已有消息追加内容/工具结果：按 id 整条覆盖 → update 事件。
  public func update(terminal: String, message: Herdr_Chat_V1_ChatMessage) {
    guard var list = messages[terminal] else { return }
    guard let i = list.firstIndex(where: { $0.id == message.id }) else { return }
    list[i] = message
    messages[terminal] = list
    broadcast(terminal, .update(message))
  }

  /// 会话切换（/clear、/resume）：reset 事件后立刻在同一条流上推新快照——
  /// 按各订阅的 OpenRequest.limit 同参截断（/resume 长会话不会全量首推），more 同语义。
  public func reset(terminal: String, newMessages: [Herdr_Chat_V1_ChatMessage]) {
    messages[terminal] = newMessages
    broadcast(terminal, .reset(Herdr_Chat_V1_ChatReset()))
    for subscriber in subscribers[terminal]?.values ?? [:].values {
      let taken = subscriber.limit > 0 ? newMessages.suffix(subscriber.limit) : newMessages[...]
      subscriber.continuation.yield(
        .snapshot(
          Herdr_Chat_V1_ChatSnapshot.with {
            $0.messages = Array(taken)
            $0.more = taken.count < newMessages.count
          }
        )
      )
    }
  }

  /// agent 进入 blocked：推 prompt 事件（确认卡片）。
  public func prompt(
    terminal: String, screen: String, options: [Herdr_Chat_V1_PromptOption]
  ) {
    broadcast(
      terminal,
      .prompt(.with { $0.screen = screen; $0.options = options })
    )
  }

  private func broadcast(_ terminal: String, _ event: Herdr_Chat_V1_ChatEvent.OneOf_Kind) {
    for subscriber in subscribers[terminal]?.values ?? [:].values {
      subscriber.continuation.yield(event)
    }
  }

  private func drop(terminal: String, id: UUID) {
    subscribers[terminal]?[id] = nil
    if subscribers[terminal]?.isEmpty == true {
      subscribers[terminal] = nil
    }
  }
}
