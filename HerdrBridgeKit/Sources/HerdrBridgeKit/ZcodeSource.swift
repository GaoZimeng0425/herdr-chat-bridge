import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// AgentSource 的 ZCode 实现（zcode-agent 票 02）：会话库只读快照。
/// 02 票为纯快照源——subscribe() 返回空流（03 票上 sequence 轮询增量），
/// setLabel 返回 nil（zcode db 只读，label 持久化没设计，服务层报 NOT_FOUND）。
/// schema 不认识/库打不开 → 源自禁用（快照变空 + ``disabledReason`` + log 一次），
/// Claude 侧零影响（US12）。
public actor ZcodeAgentSource: AgentSource {

  public private(set) var disabledReason: String?

  private let db: ZcodeDb
  private let now: @Sendable () -> Int64
  private let log: @Sendable (String) -> Void
  private var notified = false

  public init(
    dbPath: String = ZcodeDb.defaultPath(),
    now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.db = ZcodeDb(path: dbPath)
    self.now = now
    self.log = log
  }

  public func snapshot() async -> AgentView {
    do {
      let nowMs = now()
      let sessions = try db.activeSessions(nowMs: nowMs)
      let presence = try db.presenceSessionIds()
      let signals = try db.lastMessageSignals()
      let turns = try db.userMessageCounts(sessionIds: sessions.map(\.id))
      let agents = sessions.map { session -> Herdr_Chat_V1_Agent in
        let signal = signals[session.id]
        let state = deriveZcodeState(
          presence: presence.contains(session.id),
          turnInFlight: zcodeTurnInFlight(lastRole: signal?.role, lastFinish: signal?.finish),
          lastOutcome: session.lastOutcome
        )
        return toZcodeAgent(session, state: state, turnCount: turns[session.id] ?? 0)
      }
      let spaces = zcodeSpaces(
        agents.map { ($0.space, $0.state) }
      )
      disabledReason = nil
      notified = false  // 恢复后复位：下次禁用（可能是新原因）再通知一次
      return AgentView(agents: agents, spaces: spaces)
    } catch let error as ZcodeSchemaError {
      disable(error)
      return AgentView(agents: [], spaces: [])
    } catch {
      disable(ZcodeSchemaError("读取失败: \(error)"))
      return AgentView(agents: [], spaces: [])
    }
  }

  public func subscribe() async -> CancellableEventStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind> {
    let (stream, continuation) = AsyncStream.makeStream(
      of: Herdr_Chat_V1_AgentEvent.OneOf_Kind.self
    )
    continuation.finish()
    return CancellableEventStream(stream: stream) {}
  }

  public func setLabel(
    terminal: String, labels: [String: String]
  ) async throws -> Herdr_Chat_V1_Agent? {
    nil
  }

  /// 禁用状态可见性（菜单栏通知/测试断言用）：原因只在变化时 log 一次，
  /// 恢复也记一行（升级后自动恢复的观测点）。
  private func disable(_ error: ZcodeSchemaError) {
    let detail = "zcode 源已禁用: \(error.detail)"
    if disabledReason != error.detail {
      disabledReason = error.detail
      if !notified {
        log(detail)
        notified = true
      }
    }
  }
}

/// ChatSource 的 ZCode 实现（票 02 读路径）：open/history 全量查库出快照，
/// 事件流为空（03 票增量）；写路径未实现（04 票 `-p --resume`），UNIMPLEMENTED。
public actor ZcodeChatSource: ChatSource {

  private let db: ZcodeDb
  private let log: @Sendable (String) -> Void

  public init(
    dbPath: String = ZcodeDb.defaultPath(),
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.db = ZcodeDb(path: dbPath)
    self.log = log
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    // 库打不开（schema 守卫）按「无此会话」处理：源已禁用，路由层落到 NOT_FOUND
    guard (try? db.session(id: terminal)) != nil else { return nil }
    let page = readPage(sessionId: terminal, before: nil, limit: limit)
    let parts = readParts(for: page.messages)
    let messages = normalizeZcodeMessages(page.messages, partsByMessage: parts, terminal: terminal)
    let (stream, continuation) = AsyncStream.makeStream(of: Herdr_Chat_V1_ChatEvent.OneOf_Kind.self)
    continuation.finish()
    return ChatSubscription(
      snapshot: .with {
        $0.messages = messages.map(zcodeToProto)
        $0.more = page.hasMore
      },
      events: CancellableEventStream(stream: stream) {}
    )
  }

  public func history(
    terminal: String, before: String, limit: Int
  ) async throws -> Herdr_Chat_V1_HistoryReply? {
    guard (try? db.session(id: terminal)) != nil else { return nil }
    let beforeId = before.isEmpty ? nil : before
    let page = readPage(sessionId: terminal, before: beforeId, limit: limit)
    let parts = readParts(for: page.messages)
    let messages = normalizeZcodeMessages(page.messages, partsByMessage: parts, terminal: terminal)
    return .with {
      $0.messages = messages.map(zcodeToProto)
      $0.more = page.hasMore
    }
  }

  /// 会话在但读取失败（BUSY/CORRUPT…）→ 空页 + log 一行（「按 id 查得到但快照
  /// 0 条」的故障签名要可见，不静默；语义上仍返回空让客户端拿到一致视图）。
  private func readPage(
    sessionId: String, before: String?, limit: Int
  ) -> (messages: [ZcMessageRow], hasMore: Bool) {
    do {
      return try db.messagePage(sessionId: sessionId, beforeMessageId: before, limit: limit)
    } catch {
      log("zcode 会话读取失败(\(sessionId)): \(error)")
      return (messages: [], hasMore: false)
    }
  }

  private func readParts(for messages: [ZcMessageRow]) -> [String: [ZcPartRow]] {
    do {
      return try db.parts(messageIds: messages.map(\.id))
    } catch {
      log("zcode parts 读取失败: \(error)")
      return [:]
    }
  }

  public func send(terminal: String, text: String) async throws {
    throw writeUnsupported()
  }

  public func interrupt(terminal: String) async throws {
    throw writeUnsupported()
  }

  public func answerPrompt(terminal: String, keys: [String]) async throws {
    throw writeUnsupported()
  }

  private func writeUnsupported() -> RPCError {
    RPCError(code: .unimplemented, message: "zcode 写路径未实现（zcode-agent 04 票）")
  }
}

/// zcode 会话消息的 proto 映射（source 字段与 hc 的 ``toProto(_:)`` 分叉点）。
private func zcodeToProto(_ m: ChatMsg) -> Herdr_Chat_V1_ChatMessage {
  var proto = toProto(m)
  proto.source = .zcode
  return proto
}
