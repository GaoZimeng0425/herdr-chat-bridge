import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话读取参数（Open 的快照与 History 的当场查询共用）。
public struct TranscriptOptions: Sendable {
  /// Claude 的配置目录（默认 `~/.claude`）；测试用临时目录。
  public var claudeDir: URL?
  /// 手动压缩后补读会话文件尾部的等法（message-model 06，`CompactionTailReader`）；测试可调短。
  public var compactionTailWaits: [Duration]

  public init(claudeDir: URL? = nil, compactionTailWaits: [Duration] = CompactionTailReader.defaultWaits) {
    self.claudeDir = claudeDir
    self.compactionTailWaits = compactionTailWaits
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
  /// 会话信息的增量进度，按会话文件路径（session-info 02）。并发两次取同一文件时后写的覆盖，两份都对
  private var factsScans: [String: SessionFactsScan] = [:]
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
    let seen = await live.lastSwitch(terminal: terminal)
    let read = try await resolveAndRead(row, terminal: terminal)
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    let open = OpenStream(
      terminal: terminal, limit: limit, id: UUID(), continuation: continuation,
      failure: StreamFailure { continuation.finish() })
    // 实时内容：快照读的是文件，文件比 Mods 的上报晚写。订阅是原子的一拍——记下这条流已有哪些编号，
    // 快照里没有的已完成消息和进行中的块在同一拍里排进事件流，之后到的才是增量（服务层先写快照、再转事件）
    var snapshot = read.snapshot(limit: limit)
    snapshot.modsConnected = await attach(open, to: read, seenSwitch: seen, resending: nil)
    // 快照与重放之后补推仍挂起的 prompt.shown
    let dropPrompts = await approvals.subscribe(terminal: terminal) { continuation.yield($0) }
    let live = self.live
    continuation.onTermination = { _ in
      Task {
        await dropPrompts()
        await live.unsubscribe(terminal: terminal, id: open.id)
      }
    }
    return ChatSubscription(
      snapshot: snapshot,
      events: CancellableEventStream(stream: stream, failure: open.failure) { continuation.finish() }
    )
  }

