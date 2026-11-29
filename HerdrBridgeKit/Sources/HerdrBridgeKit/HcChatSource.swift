import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// ChatSource 的真 hc 实现：hc 终端表查 pid → Claude 会话文件。
///
/// 查询即算、推送各管各（stateless-bridge 03）：Open 的首页与 History 都是当场读文件、
/// 算完即弃；每条 Open 流自带私有推送游标（``TranscriptFollower``），流结束即销毁。
/// 本类型不持有任何每终端、每订阅的共享状态，只有一个在跑跟随器的计数
/// （``followerCount``，internal，业务逻辑不读）。写路径 send/interrupt 透传 hc；确认卡的
/// 生命周期与作答归挂起审批表（``PendingApprovals``，stateless-bridge 10）。
public actor HcChatSource: ChatSource {

  private let hc: HcClient
  private let options: TranscriptOptions
  private let approvals: PendingApprovals
  /// 还在跑的跟随器数。internal，只为让测试断言「客户端取消流后跟随器确实停了」；业务逻辑不读。
  private(set) var followerCount = 0

  public init(
    hc: HcClient, options: TranscriptOptions = TranscriptOptions(),
    approvals: PendingApprovals = PendingApprovals()
  ) {
    self.hc = hc
    self.options = options
    self.approvals = approvals
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    // 不在表 → nil（NOT_FOUND）；在表但非 agent（HcTerminal.isAgent）→ notAnAgent
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    let claudeDir = options.claudeDir
    let initial = resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: claudeDir)
    let started = await TranscriptFollower.start(
      terminal: terminal,
      initial: initial,
      locate: { [hc] in
        resolveSession(pid: await hc.get(terminal)?.foreground?.pid ?? 0, claudeDir: claudeDir)
      },
      options: options,
      emit: { event in Self.push(event, limit: limit, to: continuation) }
    )
    // 首个快照之后补推仍挂起的 prompt.shown（订阅时同步入队，快照由服务层先写）
    let dropPrompts = await approvals.subscribe(terminal: terminal) { continuation.yield($0) }
    followerCount += 1
    continuation.onTermination = { [weak self] _ in
      started.follower.stop()
      Task {
        await dropPrompts()
        await self?.followerStopped()
      }
    }
    return ChatSubscription(
      snapshot: Self.snapshot(started.transcript, session: initial?.sessionId ?? "", limit: limit),
      events: CancellableEventStream(stream: stream) { continuation.finish() }
    )
  }

  /// 往上翻页：从游标（空 = 文件末尾）往前按块读一页，算完即弃，不碰任何推送游标。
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

  private func followerStopped() {
    followerCount -= 1
  }

  /// 私有游标事件 → 这一条流的协议事件；reset 后紧跟按这条流 limit 截断的新快照。
  private static func push(
    _ event: FollowEvent, limit: Int,
    to continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
  ) {
    switch event {
    case .append(let m):
      continuation.yield(.append(toProto(m)))
    case .update(let m):
      continuation.yield(.update(toProto(m)))
    case .reset(let fresh, let sessionId):
      continuation.yield(.reset(Bridge_V1_ChatReset()))
      continuation.yield(.snapshot(snapshot(fresh, session: sessionId, limit: limit)))
    }
  }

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
