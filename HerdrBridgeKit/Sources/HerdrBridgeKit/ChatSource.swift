import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话数据后端 seam。
/// 内存假实现 ``InMemoryChatSource``（契约测试）；真实现 ``HcChatSource``
/// （查询当场读文件；Open 流 = 一次快照 + 之后的确认卡事件）。
public protocol ChatSource: Sendable {
  /// 打开会话：原子地取快照（已按 limit 截断，带 more）并订阅之后的事件。
  /// 消费方释放流或调用 cancel() = 退订（真实现里退掉这条流的确认卡订阅）。
  /// 返回 nil = 无此终端；终端在但非 agent 抛 ``ChatSourceError/notAnAgent``（04 票
  /// 对齐 bun requireAgent 的两档错误；服务层映射 NOT_FOUND / FAILED_PRECONDITION）。
  func open(terminal: String, limit: Int) async throws -> ChatSubscription?

  /// 打开会话·新消息模型（message-model 02）：原子地取整串（投影层算好、按 limit 取最后几条，带 more）并订阅之后的
  /// 确认卡事件。nil / 抛错的两档同 `open`。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func openProjected(terminal: String, limit: Int) async throws -> ProjectedSubscription?

  /// 往上翻页。before = 快照或上一页给的不透明游标；空串 = 取最新一页。
  /// 返回 nil = 无此终端；游标失效抛 FAILED_PRECONDITION（message 前缀 `cursor_expired`），
  /// 会话未落盘等其他错误同样以 RPCError 抛出。
  func history(terminal: String, before: String, limit: Int) async throws -> Bridge_V1_HistoryReply?

  /// 往上翻页·新消息模型（message-model 07）：整串里编号 `before` 那条之前的至多 `limit` 条，取自开着的 OpenProjected 流
  /// 常驻内存的整投影。nil = 无此终端；非 agent 抛 `notAnAgent`；编号对不上（会话已换号、没有开着的新路流）抛
  /// FAILED_PRECONDITION（`cursor_expired`，客户端重开 = 重发整串）。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func historyProjected(terminal: String, before: String, limit: Int) async throws -> Bridge_V1_ProjectedHistoryReply?

  /// 按引用取图·新消息模型（message-model 08）：从这个终端上开着的 OpenProjected 流所读的会话文件里取出引用的那张图。
  /// nil = 无此终端；非 agent 抛 `notAnAgent`；引用失效（会话已换号、没有开着的新路流、那一行 / 那一块不在或不是图片）抛
  /// FAILED_PRECONDITION（`image_unavailable`）。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply?

  /// 发一句话（04 票起真实现透传 hc terminal.send；假源只记账）。
  func send(terminal: String, text: String) async throws

  /// 打断（04 票起真实现透传 hc terminal.interrupt）。
  func interrupt(terminal: String) async throws

  /// 按 requestId 回答确认卡（stateless-bridge 10：真实现交给挂起审批表，翻译成 hook decision）。
  /// 该确认已结束或未知 → RPCError ABORTED；载荷缺失或不符 → INVALID_ARGUMENT。
  func answerPrompt(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws

  /// 读终端屏幕原文（stateless-bridge 12：真实现透传 hc terminal.read）。
  /// 错误同 send：无此终端 / 非 agent / hc 失败（UNAVAILABLE）。
  func readScreen(terminal: String, lines: Int) async throws -> String

  /// 会话信息（session-info 02）：会话文件里算得出的几项。nil = 无此终端；非 agent 抛
  /// ``ChatSourceError/notAnAgent``；会话未落盘回全空。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func sessionInfo(terminal: String) async throws -> Bridge_V1_SessionInfoReply?
}

/// open() 的原子产物：先落快照、后消费事件流。
public struct ChatSubscription: Sendable {
  public let snapshot: Bridge_V1_ChatSnapshot
  public let events: CancellableEventStream<Bridge_V1_ChatEvent.OneOf_Kind>

