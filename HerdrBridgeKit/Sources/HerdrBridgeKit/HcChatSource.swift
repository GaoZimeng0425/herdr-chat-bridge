import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话读取参数（Open 的快照与 History 的当场查询共用）。
public struct TranscriptOptions: Sendable {
  /// Claude 的配置目录（默认 `~/.claude`）；测试用临时目录。
  public var claudeDir: URL?

  public init(claudeDir: URL? = nil) {
    self.claudeDir = claudeDir
  }
}

/// ChatSource 的真 hc 实现：hc 终端表查 pid → Claude 会话文件。
///
/// 查询即算（stateless-bridge 03）：Open 的快照与 History 都是当场读文件、算完即弃。打开时整读一次
/// 出快照（定时看文件已随 mods-live-channel 票 08 删除）；之后的实时内容来自实时会话台
/// （``LiveSessions``，mods-live-channel 02）：快照后面紧跟重放，再是增量；这条流上另有确认卡事件。
/// 会话切换（票 10）时实时会话台推 reset，这里重读新会话的快照接着推（同一条流，客户端无需重开）。
/// 本类型不持有任何每终端、每订阅的共享状态，只有一个开着的确认卡订阅的计数
/// （``promptSubscriberCount``，internal，业务逻辑不读）。写路径 send/interrupt 透传 hc；确认卡的
/// 生命周期与作答归挂起审批表（``PendingApprovals``，stateless-bridge 10）。
public actor HcChatSource: ChatSource {

  private let hc: HcClient
  private let options: TranscriptOptions
  private let approvals: PendingApprovals
  /// 实时会话台：Mods 的上报在这里按会话号存着，Open 流从它订阅。宿主（mac app）自己建一台、同时交给
  /// 上报入口；不传就用默认的一台（没东西往里喂，会话就只有历史）。
  let live: LiveSessions
  /// 还开着的确认卡订阅数。internal，只为让测试断言「客户端取消流后这条流的订阅确实退了」；业务逻辑不读。
  var promptSubscriberCount: Int {
    get async { await approvals.subscriberCount }
  }

  public init(
    hc: HcClient, options: TranscriptOptions = TranscriptOptions(),
    approvals: PendingApprovals = PendingApprovals(), live: LiveSessions? = nil
  ) {
    self.hc = hc
    self.options = options
    self.approvals = approvals
    self.live = live ?? LiveSessions(hc: hc, options: .init(claudeDir: options.claudeDir))
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    // 不在表 → nil（NOT_FOUND）；在表但非 agent（HcTerminal.isAgent）→ notAnAgent
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    // 快照当场算：整读一次会话文件取最后 limit 条（会话或文件还没落盘 = 空快照）。大会话要读
    // 两秒，挪出这个 actor：读的时候发送、打断、别的流不被挡住。读不下去就报错，
    // 不把半截会话当完整快照给出去
    let (session, all) = try await read(row, terminal: terminal)
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    let failure = StreamFailure { continuation.finish() }
    // 实时内容：快照读的是文件，文件比 Mods 的上报晚写。订阅是原子的一拍——记下这条流已有哪些编号，
    // 快照里没有的已完成消息和进行中的块在同一拍里排进事件流，之后到的才是增量（服务层先写快照、再转事件）
    let live = self.live
    let liveId = UUID()
    let connected = await live.subscribe(
      sessionId: session?.sessionId, terminal: terminal, knownIds: all.messages.map(\.id), id: liveId,
      continuation: continuation,
      reopen: reopener(terminal: terminal, limit: limit, continuation: continuation, failure: failure))
    var snapshot = Self.snapshot(all, session: session?.sessionId ?? "", limit: limit)
    snapshot.modsConnected = connected
    // 快照与重放之后补推仍挂起的 prompt.shown
    let dropPrompts = await approvals.subscribe(terminal: terminal) { continuation.yield($0) }
    continuation.onTermination = { _ in
      Task {
        await dropPrompts()
        await live.unsubscribe(terminal: terminal, id: liveId)
      }
    }
    return ChatSubscription(
      snapshot: snapshot,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() }
    )
  }

  /// 会话切换后重开（票 10）：实时会话台已给这条流推了 reset、退了旧会话的订阅；这里照打开时的做法
  /// 读新会话的快照，经实时会话台排进流（快照 + 重放 + 订阅同一拍）。读不下去就以
  /// `read_transcript_failed` 结束这条流，手机按出错重开；终端已不是 agent 了也结束（重开时得到 NOT_FOUND 等）。
  private nonisolated func reopener(
    terminal: String, limit: Int, continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation,
    failure: StreamFailure
  ) -> @Sendable (UUID) -> Void {
    { [weak self] id in
      Task { await self?.reopen(terminal: terminal, limit: limit, id: id, continuation: continuation, failure: failure) }
    }
  }

  private func reopen(
    terminal: String, limit: Int, id: UUID, continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation,
    failure: StreamFailure
  ) async {
    guard let row = await hc.get(terminal), row.isAgent else {
      failure.fail(RPCError(code: .unavailable, message: "session_switched: 终端 \(terminal) 已不是 agent，请重新打开"))
      return
    }
    do {
      let (session, all) = try await read(row, terminal: terminal)
      await live.subscribe(
        sessionId: session?.sessionId, terminal: terminal, knownIds: all.messages.map(\.id),
        snapshot: Self.snapshot(all, session: session?.sessionId ?? "", limit: limit), id: id,
        continuation: continuation,
        reopen: reopener(terminal: terminal, limit: limit, continuation: continuation, failure: failure))
    } catch {
      failure.fail(error as? RPCError ?? RPCError(code: .unavailable, message: "read_transcript_failed: \(error)"))
    }
  }

  /// 查这个终端此刻的会话、整读它的会话文件。读不下去 → UNAVAILABLE（`read_transcript_failed`）。
  private func read(_ row: HcTerminal, terminal: String) async throws -> (ResolvedSession?, IndexedTranscript) {
    let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir)
    do {
      return (session, try await Self.readSnapshot(session: session, terminal: terminal))
    } catch {
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
  }

  /// nonisolated async：在并发执行器上跑而不是在这个 actor 上，调用方等它的时候这个 actor 照常处理别的请求。
  nonisolated private static func readSnapshot(
    session: ResolvedSession?, terminal: String
  ) async throws -> IndexedTranscript {
    try session?.transcriptPath.map { try readWholeTranscript(path: $0.path, terminal: terminal) } ?? .empty
  }

  /// 往上翻页：从游标（空 = 文件末尾）往前按块读一页，算完即弃，不碰打开时那次整读。
  /// 游标属于某个会话：sessionId 不符、偏移越界或不在行首（文件被截断重写）→ 游标失效。
  public func history(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_HistoryReply? {
    // 终端不存在 → nil（NOT_FOUND）；存在但会话文件未落盘 → INVALID_ARGUMENT
    guard let row = await hc.get(terminal) else { return nil }
    guard
      let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir),
      let path = session.transcriptPath
    else {
      throw RPCError(code: .invalidArgument, message: "会话未落盘: \(terminal)")
    }
    let end: Int
    if before.isEmpty {
      end = fileSize(path)
    } else {
      guard
        let cursor = HistoryCursor(encoded: before),
        cursor.sessionId == session.sessionId,
        isLineStart(cursor.offset, in: path)
      else {
        throw RPCError(code: .failedPrecondition, message: "cursor_expired: 游标失效（会话已切换或被重写），请重新打开会话")
      }
      end = cursor.offset
    }
    let page = readPageBackward(path: path, terminal: terminal, end: end, limit: limit)
    return .with {
      $0.messages = page.messages.map(toProto)
      $0.more = page.olderOffset != nil
      $0.before = Self.cursor(session: session.sessionId, offset: page.olderOffset)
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

  public func answerPrompt(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    // 不先查终端表：终端结束时它的确认也已结束，作答该得「已被处理」（ABORTED）而不是 NOT_FOUND
    try await approvals.answer(terminal: terminal, requestId: requestId, answer: answer)
  }

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    try await requireAgent(terminal)
    return try await hc.readScreen(terminal: terminal, lines: lines)
  }

  /// 写路径统一透传（对齐 bun forwardToHc）：requireAgent 两档错误 →
  /// noSuchTerminal / notAnAgent（查的是本地终端表，不发 RPC——表空即 hc 未连时
  /// 同 bun 一样按 NOT_FOUND，不会是 UNAVAILABLE）；hc 请求失败（断线或 JSON-RPC
  /// 错误）→ UNAVAILABLE，message 前缀带方法来源（bun 的 send_failed /
  /// hc_unavailable 合并档）。取消重抛见 HcClient.passthrough。
  private func forwardToHc(
    terminal: String, method: String, failPrefix: String, params: HcJSON
  ) async throws {
    try await requireAgent(terminal)
    try await hc.passthrough(method, params: params, failPrefix: failPrefix)
  }

  private func requireAgent(_ terminal: String) async throws {
    guard let row = await hc.get(terminal) else { throw ChatSourceError.noSuchTerminal(terminal) }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
  }

  // MARK: - 内部

  /// 更早一页的不透明游标；没有更早（nil）= 空串。
  static func cursor(session: String, offset: Int?) -> String {
    offset.map { HistoryCursor(sessionId: session, offset: $0).encoded } ?? ""
  }

  private func fileSize(_ path: URL) -> Int {
    ((try? FileManager.default.attributesOfItem(atPath: path.path))?[.size] as? NSNumber)?.intValue ?? 0
  }

  /// 按这条流的 limit 截断，附更早一页的游标。
  private static func snapshot(
    _ all: IndexedTranscript, session: String, limit: Int
  ) -> Bridge_V1_ChatSnapshot {
    let page = all.lastPage(limit: limit)
    return .with {
      $0.messages = page.messages.map(toProto)
      $0.more = page.olderOffset != nil
      $0.before = cursor(session: session, offset: page.olderOffset)
    }
  }
}
