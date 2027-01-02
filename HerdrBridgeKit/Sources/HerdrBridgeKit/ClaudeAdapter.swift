import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// Claude Code 的适配器（agent-adapters 01）：Claude 的会话内容逻辑都在这里，从 `HcChatSource` / `HcAgentSource` 原样搬来。
/// 对号靠 `~/.claude/sessions/<pid>.json`（`SessionResolver`）；历史是打开会话时整读一次的会话文件；实时来自 Mods 的上报
/// （实时会话台 ``LiveSessions``）；角标取 Claude 自己上报给 hc 的记录条数。
public actor ClaudeAdapter: AgentAdapter {

  public let kind = "claude-code"

  private let options: TranscriptOptions
  private let live: LiveSessions
  private let hasTranscript: @Sendable (Int32) -> Bool
  /// 会话信息的增量进度，按会话文件路径（session-info 02）。并发两次取同一文件时后写的覆盖，两份都对
  private var factsScans: [String: SessionFactsScan] = [:]

  /// 会话信息的增量进度最多留几个会话文件（超了丢掉另一个文件的，见 sessionInfo）。
  private static let factsScansLimit = 16

  /// `hasTranscript`：这个 pid 有没有会话文件（Agent 卡片的 with_transcript）；缺省恒 false（测试不读 `~/.claude`）。
  public init(
    hc: HcClient,
    options: TranscriptOptions = TranscriptOptions(),
    live: LiveSessions? = nil,
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false }
  ) {
    self.options = options
    self.live = live ?? LiveSessions(hc: hc, options: .init(claudeDir: options.claudeDir))
    self.hasTranscript = hasTranscript
  }

  // MARK: - 打开会话

  /// 打开会话（message-model 02 / 03）：整读一次会话文件、逐行喂投影层，整串按 limit 取最后几条先给；整份投影跟着
  /// 这条流留在内存（`ProjectedFeed`），实时会话台转交的中立事件接着 apply，变化（末尾加一条 / 按编号改一条）排在整串后面。
  /// 行的订阅先于读文件登记（读的期间到的事件不丢）。终端换了会话 → 以 UNAVAILABLE（`session_switched`）结束这条流，
  /// 手机按出错重开（重开 = 重发整串）。读不下去 → 抛给调用方（`read_transcript_failed`），不给半截整串。
  public func open(_ row: HcTerminal, limit: Int) async throws -> SessionContent? {
    let terminal = row.address
    let session = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: options.claudeDir)
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let feed = ProjectedFeed(continuation: continuation)
    let failure = StreamFailure { continuation.finish() }
    let rowsId = UUID()
    let live = self.live
    let subscriber = LiveSessions.ProjectedSubscriber(
      seed: { feed.seed(recent: $0, live: $1) },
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
      throw error
    }
    // 手动压缩后补读尾部从这次读到的位置起（06）
    let tail = session?.transcriptPath.map {
      CompactionTailReader(path: $0.path, offset: read.endOffset, waits: options.compactionTailWaits)
    }
    let file = session?.transcriptPath.map {
      ProjectedFileSource(path: $0.path, offsets: read.rowOffsets, endOffset: read.endOffset)
    }
    var list = feed.start(with: read.projection, limit: limit, tail: tail, file: file)
    // Claude 的适配器不靠探头对号、历史也读得到：Mods 没报到不算异常（只影响实时那一段，不算没报到）；
    // 报到了但版本与 bridge 配套的不一致（Mac app 升级 Mods 之前就开着的会话）才报「版本旧」——历史照常，实时不完整
    list.adapterState = await live.modsOutdated(terminal: terminal) ? .outdated : .ok
    continuation.onTermination = { _ in
      Task { await live.unsubscribe(terminal: terminal, id: rowsId) }
    }
    return SessionContent(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  /// nonisolated async：在并发执行器上跑而不是在这个 actor 上（大会话要读两秒），读的时候别的请求不被挡住。
  /// 会话还没落盘 = 空整串。
  nonisolated private static func readProjected(session: ResolvedSession?) async throws -> ProjectionRead {
    try session?.transcriptPath.map { try readProjectionRead(path: $0.path) }
      ?? ProjectionRead(projection: TranscriptProjection(), endOffset: 0)
  }

  /// 往上翻页（message-model 07）：取自这个终端上开着的 OpenProjected 流常驻的整投影，不读文件。
  public func page(_ row: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply? {
    await live.page(terminal: row.address, before: before, limit: limit)
  }

  /// 按引用取图（message-model 08）：从这个终端上开着的 OpenProjected 流打开时读的那份会话文件里取，读文件挪出
  /// 这个 actor。没有开着的新路流（会话已换号、流已关）、那一行 / 那一块不在或不是图片 → FAILED_PRECONDITION（`image_unavailable`）；
  /// 文件读不了 → UNAVAILABLE（`read_transcript_failed`）。
  public func image(_ row: HcTerminal, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    guard let source = await live.fileSource(terminal: row.address) else {
      throw noOpenSessionImage()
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
  public func toolDetail(_ row: HcTerminal, toolUseId: String) async throws -> Bridge_V1_ProjectedToolDetailReply? {
    guard let source = await live.fileSource(terminal: row.address) else {
      throw noOpenSessionToolDetail()
    }
    guard let ref = await live.toolRow(terminal: row.address, id: toolUseId) else {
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

  // MARK: - 卡片

  /// 卡片上 Claude 给的几项：一次倒读会话 jsonl 末尾取齐状态起点、模型、effort 与上下文用量（`deriveTranscriptTail`）；
  /// 角标取 Claude 上报给 hc 的记录条数（subagent 与正在跑的命令）。
  /// 倒读几千字节到几百 MB 的会话是同步磁盘 I/O：nonisolated 让它在并发执行器上跑，
  /// 不堵住这个 actor 上的会话打开/翻页/取图（与 readProjected / readImage 同一口径）。
  nonisolated public func cardFacts(for row: HcTerminal) async -> CardFacts {
    let pid = row.foreground?.pid
    var tail = deriveTranscriptTail(pid: pid, state: row.status?.state, claudeDir: options.claudeDir)
    // 模型与 effort：Mods 报过当前值的，按时间与回复记录取新的（model-effort-picker 01）
    if let pid, let facts = await live.modelFacts(terminal: row.address, pid: pid) {
      tail = applyModelFacts(facts, to: tail, claudeDir: options.claudeDir)
    }
    return CardFacts(
      hasTranscript: pid.map(hasTranscript) ?? false,
      tail: tail,
      tools: Int32(row.tools ?? 0),
      cwd: pid.flatMap { sessionDirectory(pid: $0, claudeDir: options.claudeDir) })
  }

  // MARK: - 其余

  /// 会话信息（session-info 02）：抽屉打开 / 开着时会话有动静才来。按会话文件记住读到哪儿，下次只续读新追加的行
  /// （218MB 的会话整读一遍要几秒）；不盯文件、无定时器。
  public func sessionInfo(_ row: HcTerminal) async -> Bridge_V1_SessionInfoReply? {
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
      $0.outputTokens = facts.outputTokens
      $0.compactions = facts.compactions
      $0.cacheExpiresAtMs = facts.cacheExpiresAtMs
    }
  }

  /// nonisolated async：整读大文件时不占着这个 actor（同 readProjected）。
  nonisolated private static func scanFacts(path: URL, resuming previous: SessionFactsScan?) async -> SessionFactsScan {
    scanSessionFacts(path: path, resuming: previous)
  }

  /// 手机发了一句（message-model 05）：记进实时会话台，开着这条会话的每条流上出「发送中」占位。
  public func noteSend(_ row: HcTerminal, text: String, delivered: Bool) async {
    await live.recordSend(terminal: row.address, text: text, sent: delivered)
  }
}
