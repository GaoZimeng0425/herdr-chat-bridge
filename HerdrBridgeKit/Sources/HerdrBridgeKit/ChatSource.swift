import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话数据后端 seam。
/// 内存假实现 ``InMemoryChatSource``（契约测试）；真实现 ``HcChatSource``
/// （打开会话时整读一次文件算出整份投影，之后靠 Mods 的上报接着长）。
public protocol ChatSource: Sendable {
  /// 打开会话（message-model 02）：原子地取整串（投影层算好、按 limit 取最后几条，带 more）并订阅之后的事件
  /// （四种操作与确认卡）。消费方释放流或调用 cancel() = 退订。
  /// 返回 nil = 无此终端；终端在但非 agent 抛 ``ChatSourceError/notAnAgent``，程序已退出抛 ``ChatSourceError/finished``
  /// （服务层映射 NOT_FOUND / FAILED_PRECONDITION）。
  func openProjected(terminal: String, limit: Int) async throws -> ProjectedSubscription?

  /// 往上翻页（message-model 07）：整串里编号 `before` 那条之前的至多 `limit` 条，取自开着的 OpenProjected 流
  /// 常驻内存的整投影。nil = 无此终端；非 agent 抛 `notAnAgent`；编号对不上（会话已换号、没有开着的流）抛
  /// FAILED_PRECONDITION（`cursor_expired`，客户端重开 = 重发整串）。
  func historyProjected(terminal: String, before: String, limit: Int) async throws -> Bridge_V1_ProjectedHistoryReply?

  /// 按引用取图（message-model 08）：从这个终端上开着的 OpenProjected 流所读的会话文件里取出引用的那张图。
  /// nil = 无此终端；非 agent 抛 `notAnAgent`；引用失效（会话已换号、没有开着的流、那一行 / 那一块不在或不是图片）抛
  /// FAILED_PRECONDITION（`image_unavailable`）。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply?

  /// 按引用取工具调用详情（tool-detail）：从这个终端上开着的 OpenProjected 流所读的会话文件里取出这次调用的详情。
  /// nil = 无此终端；非 agent 抛 `notAnAgent`；拿不到（会话已换号、没有开着的流、调用号不在这条会话里、那两行还没写进
  /// 会话文件）抛 FAILED_PRECONDITION（`tool_unavailable`）。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func toolDetailProjected(terminal: String, toolUseId: String) async throws -> Bridge_V1_ProjectedToolDetailReply?

  /// 发一句话（真实现透传 hc terminal.send；假源只记账）。
  func send(terminal: String, text: String) async throws

  /// 打断（真实现透传 hc terminal.interrupt）。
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

  /// 弹窗里能换成什么（model-effort-picker 03）。默认实现回 UNIMPLEMENTED（内存假源不提供）。
  func switchOptions(terminal: String) async throws -> Bridge_V1_SwitchOptionsReply

  /// 换这个终端上会话的模型 / effort，确认换成才返回（错误见 proto 的 SwitchSetting）。默认实现同上。
  func switchSetting(
    terminal: String, change: Bridge_V1_SwitchSettingRequest.OneOf_Change?
  ) async throws -> Bridge_V1_SwitchSettingReply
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
  public func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    throw RPCError(code: .unimplemented, message: "imageProjected: 这个会话源不提供取图")
  }

  public func toolDetailProjected(terminal: String, toolUseId: String) async throws
    -> Bridge_V1_ProjectedToolDetailReply?
  {
    throw RPCError(code: .unimplemented, message: "toolDetailProjected: 这个会话源不提供工具调用详情")
  }

  public func sessionInfo(terminal: String) async throws -> Bridge_V1_SessionInfoReply? {
    throw RPCError(code: .unimplemented, message: "sessionInfo: 这个会话源不提供会话信息")
  }

  public func switchOptions(terminal: String) async throws -> Bridge_V1_SwitchOptionsReply {
    throw RPCError(code: .unimplemented, message: "switchOptions: 这个会话源不提供切换")
  }

  public func switchSetting(
    terminal: String, change: Bridge_V1_SwitchSettingRequest.OneOf_Change?
  ) async throws -> Bridge_V1_SwitchSettingReply {
    throw RPCError(code: .unimplemented, message: "switchSetting: 这个会话源不提供切换")
  }
}

/// 数据源错误 → gRPC 状态码映射（服务层做；Chat/Agent 两个 source 共用）。
/// 对照 WS v1.1 的 ack error code 清单：no_such_terminal / not_an_agent /
/// hc_unavailable / send_failed / bad_request（后三者由 RPCError 直接表达）。
public enum ChatSourceError: Error, Equatable, Sendable {
  case noSuchTerminal(String)
  case notAnAgent(String)
  /// 终端还在 hc 表里，但里面的程序已经退出（只有 openProjected 区分它；对手机与 notAnAgent 是同一档）。
  case finished(String)
}

