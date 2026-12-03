import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话读取参数。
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
/// 打开会话（OpenProjected）时整读一次会话文件、逐行喂投影层，整份投影跟着这条流留在内存（``ProjectedFeed``）；
/// 之后的实时内容来自实时会话台（``LiveSessions``）原样转交的 Mods 上报，翻页与取图都从这份投影 / 这份文件取，
/// 不再读文件、没有定时器；这条流上另有确认卡事件。会话切换（票 10）时这条流以 `session_switched` 结束，手机重开。
/// 写路径 send/interrupt 透传 hc；确认卡的生命周期与作答归挂起审批表（``PendingApprovals``，stateless-bridge 10）。
public actor HcChatSource: ChatSource {

  private let hc: HcClient
  private let options: TranscriptOptions
  private let approvals: PendingApprovals
  /// 会话信息的增量进度，按会话文件路径（session-info 02）。并发两次取同一文件时后写的覆盖，两份都对
  private var factsScans: [String: SessionFactsScan] = [:]
  /// 实时会话台：Mods 的上报在这里按会话号存着，OpenProjected 流从它订阅。宿主（mac app）自己建一台、同时交给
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

  /// 打开会话（message-model 02 / 03）：整读一次会话文件、逐行喂投影层，整串按 limit 取最后几条先给；整份投影跟着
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
    let subscriber = LiveSessions.ProjectedSubscriber(
      seed: { feed.seed(recentRows: $0, live: $1) },
      receive: { feed.receive($0) },
      switched: { failure.fail(RPCError(code: .unavailable, message: "session_switched: \(terminal)")) },
      page: { feed.page(before: $0, limit: $1) },
      fileSource: { feed.fileSource() }, toolRow: { feed.toolRow($0) })
    if let sid = session?.sessionId {
      await live.subscribe(sessionId: sid, terminal: terminal, id: rowsId, subscriber)
    } else {
      // 还对不上会话（进程文件还没写出来）：挂在终端上等，对上时结束这条流让手机重开
      await live.subscribeAwaitingSession(terminal: terminal, id: rowsId, subscriber)
    }
    let read: ProjectionRead
    do {
      read = try await Self.readProjected(session: session)
    } catch {
      await live.unsubscribe(terminal: terminal, id: rowsId)
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
    // 手动压缩后补读尾部从这次读到的位置起（06）
    let tail = session?.transcriptPath.map {
      CompactionTailReader(path: $0.path, offset: read.endOffset, waits: options.compactionTailWaits)
    }
    let file = session?.transcriptPath.map {
      ProjectedFileSource(path: $0.path, offsets: read.rowOffsets, endOffset: read.endOffset)
    }
    let list = feed.start(with: read.projection, limit: limit, tail: tail, file: file)
    let dropPrompts = await approvals.subscribe(terminal: terminal) { continuation.yield($0) }
    continuation.onTermination = { _ in
      Task {
        await dropPrompts()
        await live.unsubscribe(terminal: terminal, id: rowsId)
      }
    }
    return ProjectedSubscription(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  /// nonisolated async：在并发执行器上跑而不是在这个 actor 上（大会话要读两秒），读的时候发送、打断、别的流不被挡住。
  /// 会话还没落盘 = 空整串。
  nonisolated private static func readProjected(session: ResolvedSession?) async throws -> ProjectionRead {
    try session?.transcriptPath.map { try readProjectionRead(path: $0.path) }
      ?? ProjectionRead(projection: TranscriptProjection(), endOffset: 0)
  }

  /// 往上翻页（message-model 07）：取自这个终端上开着的 OpenProjected 流常驻的整投影，不读文件。
  /// 编号对不上（会话已换号、流已关）→ FAILED_PRECONDITION（`cursor_expired`），手机重开 = 重发整串。
  public func historyProjected(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_ProjectedHistoryReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let page = await live.page(terminal: terminal, before: before, limit: limit) else {
      throw RPCError(code: .failedPrecondition, message: "cursor_expired: 编号不在当前会话里（会话已换号或流已关），请重新打开会话")
    }
    return page
  }

  /// 按引用取图（message-model 08）：从这个终端上开着的 OpenProjected 流打开时读的那份会话文件里取，读文件挪出
  /// 这个 actor。没有开着的新路流（会话已换号、流已关）、那一行 / 那一块不在或不是图片 → FAILED_PRECONDITION（`image_unavailable`）；
  /// 文件读不了 → UNAVAILABLE（`read_transcript_failed`）。
  public func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let source = await live.fileSource(terminal: terminal) else {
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
    _ source: ProjectedFileSource, _ ref: Bridge_V1_ImageRef
  ) async throws -> (data: Data, mediaType: String)? {
    try source.image(ref)
  }

  /// 按引用取工具调用详情（tool-detail）：从这个终端上开着的 OpenProjected 流打开时读的那份会话文件里取，读文件挪出
  /// 这个 actor。没有开着的流（会话已换号、流已关）、调用号不在这条会话里、那两行还没写进会话文件 → FAILED_PRECONDITION
  /// （`tool_unavailable`，手机显示失败、可重试）；文件读不了 → UNAVAILABLE（`read_transcript_failed`）。
  public func toolDetailProjected(terminal: String, toolUseId: String) async throws -> Bridge_V1_ProjectedToolDetailReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let source = await live.fileSource(terminal: terminal) else {
      throw RPCError(code: .failedPrecondition, message: "tool_unavailable: 这个终端上没有开着的会话（会话已换号或流已关），请重新打开会话")
    }
    guard let ref = await live.toolRow(terminal: terminal, id: toolUseId) else {
      throw RPCError(code: .failedPrecondition, message: "tool_unavailable: 这次调用不在当前会话里（\(toolUseId)），请重新打开会话")
    }
    let detail: ToolDetailValue?
    do {
      detail = try await Self.readToolDetail(source, id: toolUseId, ref: ref)
    } catch {
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
    guard let detail else {
      throw RPCError(code: .failedPrecondition, message: "tool_unavailable: 会话文件里还没写进这次调用（\(toolUseId)）")
    }
    return toProto(detail)
  }

  /// 读文件（可能扫到会话文件末尾）不占着这个 actor，同 `readImage`。
  nonisolated private static func readToolDetail(
    _ source: ProjectedFileSource, id: String, ref: ToolRowRef
  ) async throws -> ToolDetailValue? {
    try source.toolDetail(id: id, ref: ref)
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

  /// nonisolated async：整读大文件时不占着这个 actor（同 readProjected）。
  nonisolated private static func scanFacts(path: URL, resuming previous: SessionFactsScan?) async -> SessionFactsScan {
    scanSessionFacts(path: path, resuming: previous)
  }

  /// 会话信息的增量进度最多留几个会话文件（超了丢掉另一个文件的，见 sessionInfo）。
  private static let factsScansLimit = 16

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    // session-card-v2：读屏对非 agent 子终端放开（只要求终端存在）；打开会话仍只对 agent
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
}