  /// 新消息模型（message-model 02 / 03）：整读一次会话文件、逐行喂投影层，整串按 limit 取最后几条先给；整份投影跟着
  /// 这条流留在内存（`ProjectedFeed`），Mods 原样转发的行接着 apply，变化（末尾加一条 / 按编号改一条）排在整串后面；
  /// 另有确认卡事件。行的订阅先于读文件登记（读的期间到的行不丢）。终端换了会话 → 以 UNAVAILABLE（`session_switched`）
  /// 结束这条流，手机按出错重开（重开 = 重发整串）。读不下去 → UNAVAILABLE（`read_transcript_failed`），不给半截整串。
  public func openProjected(terminal: String, limit: Int) async throws -> ProjectedSubscription? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir)
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let feed = ProjectedFeed(continuation: continuation)
    let failure = StreamFailure { continuation.finish() }
    let rowsId = UUID()
    let live = self.live
    if let sid = session?.sessionId {
      await live.subscribeProjected(sessionId: sid, terminal: terminal, id: rowsId, .init(
        seed: { feed.seed(recentRows: $0, live: $1) },
        receive: { feed.receive($0) },
        switched: { failure.fail(RPCError(code: .unavailable, message: "session_switched: \(terminal)")) },
        page: { feed.page(before: $0, limit: $1) },
        imageSource: { feed.imageSource() }))
    }
    let read: ProjectionRead
    do {
      read = try await Self.readProjected(session: session)
    } catch {
      await live.unsubscribeProjected(terminal: terminal, id: rowsId)
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
    // 手动压缩后补读尾部从这次读到的位置起（06）
    let tail = session?.transcriptPath.map {
      CompactionTailReader(path: $0.path, offset: read.endOffset, waits: options.compactionTailWaits)
    }
    let images = session?.transcriptPath.map {
      ProjectedImageSource(path: $0.path, offsets: read.imageRows, endOffset: read.endOffset)
    }
    let list = feed.start(with: read.projection, limit: limit, tail: tail, images: images)
    let dropPrompts = await approvals.subscribe(terminal: terminal) { event in
      switch event {
      case .prompt(let prompt): continuation.yield(.prompt(prompt))
      case .resolved(let resolved): continuation.yield(.resolved(resolved))
      default: break
      }
    }
    continuation.onTermination = { _ in
      Task {
        await dropPrompts()
        await live.unsubscribeProjected(terminal: terminal, id: rowsId)
      }
    }
    return ProjectedSubscription(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  /// 同 `readSnapshot`：挪出这个 actor 读。会话还没落盘 = 空整串。
  nonisolated private static func readProjected(session: ResolvedSession?) async throws -> ProjectionRead {
    try session?.transcriptPath.map { try readProjectionRead(path: $0.path) }
      ?? ProjectionRead(projection: TranscriptProjection(), endOffset: 0)
  }

  /// 一条开着的 Open 流：会话切换后重开（票 10）要用的全部东西。
  private struct OpenStream: Sendable {
    let terminal: String
    let limit: Int
    /// 在实时会话台上的订阅 id（切换前后不变，退订按它找）
    let id: UUID
    let continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
    let failure: StreamFailure
  }

  /// 这个终端此刻的会话与它整读出来的内容。
  private struct SessionRead: Sendable {
    let session: ResolvedSession?
    let transcript: IndexedTranscript

    func snapshot(limit: Int) -> Bridge_V1_ChatSnapshot {
      HcChatSource.snapshot(transcript, session: session?.sessionId ?? "", limit: limit)
    }
  }

  /// 把这条流挂到实时会话台上「这个终端上的这条会话」（快照、重放、订阅同一拍）。
  /// `seenSwitch`：读文件之前看到的换会话序号（读的期间又切换了，实时会话台会再 reset、再交回来重开）。
  /// `resending`：会话切换后重开时给新快照，由实时会话台排在重放前面；首次打开时快照由服务层先写，给 nil。
  /// 返回 Mods 此刻是否已为这条会话报到。
  @discardableResult
  private func attach(
    _ open: OpenStream, to read: SessionRead, seenSwitch: Int, resending snapshot: Bridge_V1_ChatSnapshot?
  ) async -> Bool {
    await live.subscribe(
      sessionId: read.session?.sessionId, terminal: open.terminal, knownIds: read.transcript.messages.map(\.id),
      snapshot: snapshot, seenSwitch: seenSwitch, id: open.id, continuation: open.continuation,
      reopen: { [weak self] in Task { await self?.reopen(open) } })
  }

  /// 会话切换后重开（票 10）：实时会话台已给这条流推了 reset、退了旧会话的订阅；这里照打开时的做法
  /// 读新会话的快照，经实时会话台排进流。读不下去就以 `read_transcript_failed` 结束这条流，手机按出错
  /// 重开；终端没了、或已不是 agent，按打开时的同两档（NOT_FOUND / FAILED_PRECONDITION）结束。
  private func reopen(_ open: OpenStream) async {
    guard let row = await hc.get(open.terminal) else {
      open.failure.fail(RPCError(code: .notFound, message: "no_such_terminal: \(open.terminal)"))
      return
    }
    guard row.isAgent else {
      open.failure.fail(RPCError(code: .failedPrecondition, message: "not_an_agent: \(open.terminal)"))
      return
    }
    let seen = await live.lastSwitch(terminal: open.terminal)
    do {
      let read = try await resolveAndRead(row, terminal: open.terminal)
      await attach(open, to: read, seenSwitch: seen, resending: read.snapshot(limit: open.limit))
    } catch {
      open.failure.fail(error as? RPCError ?? RPCError(code: .unavailable, message: "read_transcript_failed: \(error)"))
    }
  }

  /// 查这个终端此刻的会话（pid 文件）、整读它的会话文件。读不下去 → UNAVAILABLE（`read_transcript_failed`）。
  private func resolveAndRead(_ row: HcTerminal, terminal: String) async throws -> SessionRead {
    let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir)
    do {
      return SessionRead(session: session, transcript: try await Self.readSnapshot(session: session, terminal: terminal))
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

  /// 往上翻页·新消息模型（message-model 07）：取自这个终端上开着的 OpenProjected 流常驻的整投影，不读文件。
  /// 编号对不上（会话已换号、流已关）→ FAILED_PRECONDITION（`cursor_expired`），手机重开 = 重发整串。
  public func historyProjected(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_ProjectedHistoryReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let page = await live.projectedPage(terminal: terminal, before: before, limit: limit) else {
      throw RPCError(code: .failedPrecondition, message: "cursor_expired: 编号不在当前会话里（会话已换号或流已关），请重新打开会话")
    }
    return page
  }

  /// 按引用取图·新消息模型（message-model 08）：从这个终端上开着的 OpenProjected 流打开时读的那份会话文件里取，读文件挪出
  /// 这个 actor。没有开着的新路流（会话已换号、流已关）、那一行 / 那一块不在或不是图片 → FAILED_PRECONDITION（`image_unavailable`）；
  /// 文件读不了 → UNAVAILABLE（`read_transcript_failed`）。
  public func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let source = await live.projectedImageSource(terminal: terminal) else {
      throw RPCError(code: .failedPrecondition, message: "image_unavailable: 这个终端上没有开着的会话（会话已换号或流已关），请重新打开会话")
    }
    let image: (data: Data, mediaType: String)?
    do {
      image = try await Self.readImage(source, ref)
    } catch {
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
    guard let image else {
      throw RPCError(code: .failedPrecondition, message: "image_unavailable: 会话文件里找不到这张图（\(ref.rowID)）")
    }
    return .with {
      $0.data = image.data
      $0.mediaType = image.mediaType
    }
  }

  /// 读文件（可能扫到会话文件末尾）不占着这个 actor：nonisolated + async，在全局执行器上跑，别的请求照常进来。
  nonisolated private static func readImage(
    _ source: ProjectedImageSource, _ ref: Bridge_V1_ImageRef
  ) async throws -> (data: Data, mediaType: String)? {
    try source.image(ref)
  }

  /// 发送前先把这句记成「待落盘的发送」（message-model 05：新路出「发送中」占位，多设备一致）——记在送进终端之前，
  /// Mods 报来的 prompt.submit 不会抢在它前面；没送到终端（含终端不在、不是 agent）就撤回。
  public func send(terminal: String, text: String) async throws {
    await live.recordSend(terminal: terminal, text: text)
    do {
      try await forwardToHc(
        terminal: terminal, method: "terminal.send", failPrefix: "hc send",
        params: ["terminal": .string(terminal), "text": .string(text)]
      )
    } catch {
      await live.recordSend(terminal: terminal, text: text, sent: false)
      throw error
    }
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

  /// 会话信息（session-info 02）：抽屉打开 / 开着时会话有动静才来。按会话文件记住读到哪儿，下次只续读新追加的行
  /// （218MB 的会话整读一遍要几秒）；不盯文件、无定时器。
  public func sessionInfo(terminal: String) async throws -> Bridge_V1_SessionInfoReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir)
    guard let path = session?.transcriptPath else { return Bridge_V1_SessionInfoReply() }
    let scan = await Self.scanFacts(path: path, resuming: factsScans[path.path])
    factsScans[path.path] = scan
    // 超过上限时丢掉另一个文件的进度：字典无序，丢的是哪个不确定——丢了只是下次那个文件从头整读，结果不变
    if factsScans.count > Self.factsScansLimit, let other = factsScans.keys.first(where: { $0 != path.path }) {
      factsScans[other] = nil
    }
    let facts = scan.facts
    return .with {
      $0.startedAtMs = facts.startedAtMs
      $0.inputTokens = facts.inputTokens
      $0.cacheReadTokens = facts.cacheReadTokens
      $0.permissionMode = facts.permissionMode
      $0.skills = facts.skills
    }
  }

  /// nonisolated async：整读大文件时不占着这个 actor（同 readSnapshot）。
  nonisolated private static func scanFacts(path: URL, resuming previous: SessionFactsScan?) async -> SessionFactsScan {
    scanSessionFacts(path: path, resuming: previous)
  }

  /// 会话信息的增量进度最多留几个会话文件（超了丢掉另一个文件的，见 sessionInfo）。
  private static let factsScansLimit = 16

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    // session-card-v2：读屏对非 agent 子终端放开（只要求终端存在）；Open 仍只对 agent
    guard await hc.get(terminal) != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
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