  public init(
    snapshot: Bridge_V1_ChatSnapshot,
    events: CancellableEventStream<Bridge_V1_ChatEvent.OneOf_Kind>
  ) {
    self.snapshot = snapshot
    self.events = events
  }
}

/// openProjected() 的原子产物：先落整串、后消费事件流。
public struct ProjectedSubscription: Sendable {
  public let list: Bridge_V1_ProjectedList
  public let events: CancellableEventStream<Bridge_V1_ProjectedEvent.OneOf_Kind>

  public init(list: Bridge_V1_ProjectedList, events: CancellableEventStream<Bridge_V1_ProjectedEvent.OneOf_Kind>) {
    self.list = list
    self.events = events
  }
}

extension ChatSource {
  public func openProjected(terminal: String, limit: Int) async throws -> ProjectedSubscription? {
    throw RPCError(code: .unimplemented, message: "openProjected: 这个会话源不提供新消息模型")
  }

  public func historyProjected(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_ProjectedHistoryReply? {
    throw RPCError(code: .unimplemented, message: "historyProjected: 这个会话源不提供新消息模型")
  }

  public func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    throw RPCError(code: .unimplemented, message: "imageProjected: 这个会话源不提供新消息模型")
  }

  public func sessionInfo(terminal: String) async throws -> Bridge_V1_SessionInfoReply? {
    throw RPCError(code: .unimplemented, message: "sessionInfo: 这个会话源不提供会话信息")
  }
}

/// 数据源错误 → gRPC 状态码映射（服务层做；Chat/Agent 两个 source 共用）。
/// 对照 WS v1.1 的 ack error code 清单：no_such_terminal / not_an_agent /
/// hc_unavailable / send_failed / bad_request（后三者由 RPCError 直接表达）。
public enum ChatSourceError: Error, Equatable, Sendable {
  case noSuchTerminal(String)
  case notAnAgent(String)
}

/// 内存假会话源：loopback 测试用。append/update/reset/prompt/live 是测试驱动口，
/// 对应协议里的内容事件（真实现里实时内容来自实时会话台 ``LiveSessions``，其余来自挂起审批表的
/// prompt 生命周期）。
public actor InMemoryChatSource: ChatSource {
  /// 一个订阅：续流句柄 + 该订阅的快照窗口（reset 后的新快照按同参截断）。
  private struct Subscriber {
    let continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
    let limit: Int
  }

  private var messages: [String: [Bridge_V1_ChatMessage]] = [:]
  /// Mods 已报到的终端：快照的 mods_connected 从这里取（真实现取自实时会话台）。
  private var modsReportedTerminals: Set<String> = []
  private var subscribers: [String: [UUID: Subscriber]] = [:]

  /// 写路径记账（断言透传用；02/04 换真 hc 后由那边的事件对账）。
  public private(set) var sentTexts: [String: [String]] = [:]
  public private(set) var interrupted: [String] = []
  /// 读屏返回的屏幕（测试经 ``setScreen(terminal:_:)`` 预置）。
  public private(set) var screens: [String: String] = [:]
  /// 作答记账：terminal → (requestId, 作答载荷)。
  public private(set) var answeredPrompts: [String: [(requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?)]] = [:]

  public init() {}

  /// 预置一个会话的全量消息（旧 → 新）；modsConnected = 这条会话的快照标不标「Mods 已报到」。
  public func seed(
    terminal: String, messages: [Bridge_V1_ChatMessage], modsConnected: Bool = false
  ) {
    self.messages[terminal] = messages
    if modsConnected {
      modsReportedTerminals.insert(terminal)
    } else {
      modsReportedTerminals.remove(terminal)
    }
  }

  public func open(terminal: String, limit: Int) async -> ChatSubscription? {
    guard let all = messages[terminal] else { return nil }
    let snapshot = Self.snapshot(all, limit: limit, modsConnected: modsReportedTerminals.contains(terminal))
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(
      of: Bridge_V1_ChatEvent.OneOf_Kind.self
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
  ) async throws -> Bridge_V1_HistoryReply? {
    guard let all = messages[terminal] else { return nil }
    // all 旧 → 新；假源的游标就是「该页最旧消息 id」（对客户端仍不透明）；空 = 最新一页
    let older: ArraySlice<Bridge_V1_ChatMessage>
    if before.isEmpty {
      older = all[...]
    } else if let cursor = all.firstIndex(where: { $0.id == before }) {
      older = all[..<cursor]
    } else {
      throw RPCError(code: .failedPrecondition, message: "cursor_expired: 游标失效")
    }
    let page = limit > 0 ? older.suffix(limit) : older[...]
    return Bridge_V1_HistoryReply.with {
      $0.messages = Array(page)
      $0.more = page.count < older.count
      $0.before = $0.more ? (page.first?.id ?? "") : ""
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

  public func answerPrompt(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    guard messages[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    answeredPrompts[terminal, default: []].append((requestId, answer))
  }

  public func setScreen(terminal: String, _ screen: String) {
    screens[terminal] = screen
  }

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    guard messages[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    return screens[terminal] ?? ""
  }

  /// 新消息 → append 事件。
  public func append(terminal: String, message: Bridge_V1_ChatMessage) {
    var list = messages[terminal] ?? []
    list.append(message)
    messages[terminal] = list
    broadcast(terminal, .append(message))
  }

  /// 已有消息追加内容/工具结果：按 id 整条覆盖 → update 事件。
  public func update(terminal: String, message: Bridge_V1_ChatMessage) {
    guard var list = messages[terminal] else { return }
    guard let i = list.firstIndex(where: { $0.id == message.id }) else { return }
    list[i] = message
    messages[terminal] = list
    broadcast(terminal, .update(message))
  }

  /// 实时内容（进行中的块、落盘取代、这一轮结束……）：原样推给开着的流。
  public func live(terminal: String, _ event: Bridge_V1_ChatLive) {
    broadcast(terminal, .live(event))
  }

  /// 会话切换（/clear、/resume）：reset 事件后立刻在同一条流上推新快照——
  /// 按各订阅的 OpenRequest.limit 同参截断（/resume 长会话不会全量首推），more 同语义。
  public func reset(terminal: String, newMessages: [Bridge_V1_ChatMessage]) {
    messages[terminal] = newMessages
    broadcast(terminal, .reset(Bridge_V1_ChatReset()))
    for subscriber in subscribers[terminal]?.values ?? [:].values {
      subscriber.continuation.yield(
        .snapshot(Self.snapshot(newMessages, limit: subscriber.limit, modsConnected: modsReportedTerminals.contains(terminal)))
      )
    }
  }

  private static func snapshot(
    _ all: [Bridge_V1_ChatMessage], limit: Int, modsConnected: Bool
  ) -> Bridge_V1_ChatSnapshot {
    let taken = limit > 0 ? all.suffix(limit) : all[...]
    return .with {
      $0.messages = Array(taken)
      $0.more = taken.count < all.count
      $0.before = $0.more ? (taken.first?.id ?? "") : ""
      $0.modsConnected = modsConnected
    }
  }

  /// 出现一个待确认：推 prompt.shown。
  public func prompt(terminal: String, _ prompt: Bridge_V1_ChatPrompt) {
    broadcast(terminal, .prompt(prompt))
  }

  /// 确认结束：推 prompt.resolved。
  public func resolve(terminal: String, requestId: String, outcome: Bridge_V1_PromptOutcome) {
    broadcast(terminal, .resolved(.with { $0.requestID = requestId; $0.outcome = outcome }))
  }

  private func broadcast(_ terminal: String, _ event: Bridge_V1_ChatEvent.OneOf_Kind) {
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
