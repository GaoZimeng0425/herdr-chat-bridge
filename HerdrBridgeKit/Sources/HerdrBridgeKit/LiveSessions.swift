import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 实时会话台（mods-live-channel 02）：按会话号各存一份小状态——Mods 是否报到过、这一轮进行中的各块
/// （每块存「到目前为止的全文」）、最近落盘的消息（会话文件比 Mods 的上报晚 0.1–8.7 秒才写出，
/// 重新打开时补发）、哪些 Open 流开着它。Mods 的上报经 ``ingest(_:)`` 进来，只发给开着这条会话的流；
/// 同一会话开着几条连接，各发各的。
///
/// 没有任何定时器：暂存的过期、条目的清理，都在「下一份上报到达」「hc 表变了」时顺手做。
/// 一轮结束就丢掉进行中的块；已落盘的消息每条会话只留最近 ``Options/recentLimit`` 条；
/// 终端结束（或已不再是这个会话）的条目整条清掉。
public actor LiveSessions {

  public struct Options: Sendable {
    public var claudeDir: URL?
    public var log: @Sendable (String) -> Void
    public var now: @Sendable () -> ContinuousClock.Instant
    /// 对不上终端的上报最多暂存多久。对不上是暂时的：Claude 刚起 pid 文件还没写出来、
    /// bridge 刚起 hc 表还没跟上——那几秒里的上报先留着，对上了按序补上。
    public var parkTTL: Duration
    /// 同一会话两次反查 `sessions/` 目录的最短间隔（对不上时每份上报都会想再查一次；hc 表变过不受它限）。
    public var lookupInterval: Duration
    /// 每条会话留多少条最近落盘的消息：盖住「说完了、文件还没写出最后一条」的窗口。
    public var recentLimit: Int

    public init(
      claudeDir: URL? = nil,
      log: @escaping @Sendable (String) -> Void = { _ in },
      now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
      parkTTL: Duration = .seconds(30),
      lookupInterval: Duration = .seconds(1),
      recentLimit: Int = 32
    ) {
      self.claudeDir = claudeDir
      self.log = log
      self.now = now
      self.parkTTL = parkTTL
      self.lookupInterval = lookupInterval
      self.recentLimit = recentLimit
    }
  }

  /// 暂存区的上限：单会话的条数与字节、全局的字节。先到先丢。
  private static let parkCountLimit = 256
  private static let parkBytesPerSession = 1 << 20
  private static let parkBytesTotal = 8 << 20

  public init(hc: HcClient, options: Options = Options()) {
    self.hc = hc
    self.options = options
  }

  private let hc: HcClient
  private let options: Options

  /// 进行中的块的键：哪一轮的哪一次请求的第几块。`block` 是响应里内容块的下标，一轮里每次请求都从 0 起。
  private struct BlockKey: Hashable {
    var step: ModsStep
    var block: Int
  }

  private struct Block {
    var id: String
    var key: BlockKey
    var kind: ModsBlockKind
    /// 到目前为止的全文
    var text: String
  }

  /// 一条开着的 Open 流。`sentIds` = 这条流已经有了的消息编号（快照里的 + 落盘取代发过的）：
  /// 已有就整条覆盖（update），没有就追加（append）。
  private struct Subscriber {
    let continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
    let terminal: String
    var sentIds: Set<String>
  }

  private struct Entry {
    /// 最近一次对上的 hc 终端（同一会话被两个进程打开时可能不止一个）。
    var terminals: Set<String> = []
    var connected = false
    var blocks: [Block] = []
    /// 临时块 id：每条会话一个递增计数，一轮之内必不重复。
    var nextBlock = 1
    /// 这一轮的归一化状态（同一请求的各行靠它归成一条消息）；一轮结束换新的。
    var normalizer = TranscriptNormalizer(terminal: "")
    /// 之前几轮落盘的消息（有界），给「文件还没写出来」时打开的流重放。
    var recent: [ChatMsg] = []
    var subscribers: [UUID: Subscriber] = [:]
  }

  private struct ParkedItem {
    var report: ModsReport
    /// 什么时候到的（过期按它算：重试失败再放回去时不重置）。
    var at: ContinuousClock.Instant
    var bytes: Int
  }

  private var sessions: [String: Entry] = [:]
  private var parked: [String: [ParkedItem]] = [:]
  /// 暂存期间因超出上限丢掉的条数（会话号 → 条数），补处理或过期时一并记进日志。
  private var parkedDropped: [String: Int] = [:]
  private var parkedBytes = 0
  /// 最近一次反查 `sessions/` 目录的时刻（会话号 → 时刻）。
  private var lastLookup: [String: ContinuousClock.Instant] = [:]
  /// hc 表变过之后要立刻再查一次的会话。
  private var retryNow: Set<String> = []

  /// 待处理的上报，按到达顺序排成一队、一次处理一份：对终端的查询中间会让出 actor，
  /// 不排队的话前后两份上报可能倒序落地。probe = 从暂存区取出来重试的那份。
  private struct Queued {
    var item: ParkedItem
    var probe = false
  }
  private var queue: [Queued] = []
  private var draining = false
  private var dropHcChange: (@Sendable () async -> Void)?

  // MARK: - 上报

  /// 一份上报进来：上报入口解析之后交进来（HTTP 收到的对象原样），测试也从解析之后那个口直接喂。
  /// 只入队、马上返回——处理按到达顺序排在后面做（中间要查终端，会让出 actor）。
  public func ingest(_ report: ModsReport) {
    // 子代理的上报带着主会话号和 agentId（票 00 实测）：Mods 侧丢，这里再挡一道
    guard report.agentId == nil else { return }
    queue.append(Queued(item: ParkedItem(report: report, at: options.now(), bytes: report.sizeEstimate)))
    kick()
  }

  private func kick() {
    guard !draining else { return }
    draining = true
    Task { await self.drain() }
  }

  private func drain() async {
    expireParked()
    while !queue.isEmpty {
      let queued = queue.removeFirst()
      await process(queued)
    }
    draining = false
  }

  /// probe = 这一份是从暂存区取出来重试的最旧一份（见 ``hcChanged(_:_:)``）：对上了它排在暂存的前面，
  /// 还对不上就放回队首，先后次序不乱。
  private func process(_ queued: Queued) async {
    let item = queued.item
    let sid = item.report.sessionId
    guard let terminals = await resolve(item.report) else {
      park(item, atFront: queued.probe)
      return
    }
    lastLookup[sid] = nil
    var entry = sessions[sid] ?? Entry()
    entry.terminals = terminals
    sessions[sid] = entry
    let waiting = parked.removeValue(forKey: sid) ?? []
    if !waiting.isEmpty {
      let dropped = parkedDropped.removeValue(forKey: sid) ?? 0
      parkedBytes -= waiting.reduce(0) { $0 + $1.bytes }
      let more = dropped > 0 ? "（另有 \(dropped) 条超出暂存上限已丢）" : ""
      options.log(
        "mods: 会话 \(sid) 对上了终端 \(terminals.sorted().joined(separator: ","))，补处理暂存的 \(waiting.count) 条上报\(more)"
      )
    }
    // 按到达先后落地：这一份是新来的就排在暂存的后面，是重试的就排在前面
    if queued.probe { apply(item.report, sid: sid) }
    for waiting_item in waiting { apply(waiting_item.report, sid: sid) }
    if !queued.probe { apply(item.report, sid: sid) }
  }

  /// 上报对到 hc 终端：对得上给出终端集合，对不上返回 nil（调用方暂存）。
  ///
  /// 上报自带终端号时走快路径——那个终端是 agent、且它前台进程的 pid 文件就是这个会话——只读一个文件。
  /// 否则反查 `sessions/` 目录拿 pid，再在 hc 终端表里按前台进程号找 agent 终端。上报自带的终端号
  /// 与反查结果不一致时记日志、以反查为准；同一会话被两个进程打开（反查给出两个终端）时，
  /// 以每份上报自带的终端号为准。
  private func resolve(_ report: ModsReport) async -> Set<String>? {
    let sid = report.sessionId
    if let term = report.terminal, let row = await hc.get(term), row.isAgent,
      let pid = row.foreground?.pid, sessionId(pid: pid, claudeDir: options.claudeDir) == sid
    {
      return [term]
    }
    let now = options.now()
    let again = retryNow.remove(sid) != nil
    if let last = lastLookup[sid], !again, now - last < options.lookupInterval { return nil }
    lastLookup[sid] = now
    let pids = Set(pids(forSession: sid, claudeDir: options.claudeDir))
    let candidates = Set(
      await hc.terminals().filter { $0.isAgent && $0.foreground?.pid.map(pids.contains) == true }.map(\.address))
    guard !candidates.isEmpty else { return nil }
    if let term = report.terminal, !candidates.contains(term) {
      options.log(
        "mods: 会话 \(sid) 的上报自带终端 \(term)，与反查结果 \(candidates.sorted().joined(separator: ",")) 不一致，按反查结果")
    }
    if candidates.count > 1, let term = report.terminal, candidates.contains(term) { return [term] }
    return candidates
  }

  // MARK: - 暂存

  private func park(_ item: ParkedItem, atFront: Bool) {
    let sid = item.report.sessionId
    var items = parked[sid] ?? []
    if atFront { items.insert(item, at: 0) } else { items.append(item) }
    parked[sid] = items
    parkedBytes += item.bytes
    trimParked(sid)
  }

  /// 超出上限先丢最旧的（多是正文片段；这一段落盘后会被正式消息整条取代）。
  private func trimParked(_ touched: String) {
    if var items = parked[touched] {
      var bytes = items.reduce(0) { $0 + $1.bytes }
      while items.count > LiveSessions.parkCountLimit || bytes > LiveSessions.parkBytesPerSession {
        let oldest = items.removeFirst()
        bytes -= oldest.bytes
        parkedBytes -= oldest.bytes
        parkedDropped[touched, default: 0] += 1
      }
      parked[touched] = items
    }
    while parkedBytes > LiveSessions.parkBytesTotal {
      // 全局超限：丢所有暂存里最旧的那一份
      guard
        let (sid, _) = parked.compactMap({ key, value in value.first.map { (key, $0.at) } })
          .min(by: { $0.1 < $1.1 })
      else { break }
      guard let oldest = parked[sid]?.first else { break }
      parked[sid]?.removeFirst()
      if parked[sid]?.isEmpty == true { parked[sid] = nil }
      parkedBytes -= oldest.bytes
      parkedDropped[sid, default: 0] += 1
    }
  }

  private func expireParked() {
    let now = options.now()
    for (sid, items) in parked {
      guard let first = items.first, now - first.at >= options.parkTTL else { continue }
      parked[sid] = nil
      parkedBytes -= items.reduce(0) { $0 + $1.bytes }
      lastLookup[sid] = nil
      let dropped = parkedDropped.removeValue(forKey: sid) ?? 0
      options.log("mods: 会话 \(sid) 的上报对不上任何终端，暂存超过 \(options.parkTTL) 丢弃 \(items.count + dropped) 条")
    }
  }

  // MARK: - 一份上报落到会话上

  private func apply(_ report: ModsReport, sid: String) {
    guard var entry = sessions[sid] else { return }
    switch report.event {
    case .hello(let plugin):
      // Mods 刚起（会话启动）：上一轮没落盘的半截作废，已落盘的挪进 recent；Mods 报到过的事实记下
      let stale = entry.blocks.map(\.id)
      finishTurn(&entry)
      let wasConnected = entry.connected
      entry.connected = true
      sessions[sid] = entry
      if !stale.isEmpty { send(sid, .drop(stale)) }
      if !wasConnected {
        options.log("mods: 会话 \(sid) 的 Mods 已报到" + (plugin.map { "（\($0)）" } ?? ""))
        send(sid, .modsState(true))
      }
    case .delta(let step, let blockIndex, let kind, let text):
      let key = BlockKey(step: step, block: blockIndex)
      if let i = entry.blocks.firstIndex(where: { $0.key == key }) {
        entry.blocks[i].text += text
        let id = entry.blocks[i].id
        sessions[sid] = entry
        send(sid, .delta(id: id, text: text))
      } else {
        let block = Block(id: "b\(entry.nextBlock)", key: key, kind: kind, text: text)
        entry.nextBlock += 1
        entry.blocks.append(block)
        sessions[sid] = entry
        send(sid, .started(id: block.id, kind: kind))
        send(sid, .delta(id: block.id, text: text))
      }
    case .append(let step, let uuid, let message):
      var normalizer = entry.normalizer
      let touched = normalizer.apply(
        LiveSessions.record(step: step, uuid: uuid, time: report.time, message: message), mark: 0)
      entry.normalizer = normalizer
      // 空的思考行（Opus 5.5 实测）开得了消息、出不了消息：没有可显示的内容就不发
      if let i = touched, i < entry.normalizer.messages.count, !entry.normalizer.messages[i].parts.isEmpty {
        // 这次请求里与这一行同一种类的进行中的块被它取代（思考行撤思考的，正文行撤正文的——
        // 思考块先落盘时正文还在往外流，不能一起撤）
        let kinds = LiveSessions.blockKinds(of: message)
        let replaced = entry.blocks.filter { $0.key.step == step && kinds.contains($0.kind) }.map(\.id)
        entry.blocks.removeAll { $0.key.step == step && kinds.contains($0.kind) }
        sessions[sid] = entry
        send(sid, .commit(drop: replaced, message: entry.normalizer.messages[i]))
      } else {
        sessions[sid] = entry
      }
    case .turnDone:
      // 这一轮结束（含被打断）：没落盘的半截作废——历史里没有它，屏幕上也不留
      let stale = entry.blocks.map(\.id)
      finishTurn(&entry)
      sessions[sid] = entry
      if !stale.isEmpty { send(sid, .drop(stale)) }
      send(sid, .turnDone)
    }
  }

  /// 一行助手记录的内容块对应哪几种进行中的块（思考、正文；工具块留给 06 票）。
  private static func blockKinds(of message: [String: HcJSON]) -> Set<ModsBlockKind> {
    Set((message["content"]?.array ?? []).compactMap { block in
      switch block["type"]?.string {
      case "text": return .text
      case "thinking": return .thinking
      default: return nil
      }
    })
  }

  /// 一轮收尾：已落盘的消息挪进 recent（有界），进行中的块全丢，归一化状态换新的。
  private func finishTurn(_ entry: inout Entry) {
    let landed = entry.normalizer.messages.filter { !$0.parts.isEmpty }
    entry.recent = Array((entry.recent + landed).suffix(options.recentLimit))
    entry.normalizer = TranscriptNormalizer(terminal: "")
    entry.blocks = []
  }

  /// 上报里的记录 → 会话文件那一行的形状，喂给与读文件同一套归一化。
  /// 事件原样给的 `message` 没有 `id`，而文件按 `message.id` 把同一请求的各行归成一条消息
  /// （消息编号 = 首行的 uuid）：这里用请求（turnId + 序号）顶替，分组结果与文件一致——一条请求一条消息。
  private static func record(
    step: ModsStep, uuid: String, time: Date, message: [String: HcJSON]
  ) -> [String: HcJSON] {
    var row = message
    if message["type"]?.string == "assistant" { row["id"] = .string("live:\(step.turn)/\(step.index)") }
    return [
      "type": message["type"] ?? "assistant",
      "uuid": .string(uuid),
      "timestamp": .string(time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))),
      "message": .object(row),
    ]
  }

  // MARK: - 发给开着的流

  private enum Out {
    case started(id: String, kind: ModsBlockKind)
    case delta(id: String, text: String)
    /// 落盘取代：先撤掉这些临时块，再并入正式消息。
    case commit(drop: [String], message: ChatMsg)
    case drop([String])
    case turnDone
    case modsState(Bool)
  }

  private func send(_ sid: String, _ out: Out) {
    guard var entry = sessions[sid] else { return }
    for (id, subscriber) in entry.subscribers {
      var subscriber = subscriber
      let kind: Bridge_V1_ChatLive.OneOf_Kind
      switch out {
      case .started(let blockId, let blockKind):
        kind = .started(.with { $0.blockID = blockId; $0.kind = LiveSessions.proto(blockKind) })
      case .delta(let blockId, let text):
        kind = .delta(.with { $0.blockID = blockId; $0.text = text })
      case .drop(let ids): kind = .drop(.with { $0.blockIds = ids })
      case .turnDone: kind = .turnDone(.init())
      case .modsState(let connected): kind = .modsState(.with { $0.connected = connected })
      case .commit(let drop, let message):
        var proto = toProto(message)
        proto.terminal = subscriber.terminal
        if subscriber.sentIds.contains(message.id) {
          kind = .commit(.with { $0.dropBlockIds = drop; $0.update = proto })
        } else {
          subscriber.sentIds.insert(message.id)
          kind = .commit(.with { $0.dropBlockIds = drop; $0.append = proto })
        }
      }
      entry.subscribers[id] = subscriber
      subscriber.continuation.yield(.live(.with { $0.terminal = subscriber.terminal; $0.kind = kind }))
    }
    sessions[sid] = entry
  }

  private static func proto(_ kind: ModsBlockKind) -> Bridge_V1_LiveBlockKind {
    kind == .thinking ? .thinking : .text
  }

  private static func started(_ block: Block, terminal: String) -> Bridge_V1_ChatEvent.OneOf_Kind {
    .live(.with {
      $0.terminal = terminal
      $0.kind = .started(.with { $0.blockID = block.id; $0.kind = proto(block.kind) })
    })
  }

  // MARK: - Open 流的订阅

  /// 打开会话时原子地做三件事：记下这条流已有哪些消息编号（快照里的）、把重放事件排进这条流、
  /// 登记为这条会话的订阅者——同一拍里完成，重放之后到的事件才是增量，中间不会漏也不会重。
  /// 重放 = 快照里没有的已完成消息（append），再是每个进行中的块的 started 和带全文的 delta。
  /// 返回打开这一刻 Mods 是否已报到，和退订用的 id。没有会话号（pid 文件还没写出来）= 不订阅实时内容。
  func subscribe(
    sessionId: String?, terminal: String, knownIds: [String],
    continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
  ) -> (connected: Bool, id: UUID) {
    guard let sessionId else { return (false, UUID()) }
    var entry = sessions[sessionId] ?? Entry()
    let id = UUID()
    var sent = Set(knownIds)
    for message in entry.recent + entry.normalizer.messages where !message.parts.isEmpty && !sent.contains(message.id) {
      sent.insert(message.id)
      var proto = toProto(message)
      proto.terminal = terminal
      continuation.yield(.live(.with {
        $0.terminal = terminal
        $0.kind = .commit(.with { $0.dropBlockIds = []; $0.append = proto })
      }))
    }
    for block in entry.blocks {
      continuation.yield(LiveSessions.started(block, terminal: terminal))
      continuation.yield(.live(.with {
        $0.terminal = terminal
        $0.kind = .delta(.with { $0.blockID = block.id; $0.text = block.text })
      }))
    }
    entry.subscribers[id] = Subscriber(continuation: continuation, terminal: terminal, sentIds: sent)
    sessions[sessionId] = entry
    return (entry.connected, id)
  }

  func unsubscribe(sessionId: String?, id: UUID) {
    guard let sessionId, var entry = sessions[sessionId] else { return }
    entry.subscribers[id] = nil
    sessions[sessionId] = entry
    // 没人开着、Mods 也没报到过、什么都没留下的条目不占地方
    if entry.subscribers.isEmpty && !entry.connected && entry.blocks.isEmpty && entry.terminals.isEmpty
      && entry.recent.isEmpty && entry.normalizer.messages.isEmpty
    {
      sessions[sessionId] = nil
    }
  }

  // MARK: - hc 表的变化

  /// 挂上 hc 的变化：暂存的上报再试、终端没了的条目清掉。返回摘钩子。
  public func follow() async -> @Sendable () async -> Void {
    let drop = await hc.onChange { [weak self] changed, kind in
      await self?.hcChanged(changed, kind)
    }
    dropHcChange = drop
    return { [weak self] in await self?.unfollow() }
  }

  private func unfollow() async {
    if let drop = dropHcChange { await drop() }
    dropHcChange = nil
  }

  private func hcChanged(_ changed: [String], _ kind: HcClient.ChangeKind) async {
    // hc 表变了，暂存着的可能现在对得上：每个会话取最旧的一份排到队首去试；
    // 试成了 process 会把该会话暂存的一并按序补上
    if !parked.isEmpty {
      var probes: [Queued] = []
      for sid in parked.keys.sorted() {
        guard var items = parked[sid], !items.isEmpty else { continue }
        let probe = items.removeFirst()
        parked[sid] = items.isEmpty ? nil : items
        parkedBytes -= probe.bytes
        retryNow.insert(sid)
        probes.append(Queued(item: probe, probe: true))
      }
      queue.insert(contentsOf: probes, at: 0)
      kick()
    }
    // 终端结束了、或已不再是这个会话（/clear、/resume、Claude 退出）：条目整条清掉
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    for (sid, entry) in sessions where !entry.terminals.isEmpty {
      guard kind == .snapshot || !entry.terminals.isDisjoint(with: changed) else { continue }
      let stillThere = entry.terminals.contains { term in
        guard let row = table[term], row.state == .live, let pid = row.foreground?.pid else { return false }
        // pid 文件读不出来（正在改写）时拿不准，当它还在
        guard let current = sessionId(pid: pid, claudeDir: options.claudeDir) else { return true }
        return current == sid
      }
      if !stillThere { sessions[sid] = nil }
    }
  }

  // MARK: - 给测试看的计数（业务逻辑不读）

  struct Progress: Equatable, Sendable {
    var blocks: Int
    var parked: Int
  }

  /// 这条会话眼下进行中的块数、暂存着的上报数——「一轮结束后归零」用计数断言，不看全进程内存。
  func inProgress(sessionId: String) -> Progress {
    Progress(blocks: sessions[sessionId]?.blocks.count ?? 0, parked: parked[sessionId]?.count ?? 0)
  }

  var sessionCount: Int { sessions.count }

  /// 等到队列里的上报都处理完（测试在喂完上报、断言内部计数之前调）。
  func settle() async {
    while draining || !queue.isEmpty {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  func modsConnected(sessionId: String) -> Bool { sessions[sessionId]?.connected ?? false }

  func landedCount(sessionId: String) -> Int { sessions[sessionId]?.recent.count ?? 0 }
}
