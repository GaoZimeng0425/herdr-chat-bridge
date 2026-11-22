import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// AgentSource 的 ZCode 实现（02 票快照 + 03 票增量）。
/// 有 poller 时 subscribe() 返回活流：轮询批次 → 重导出活跃列表 → diff 出
/// updated/gone；空间聚合变化推 snapshot（整表替换语义，MultiAgentSource 会
/// 重合并）。setLabel 恒 nil（zcode db 只读，服务层 NOT_FOUND）。
/// schema 不认识/库打不开 → 源自禁用（快照变空 + ``disabledReason`` + log 一次），
/// Claude 侧零影响（US12）。
public actor ZcodeAgentSource: AgentSource, ZcodePollListener {

  public private(set) var disabledReason: String?

  private let db: ZcodeDb
  private let now: @Sendable () -> Int64
  private let log: @Sendable (String) -> Void
  private var notified = false

  private let poller: ZcodePoller?
  private var subscribers: [UUID: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>.Continuation] = [:]
  private var pollerDrop: (@Sendable () async -> Void)?
  /// 镜像不可用的一次性记录（恢复即复位；与 poller 侧各自独立——快照路径
  /// 不经 poller 的 collect）
  private var asksGoneLogged = false
  /// 增量维护的列表态（首轮 handle 或 snapshot 建基线）
  private var lastAgents: [String: Herdr_Chat_V1_Agent] = [:]
  private var lastSpacesKey: String?
  private var turnCounts: [String: Int] = [:]

  public init(
    dbPath: String = ZcodeDb.defaultPath(),
    now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
    log: @escaping @Sendable (String) -> Void = { _ in },
    poller: ZcodePoller? = nil
  ) {
    self.db = ZcodeDb(path: dbPath)
    self.now = now
    self.log = log
    self.poller = poller
  }

  public func snapshot() async -> AgentView {
    do {
      let nowMs = now()
      let sessions = try db.activeSessions(nowMs: nowMs)
      let presence = try db.presenceSessionIds()
      let signals = try db.lastMessageSignals()
      let turns = try db.userMessageCounts(sessionIds: sessions.map(\.id))
      let asks: [ZcPendingAsk]
      do {
        asks = try db.pendingAsks()
        asksGoneLogged = false
      } catch let error as ZcodeMirrorGoneError {
        asks = []
        if !asksGoneLogged {  // 降级可见（对齐 poller 侧），瞬时 IO 失败按无信号静默重试
          asksGoneLogged = true
          log("zcode 待确认镜像不可用(只通知降级为无): \(error.detail)")
        }
      } catch {
        asks = []
      }
      let asksBySession = Set(asks.map(\.session))
      let agents = sessions.map { session -> Herdr_Chat_V1_Agent in
        let signal = signals[session.id]
        let state = deriveZcodeState(
          presence: presence.contains(session.id),
          turnInFlight: zcodeTurnInFlight(lastRole: signal?.role, lastFinish: signal?.finish),
          lastOutcome: session.lastOutcome,
          pendingAsk: asksBySession.contains(session.id)
        )
        return toZcodeAgent(session, state: state, turnCount: turns[session.id] ?? 0)
      }
      let spaces = zcodeSpaces(
        agents.map { ($0.space, $0.state) }
      )
      // 快照顺带校准增量基线（turnCounts 增量维护的锚点）
      turnCounts = turns
      lastAgents = Dictionary(uniqueKeysWithValues: agents.map { ($0.terminal, $0) })
      lastSpacesKey = spacesKey(spaces)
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
    guard let poller else {
      continuation.finish()  // 无轮询器（测试/02 形态）：纯快照源
      return CancellableEventStream(stream: stream) {}
    }
    let id = UUID()
    continuation.onTermination = { [weak self] _ in
      Task { await self?.dropSubscriber(id) }
    }
    subscribers[id] = continuation
    if pollerDrop == nil {
      pollerDrop = await poller.addListener(self)
      await poller.primeNow()  // 立即基线：缩短订阅↔基线间隙（列表侧全量重导出，无丢行风险）
    }
    return CancellableEventStream(stream: stream) { continuation.finish() }
  }

  public func setLabel(
    terminal: String, labels: [String: String]
  ) async throws -> Herdr_Chat_V1_Agent? {
    nil
  }

  // MARK: - 03 票：轮询批次 → 列表 diff

  public func handleZcodeChanges(_ batch: ZcodeChangeBatch) async {
    guard !subscribers.isEmpty else { return }
    do {
      let nowMs = now()
      // 批次里新 user 消息 → turn 先 +1（评审 P2-3：新会话 burst 时 session 行
      // 与首条 user 消息同拍到达——先 +1 再对仍 nil 的会话全量补数，避免双计）
      for entry in batch.newMessages where entry.row.role == "user" {
        turnCounts[entry.row.sessionId, default: 0] += 1
      }
      let sessions = try db.activeSessions(nowMs: nowMs)  // session 表小表全读，含 lastOutcome 更新
      let asksBySession = Set(batch.pendingAsks.map(\.session))
      var agents: [Herdr_Chat_V1_Agent] = []
      agents.reserveCapacity(sessions.count)
      for session in sessions {
        // 本拍没有 user 增量的新会话补一次全量计数（message 无索引只能扫，稀疏事件）
        if turnCounts[session.id] == nil {
          turnCounts[session.id] = (try? db.userMessageCounts(sessionIds: [session.id]))?[session.id] ?? 0
        }
        let signal = batch.signals[session.id]
        let state = deriveZcodeState(
          presence: batch.presence.contains(session.id),
          turnInFlight: zcodeTurnInFlight(lastRole: signal?.role, lastFinish: signal?.finish),
          lastOutcome: session.lastOutcome,
          pendingAsk: asksBySession.contains(session.id)
        )
        agents.append(toZcodeAgent(session, state: state, turnCount: turnCounts[session.id] ?? 0))
      }

      let fresh = Dictionary(uniqueKeysWithValues: agents.map { ($0.terminal, $0) })
      // 先推 updated（含新出现），再推 gone（从活跃列表消失）
      for agent in agents {
        if let old = lastAgents[agent.terminal], old == agent { continue }
        broadcast(.updated(agent))
      }
      for (terminal, _) in lastAgents where fresh[terminal] == nil {
        broadcast(.gone(terminal))
      }
      // 空间聚合变化 → snapshot（客户端整表替换 zcode 侧；Multi 层会与 hc 重合并）
      let spaces = zcodeSpaces(agents.map { ($0.space, $0.state) })
      let key = spacesKey(spaces)
      if key != lastSpacesKey {
        lastSpacesKey = key
        broadcast(
          .snapshot(.with {
            $0.agents = agents
            $0.spaces = spaces
          })
        )
      }
      lastAgents = fresh
    } catch {
      log("zcode 增量重导出失败(跳过本拍): \(error)")
    }
  }

  private func broadcast(_ event: Herdr_Chat_V1_AgentEvent.OneOf_Kind) {
    for continuation in subscribers.values {
      continuation.yield(event)
    }
  }

  private func dropSubscriber(_ id: UUID) {
    subscribers[id] = nil
    if subscribers.isEmpty, let drop = pollerDrop {
      Task { await drop() }
      pollerDrop = nil
      lastAgents = [:]  // 下个订阅周期重建基线
      lastSpacesKey = nil
    }
  }

  private func spacesKey(_ spaces: [Herdr_Chat_V1_Space]) -> String {
    spaces.map { "\($0.name)|\($0.terminals)|\($0.agents)|\($0.hottest)" }
      .joined(separator: ";")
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

/// ChatSource 的 ZCode 实现（02 快照 + 03 增量 + 04 写路径）：open 全量快照
/// （带 rowid 的 parts 入缓存），此后轮询批次 → 该会话的 append/update 事件；
/// running 工具行登记盯梢，结果回填（UPDATE）触发 update 重推。send/interrupt
/// 经 ``ZcodeWriter`` per-turn spawn（有 writer 时）；回复回显不另推——CLI 写库
/// 后由本源增量事件流出。answerPrompt 05 票。
public actor ZcodeChatSource: ChatSource, ZcodePollListener {

  /// 一个打开的会话订阅：事件流 + 增量缓存（已推消息集 / parts 累积）。
  private struct Watch {
    let continuation: AsyncStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>.Continuation
    let owner: UUID
    var emitted: Set<String> = []
    var messages: [String: ZcMessageRow] = [:]
    var partsByMessage: [String: [ZcPartRow]] = [:]
  }

  private let db: ZcodeDb
  private let log: @Sendable (String) -> Void
  private let poller: ZcodePoller?
  /// 04 票写路径；nil = 02/03 形态（send/interrupt 仍 UNIMPLEMENTED）
  private let writer: ZcodeWriter?

  private var watches: [String: [UUID: Watch]] = [:]
  private var pollerDrop: (@Sendable () async -> Void)?
  /// 每个被订阅终端的当前待确认（值为 nil = 算过、无卡；key 缺席 = 未算过）。
  /// 差分判据 = callId 变化 **或** 卡片文案变化（同 ask 的 part 可能迟落库——
  /// 工具名 fallback 行要能刷新成问题文本）；清空不推（客户端由 blocked 态
  /// 门控自动藏卡）。写入一律走 ``updateValue``（显式存「值为 nil」，区别于
  /// 下标赋 nil = 删 key；删 key 只发生在订阅全走的清理口）。
  private var askByTerminal: [String: ZcPendingAsk?] = [:]
  private var lastScreenByTerminal: [String: String] = [:]

  public init(
    dbPath: String = ZcodeDb.defaultPath(),
    log: @escaping @Sendable (String) -> Void = { _ in },
    poller: ZcodePoller? = nil,
    writer: ZcodeWriter? = nil
  ) {
    self.db = ZcodeDb(path: dbPath)
    self.log = log
    self.poller = poller
    self.writer = writer
  }

  public func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    // 库打不开（schema 守卫）按「无此会话」处理：源已禁用，路由层落到 NOT_FOUND
    guard (try? db.session(id: terminal)) != nil else { return nil }
    // 增量基线锚点先于快照读取取 max（评审 P1）：快照与基线拍之间插入的行
    // 会以增量送达（快照已含的重叠行按 update 幂等重推，不丢不重）
    let baseline = (try? db.maxRowids()) ?? nil
    let page = readPage(sessionId: terminal, before: nil, limit: limit)
    let parts = readParts(for: page.messages)
    let messages = normalizeZcodeMessages(page.messages, partsByMessage: parts, terminal: terminal)

    let (stream, continuation) = AsyncStream.makeStream(of: Herdr_Chat_V1_ChatEvent.OneOf_Kind.self)
    if let poller {
      // 活订阅：缓存窗口内消息与 parts（带 rowid），后续批次只发增量
      let owner = UUID()
      continuation.onTermination = { [weak self] _ in
        Task { await self?.dropWatch(terminal: terminal, owner: owner) }
      }
      var watch = Watch(continuation: continuation, owner: owner)
      for row in page.messages {
        watch.messages[row.id] = row
        watch.emitted.insert(row.id)  // 窗口内已随快照推过
      }
      watch.partsByMessage = parts
      watches[terminal, default: [:]][owner] = watch
      if pollerDrop == nil {
        pollerDrop = await poller.addListener(self)
      }
      await poller.primeNow(upTo: baseline)
      // 窗口内还有 running 工具的行登记盯梢（结果落定触发 update）
      await registerUnsettled(for: page.messages.map(\.id), terminal: terminal)
      // 打开时已在等桌面确认 → 首事件补 prompt（客户端 blocked 门控下立即出卡）
      let asks = asksFor(terminal)
      askByTerminal.updateValue(asks.min(by: { $0.startedAt < $1.startedAt }), forKey: terminal)
      if let ask = askByTerminal[terminal, default: nil] {
        let card = notifyCard(for: ask, sessionAsks: asks)
        lastScreenByTerminal[terminal] = card.screen
        continuation.yield(card.event)
      }
    } else {
      continuation.finish()  // 无轮询器：02 形态纯快照
    }
    return ChatSubscription(
      snapshot: .with {
        $0.messages = messages.map(zcodeToProto)
        $0.more = page.hasMore
      },
      events: CancellableEventStream(stream: stream) { continuation.finish() }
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

  // MARK: - 03 票：轮询批次 → 会话增量

  public func handleZcodeChanges(_ batch: ZcodeChangeBatch) async {
    guard !watches.isEmpty else { return }
    // 只通知卡差分（05 票）：被订阅终端的待确认变化 → prompt 事件。
    // 判据 = callId 变化或文案变化（part 迟落库时 fallback 行刷新成问题文本）
    for terminal in watches.keys {
      let sessionAsks = batch.pendingAsks.filter {
        $0.session == terminal && batch.presence.contains(terminal)
      }
      let fresh = sessionAsks.min(by: { $0.startedAt < $1.startedAt })
      let prev = askByTerminal[terminal, default: nil]
      if fresh == nil {
        if prev != nil {
          askByTerminal.updateValue(nil, forKey: terminal)
          lastScreenByTerminal[terminal] = nil
        }
        continue  // 清空不推：blocked 态翻走后客户端自藏
      }
      guard let ask = fresh else { continue }
      let card = notifyCard(for: ask, sessionAsks: sessionAsks)
      if prev?.callId == ask.callId, lastScreenByTerminal[terminal] == card.screen {
        continue  // 同 ask 同文案：不重推
      }
      askByTerminal.updateValue(ask, forKey: terminal)
      lastScreenByTerminal[terminal] = card.screen
      for watch in watches[terminal]?.values ?? [:].values {
        watch.continuation.yield(card.event)
      }
    }
    let incoming = batch.newParts + batch.updatedParts.map { ($0.rowid, $0.row) }
    for (terminal, subs) in watches {
      for owner in subs.keys {
        var mergeMessages: [String: ZcMessageRow] = [:]
        var mergeParts: [String: [ZcPartRow]] = [:]
        for entry in batch.newMessages where entry.row.sessionId == terminal {
          mergeMessages[entry.row.id] = entry.row
        }
        for entry in incoming where entry.row.sessionId == terminal {
          mergeParts[entry.row.messageId, default: []].append(entry.row)
        }
        guard !mergeMessages.isEmpty || !mergeParts.isEmpty else { continue }
        await emitIncremental(
          terminal: terminal, owner: owner,
          mergeMessages: mergeMessages, mergeParts: mergeParts
        )
      }
    }
  }

  /// 把本拍相关的消息/部件合进订阅缓存并按 append/update 推送。
  private func emitIncremental(
    terminal: String,
    owner: UUID,
    mergeMessages: [String: ZcMessageRow],
    mergeParts: [String: [ZcPartRow]]
  ) async {
    guard var watch = watches[terminal]?[owner] else { return }
    for (id, row) in mergeMessages {
      watch.messages[id] = row
    }
    for (messageId, newParts) in mergeParts {
      var existing = watch.partsByMessage[messageId] ?? []
      for part in newParts {
        if let index = existing.firstIndex(where: { $0.id == part.id }) {
          existing[index] = part  // 回填 = 整行覆盖
        } else {
          existing.append(part)
        }
      }
      existing.sort { $0.sequence < $1.sequence }
      watch.partsByMessage[messageId] = existing
    }

    let messageIds = mergeMessages.keys
      + mergeParts.keys.filter { mergeMessages[$0] == nil }
    // 按 sequence 排序推送（同拍多消息保持会话序）；窗口外老消息补一次主键读
    // ——失败 log 可见（不静默丢该消息的增量），读不到归属也按串台防住
    let ordered = messageIds
      .compactMap { id -> (seq: Int64, id: String)? in
        let row: ZcMessageRow?
        if let cached = watch.messages[id] {
          row = cached
        } else {
          do {
            row = try db.message(id: id)
          } catch {
            log("zcode 消息补读失败(\(id)): \(error)")
            return nil
          }
        }
        guard let row, row.sessionId == terminal else { return nil }
        watch.messages[id] = row
        return (row.sequence, id)
      }
      .sorted { $0.seq < $1.seq }
    for (_, id) in ordered {
      guard let row = watch.messages[id] else { continue }
      let normalized = normalizeZcodeMessages(
        [row], partsByMessage: [id: watch.partsByMessage[id] ?? []], terminal: terminal
      )
      guard let message = normalized.first else {
        continue  // 空/全坏 JSON：暂不标记已发——后续 part 到齐再 append
      }
      let kind: Herdr_Chat_V1_ChatEvent.OneOf_Kind = watch.emitted.contains(id) ? .update(zcodeToProto(message)) : .append(zcodeToProto(message))
      watch.emitted.insert(id)
      watch.continuation.yield(kind)
    }
    watches[terminal]?[owner] = watch

    // running 工具行登记盯梢；已落定的旧登记不续（本拍重建盯梢集合）
    await registerUnsettled(for: Array(mergeMessages.keys) + Array(mergeParts.keys), terminal: terminal)
  }

  /// 收敛该会话所有订阅的盯梢集合：全部 parts 里 running 的行登记，
  /// 其余（含已落定）注销。同步 await——登记必须在本拍返回前落定，
  /// 否则紧随的回填 UPDATE 拍会漏（Task 异步跳曾致此竞态）。
  private func registerUnsettled(for messageIds: [String], terminal: String) async {
    guard let poller, let subs = watches[terminal] else { return }
    for (_, watch) in subs {
      var keep: [Int64] = []
      var drop: [Int64] = []
      for id in messageIds {
        for part in watch.partsByMessage[id] ?? [] {
          guard let rowid = part.rowid else { continue }
          if zcodePartUnsettled(part.data) {
            keep.append(rowid)
          } else {
            drop.append(rowid)
          }
        }
      }
      guard !keep.isEmpty || !drop.isEmpty else { continue }
      if !keep.isEmpty { await poller.watchParts(keep, owner: watch.owner) }
      if !drop.isEmpty { await poller.unwatchParts(drop, owner: watch.owner) }
    }
  }

  private func dropWatch(terminal: String, owner: UUID) {
    guard let watch = watches[terminal]?[owner] else { return }
    // 注销该订阅登记过的全部盯梢行（保守：重算当前缓存中 running 行之外的全拆）
    if let poller {
      var rowids: [Int64] = []
      for parts in watch.partsByMessage.values {
        for part in parts {
          if let rowid = part.rowid {
            rowids.append(rowid)  // 订阅没了，它登记过的行一锅端（多订阅共行由 owner 集合保护）
          }
        }
      }
      let owner = watch.owner
      Task { await poller.unwatchParts(rowids, owner: owner) }
    }
    watches[terminal]?[owner] = nil
    if watches[terminal]?.isEmpty == true {
      watches[terminal] = nil
      askByTerminal[terminal] = nil  // 订阅全走：下个订阅者按 open 时刻现算（删 key 语义）
      lastScreenByTerminal[terminal] = nil
    }
    if watches.isEmpty, let drop = pollerDrop {
      Task { await drop() }
      pollerDrop = nil
    }
  }

  /// 该终端当前的待确认集（僵尸过滤：presence 不在场不算）。读失败按无信号
  /// 处理——只影响本拍卡片内容，列表态走 Agent 源各自的失败路径。
  private func asksFor(_ terminal: String) -> [ZcPendingAsk] {
    guard let asks = try? db.pendingAsks(),
      (try? db.presenceSessionIds())?.contains(terminal) == true else { return [] }
    return asks.filter { $0.session == terminal }
  }

  /// 只通知卡：screen 带内容与「不能代答」声明，options 恒空（代答三路全死，
  /// mini-spike 终审；AnswerPrompt 对 zcode 恒 UNIMPLEMENTED）。part 读失败/
  /// 缺席 → 工具名行，不炸卡。extraCount = 同会话其余待确认数。
  private func notifyCard(
    for ask: ZcPendingAsk, sessionAsks: [ZcPendingAsk]
  ) -> (event: Herdr_Chat_V1_ChatEvent.OneOf_Kind, screen: String) {
    let part = (try? db.part(sessionId: ask.session, callId: ask.callId)) ?? nil
    let screen = zcodeAskScreen(
      ask: ask, partData: part?.data,
      extraCount: sessionAsks.count { $0.callId != ask.callId }
    )
    return (.prompt(.with { $0.screen = screen }), screen)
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

  // MARK: - 04 票：写路径（per-turn spawn，内容回显走 03 增量读库）

  public func send(terminal: String, text: String) async throws {
    guard let writer else { throw writeUnsupported() }
    let session = try requireSession(terminal)
    // 首期只对空闲会话开放（spike 04：并发写会排队 + 尾部重叠，不能当严格串行）；
    // 自己 spawn 的在途由 writer 的在途表拒，这里挡 Desktop 驱动的活回合
    if try externallyBusy(terminal) {
      throw RPCError(
        code: .failedPrecondition, message: "会话进行中，稍后再发（首期仅空闲会话可发）"
      )
    }
    let handle = try await writer.send(
      sessionId: terminal, directory: session.directory, text: text
    )
    // 回复不在这里推：CLI 写库 → poller 批次 → 本源的增量事件流。受理后的回合
    // 失败（exit≠0）没有 RPC 通道可回——drain 事件流进日志，失败可见
    drainTurnEvents(handle)
  }

  public func interrupt(terminal: String) async throws {
    guard let writer else { throw writeUnsupported() }
    if await writer.interrupt(sessionId: terminal) { return }  // 自己的回合：已发信号
    // 非自产回合：空闲 = no-op；Desktop 驱动的活回合无手柄（04 票实测结论，见工单）
    if try externallyBusy(terminal) {
      throw RPCError(
        code: .unimplemented,
        message: "Desktop 驱动的回合无法从外部打断（runtime 在宿主进程内，无信号手柄）"
      )
    }
  }

  public func answerPrompt(terminal: String, keys: [String]) async throws {
    // 05 票终审：zcode 只有只通知卡（options 恒空），代答不可达——headless
    // 不弹权限、Desktop 对话框无外部手柄、app-server 账号墙（mini-spike 三路全死）
    throw writeUnsupported()
  }

  /// 会话存在性（db 读失败 fail-closed：报 UNAVAILABLE 而不是误判 noSuchTerminal）。
  private func requireSession(_ terminal: String) throws -> ZcSessionRow {
    let session: ZcSessionRow?
    do { session = try db.session(id: terminal) }
    catch { throw dbUnavailable(error) }
    guard let session else { throw ChatSourceError.noSuchTerminal(terminal) }
    return session
  }

  /// 外部在途 = 回合在途 + 有活 presence。只看在途会把「信号打断后的 user/NULL
  /// 尾行」（CLI 打断不清尾行 finish，04 实测）误判成永久忙；死 presence 不拦发送。
  /// db 读失败 fail-closed（「失败要响」，不能静默放行写入）。
  private func externallyBusy(_ terminal: String) throws -> Bool {
    let signals: [String: (role: String, finish: String?, lastRowid: Int64)]
    do { signals = try db.lastMessageSignals() }
    catch { throw dbUnavailable(error) }
    guard let signal = signals[terminal],
      zcodeTurnInFlight(lastRole: signal.role, lastFinish: signal.finish)
    else { return false }
    let presence: Set<String>
    do { presence = try db.presenceSessionIds() }
    catch { throw dbUnavailable(error) }
    return presence.contains(terminal)
  }

  /// 受理后回合事件的兜底消费：失败进日志（手机端状态会经读路径回落，
  /// 失败原因在本行可见——协议无 error 事件，这是不改协议的诚实上限）。
  /// 主动打断不算「失败」，措辞降级（评审 P3）。
  private func drainTurnEvents(_ handle: ZcodeTurnHandle) {
    Task { [log] in
      for await event in handle.events {
        if case .failed(let reason) = event {
          if reason.contains("已打断") {
            log("zcode 会话 \(handle.sessionId) \(reason)")
          } else {
            log("zcode 会话 \(handle.sessionId) 回合失败: \(reason)")
          }
        }
      }
    }
  }

  private func dbUnavailable(_ error: Error) -> RPCError {
    RPCError(code: .unavailable, message: "zcode 库读取失败，稍后再试: \(error)")
  }

  private func writeUnsupported() -> RPCError {
    RPCError(code: .unimplemented, message: "zcode 写路径未实现（zcode-agent 04 票）")
  }
}

/// 工具 part 是否还在跑（盯梢登记的判据；与 normalize 的 result 回填同源语义）。
func zcodePartUnsettled(_ data: String) -> Bool {
  guard let parsed = HcJSON.parse(Data(data.utf8))?.object,
    parsed["type"]?.string == "tool"
  else { return false }
  return parsed["state"]?.object?["status"]?.string == "running"
}

/// zcode 会话消息的 proto 映射（source 字段与 hc 的 ``toProto(_:)`` 分叉点）。
private func zcodeToProto(_ m: ChatMsg) -> Herdr_Chat_V1_ChatMessage {
  var proto = toProto(m)
  proto.source = .zcode
  return proto
}