/// 内存假会话源：loopback 测试用。appended / updated / liveDelta / liveReset / prompt / resolve 是测试驱动口，
/// 原样推给开着的流（真实现里它们来自投影层与挂起审批表）；`end` 以给定错误结束这个终端上开着的流
/// （真实现里会话切换时以 `session_switched` 结束）。
public actor InMemoryChatSource: ChatSource {
  private struct Subscriber {
    let continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation
    let failure: StreamFailure
  }

  private var entries: [String: [Bridge_V1_ProjectedEntry]] = [:]
  private var subscribers: [String: [UUID: Subscriber]] = [:]

  /// 写路径记账（断言透传用）。
  public private(set) var sentTexts: [String: [String]] = [:]
  public private(set) var interrupted: [String] = []
  /// 读屏返回的屏幕（测试经 ``setScreen(terminal:_:)`` 预置）。
  public private(set) var screens: [String: String] = [:]
  /// 作答记账：terminal → (requestId, 作答载荷)。
  public private(set) var answeredPrompts: [String: [(requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?)]] = [:]

  public init() {}

  /// 预置一个会话的整串（旧 → 新）。
  public func seed(terminal: String, entries: [Bridge_V1_ProjectedEntry]) {
    self.entries[terminal] = entries
  }

  public func openProjected(terminal: String, limit: Int) async -> ProjectedSubscription? {
    guard let all = entries[terminal] else { return nil }
    let taken = limit > 0 ? all.suffix(limit) : all[...]
    let list = Bridge_V1_ProjectedList.with {
      $0.entries = Array(taken)
      $0.more = taken.count < all.count
    }
    let id = UUID()
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    continuation.onTermination = { [weak self] _ in
      Task { await self?.drop(terminal: terminal, id: id) }
    }
    let failure = StreamFailure { continuation.finish() }
    subscribers[terminal, default: [:]][id] = Subscriber(continuation: continuation, failure: failure)
    return ProjectedSubscription(
      list: list, events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  public func historyProjected(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_ProjectedHistoryReply? {
    guard let all = entries[terminal] else { return nil }
    guard let cursor = all.firstIndex(where: { $0.id == before }) else {
      throw RPCError(code: .failedPrecondition, message: "cursor_expired: 编号不在当前会话里")
    }
    let older = all[..<cursor]
    let page = limit > 0 ? older.suffix(limit) : older[...]
    return .with {
      $0.entries = Array(page)
      $0.more = page.count < older.count
    }
  }

  public func send(terminal: String, text: String) async throws {
    guard entries[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    sentTexts[terminal, default: []].append(text)
  }

  public func interrupt(terminal: String) async throws {
    guard entries[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    interrupted.append(terminal)
  }

  public func answerPrompt(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    guard entries[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    answeredPrompts[terminal, default: []].append((requestId, answer))
  }

  public func setScreen(terminal: String, _ screen: String) {
    screens[terminal] = screen
  }

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    guard entries[terminal] != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    return screens[terminal] ?? ""
  }

  /// 历史追加一条 → appended 事件。
  public func append(terminal: String, entry: Bridge_V1_ProjectedEntry) {
    entries[terminal, default: []].append(entry)
    broadcast(terminal, .appended(entry))
  }

  /// 历史按编号改一条 → updated 事件（没有这一条就忽略）。
  public func update(terminal: String, entry: Bridge_V1_ProjectedEntry) {
    guard let i = entries[terminal]?.firstIndex(where: { $0.id == entry.id }) else { return }
    entries[terminal]?[i] = entry
    broadcast(terminal, .updated(entry))
  }

  /// 进行中接字 / 整段重设：原样推给开着的流。
  public func liveDelta(terminal: String, _ delta: Bridge_V1_ProjectedLiveDelta) {
    broadcast(terminal, .liveDelta(delta))
  }

  public func liveReset(terminal: String, _ state: Bridge_V1_ProjectedLiveState) {
    broadcast(terminal, .liveReset(state))
  }

  /// 出现一个待确认：推 prompt.shown。
  public func prompt(terminal: String, _ prompt: Bridge_V1_ChatPrompt) {
    broadcast(terminal, .prompt(prompt))
  }

  /// 确认结束：推 prompt.resolved。
  public func resolve(terminal: String, requestId: String, outcome: Bridge_V1_PromptOutcome) {
    broadcast(terminal, .resolved(.with { $0.requestID = requestId; $0.outcome = outcome }))
  }

  /// 以给定错误结束这个终端上开着的流（会话切换换整串，`entries` 给新会话的整串）。
  public func end(terminal: String, with error: RPCError, entries newEntries: [Bridge_V1_ProjectedEntry]? = nil) {
    if let newEntries { entries[terminal] = newEntries }
    for subscriber in subscribers[terminal]?.values ?? [:].values { subscriber.failure.fail(error) }
  }

  private func broadcast(_ terminal: String, _ event: Bridge_V1_ProjectedEvent.OneOf_Kind) {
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
