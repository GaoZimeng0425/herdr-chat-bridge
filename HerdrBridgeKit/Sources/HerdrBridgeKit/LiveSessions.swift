import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 实时会话台（mods-live-channel 02）：按「会话号 + 终端」各存一份小状态——Mods 是否报到过、这一轮进行中的各块
/// （每块存「到目前为止的全文」）、最近落盘的消息（会话文件比 Mods 的上报晚 0.1–8.7 秒才写出，
/// 重新打开时补发）、哪些 Open 流开着它。Mods 的上报经 ``ingest(_:)`` 进来，只发给开着「这个终端上的这条
/// 会话」的流；同一会话开着几条连接，各发各的；同一会话被两个进程打开（`claude --resume`）时两边各一份、
/// 互不干扰——每份上报带着自己所在终端的终端号，只动自己那一份。
///
/// 没有任何定时器：暂存的过期、条目的清理，都在「下一份上报到达」「hc 表变了」时顺手做。
/// 一轮结束就丢掉进行中的块；已落盘的消息每份状态只留最近 ``Options/recentLimit`` 条；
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
    /// 每份状态留多少条最近落盘的消息：盖住「说完了、文件还没写出最后一条」的窗口。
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

  /// 一份实时状态的键：哪个会话、在哪个终端上。Open 流按它订阅，上报按它落地。
  /// `sessionId` 为 nil = 打开时会话号还不知道（进程文件还没写出来）：只挂流、不会有上报落到它上面，
  /// 这个终端第一次对上某个会话号就按会话切换处理。
  private struct Key: Hashable {
    var sessionId: String?
    var terminal: String
  }

  private struct Block {
    var id: String
    var key: ModsBlockKey
    var kind: ModsBlockKind
    /// 到目前为止的全文（hello 按它对前缀，所以思考也存全文，不截）
    var text: String
    /// 工具块：真正的工具名与一句话说明（06 票）；别的块为空。
    var toolName = ""
    var summary = ""
    /// 上一轮留下的半截（07 票）：一轮结束（含被打断）时已经显示、却还没落盘的——有字的正文 / 思考、工具卡。
    /// 不撤，留到下一轮开始；期间迟到的落盘行照常取代它（打断后引擎补写合成行，实测晚约 1.1 秒）。
    /// Mods 不再交代它（心跳对齐时不按「Mods 手上已没有」撤）。
    var leftover = false

    /// 发给手机的那一份：思考沿用历史的显示长度上限（2000 字 + …），其余原样。
    var shown: String { kind == .thinking ? truncateThinking(text) : text }
  }

  /// 一条开着的 Open 流。`sentIds` = 这条流已经有了的消息编号（快照里的 + 落盘取代发过的）：
  /// 已有就整条覆盖（update），没有就追加（append）。
  private struct Subscriber {
    let continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation
    var sentIds: Set<String>
    /// 终端换了会话（票 10）：这条流已收到 reset、已从旧会话退订，交给 Open 那边读新会话的快照、
    /// 再经 `subscribe(…snapshot:)` 用同一个订阅 id 订回来。
    let reopen: @Sendable () -> Void
  }

  private struct Entry {
    var connected = false
    /// 这一轮还在进行（07 票）：重放完进行中的块，一轮已经结束的补一条 turn_done——手机的光标跟着 started 亮、
    /// turn_done 灭，打开空闲会话（只挂着上一轮的半截或排队的话）时不该亮。
    var turnActive = false
    var blocks: [Block] = []
    /// 临时块 id：每份状态一个递增计数，一轮之内必不重复。
    var nextBlock = 1
    /// 这一轮的归一化状态（同一请求的各行靠它归成一条消息）；一轮结束换新的。
    var normalizer = TranscriptNormalizer(terminal: "")
    /// 之前几轮落盘的消息（有界），给「文件还没写出来」时打开的流重放。
    var recent: [ChatMsg] = []
    var subscribers: [UUID: Subscriber] = [:]
    /// 新路（message-model 03 / 04）：开着的 OpenProjected 流各登记一个，Mods 送来的行与流式事件原样交给它们。
    var projectedSubscribers: [UUID: ProjectedSubscriber] = [:]
    /// 最近原样转发的行（有界）：会话文件比 Mods 的上报晚写，打开时文件里还没有的，订阅时先补给它（按 uuid 去重）。
    var recentRows: [ModsRow] = []
    var recentRowBytes = 0
    /// 新路进行中区域的当前快照（与投影层同一套值类型）：后来打开会话时据此补发正在说的那段全文与光标。
    var projectedLive = ProjectedLiveArea()
    /// 本轮已通过 `row` 落盘的工具调用号（用于挡住先落盘后到的 `tool.call` 与 `hello` 重开工具卡）；一轮结束清空。
    var projectedLandedTools: Set<String> = []
    /// Mods `$.command.list()` 上报的当前会话命令清单（保留 Claude 原生顺序）。
    var commands: [CatalogCommand] = []
  }

  /// 一条开着的 OpenProjected 流（新路）。`switched`：终端换了会话——这条流该结束、让手机重开（重开 = 重发整串）。
  struct ProjectedSubscriber: Sendable {
    let seed: @Sendable ([ModsRow], ProjectedLiveArea) -> Void
    let receive: @Sendable (ProjectedInput) -> Void
    let switched: @Sendable () -> Void
    /// 往上翻页（message-model 07）：从这条流常驻的整投影取编号之前的几条；编号不在它的整串里 → nil。
    let page: @Sendable (_ before: String, _ limit: Int) -> Bridge_V1_ProjectedHistoryReply?
    /// 按引用取图（message-model 08）：这条流打开时读的那份会话文件；还没读完 → nil。
    let imageSource: @Sendable () -> ProjectedImageSource?
  }

  /// 每份状态留多少行最近原样转发的行：盖住「Mods 报了、文件还没写出来」的窗口（实测 0.1–8.7 秒）。
  /// 条数与字节两道上限，先到先丢最旧的（没人开着新路时也留着：Mods 不知道手机开没开试验开关）。
  static let recentRowLimit = 128
  static let recentRowBytes = 1 << 20

  private struct ParkedItem {
    var report: ModsReport
    /// 什么时候到的（过期按它算：重试失败再放回去时不重置）。
    var at: ContinuousClock.Instant
    var bytes: Int
  }

  private var sessions: [Key: Entry] = [:]
  /// 每个终端眼下对上的会话号、最近一次换会话的序号（票 10）。重开要读文件、会让出 actor，读的期间终端可能
  /// 又换了会话（A→B→C）：订回来时对一下，换过、且读到的已不是眼下的会话，就再 reset 一次。终端没了时清掉。
  private var terminalSessions: [String: TerminalSession] = [:]
  /// 换会话的全局序号，只增不减：终端的记录清掉再建也不会撞上某个重开手里的旧值。
  private var switchSerial = 0

  private struct TerminalSession {
    var sessionId: String
    var lastSwitch: Int
  }
  private var parked: [String: [ParkedItem]] = [:]
  /// 暂存期间因超出上限丢掉的条数（会话号 → 条数），补处理或过期时一并记进日志。
  private var parkedDropped: [String: Int] = [:]
  private var parkedBytes = 0
  /// 最近一次反查 `sessions/` 目录的时刻（会话号 → 时刻）。
  private var lastLookup: [String: ContinuousClock.Instant] = [:]
  /// hc 表变过之后要立刻再查一次的会话。
  private var retryNow: Set<String> = []

  /// 待处理的工作，按到达顺序排成一队、一次处理一份：对终端的查询中间会让出 actor，
  /// 不排队的话前后两份上报可能倒序落地。`.probe` = hc 表变了之后「把这个会话暂存里最旧的一份再试一次」
  /// 的标记——只记会话号，轮到它时才去暂存区取：提前取出来入队的话，同一会话正好有上报在途时先后次序会乱。
  private enum Queued {
    case report(ParkedItem)
    case probe(sessionId: String)
  }
  private var queue: [Queued] = []
  private var draining = false
  private var dropHcChange: (@Sendable () async -> Void)?

  // MARK: - 上报

  /// 一份上报进来：上报入口解析之后交进来（HTTP 收到的对象原样），测试也从解析之后那个口直接喂。
  /// 只入队、马上返回——处理按到达顺序排在后面做（中间要查终端，会让出 actor）。
  public func ingest(_ report: ModsReport) {
    // 子代理的上报带着主会话号和 agentId（票 00 实测）：Mods 侧丢，这里再挡一道。原样转发的行（新路）不在这里挑：
    // 子代理的行进不进主列表归投影层
    if case .row = report.event {} else { guard report.agentId == nil else { return } }
    queue.append(.report(ParkedItem(report: report, at: options.now(), bytes: report.sizeEstimate)))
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

  /// probe（见 ``Queued``）：试成了它排在暂存的前面，还对不上就放回队首，先后次序不乱。
  private func process(_ queued: Queued) async {
    let item: ParkedItem
    let probe: Bool
    switch queued {
    case .report(let fresh):
      item = fresh
      probe = false
    case .probe(let sid):
      // 轮到它的时候，这条会话的暂存可能已被别的路径补处理完了
      guard var items = parked[sid], let oldest = items.first else { return }
      item = oldest
      probe = true
      items.removeFirst()
      parked[sid] = items.isEmpty ? nil : items
      parkedBytes -= oldest.bytes
    }
    let sid = item.report.sessionId
    guard let terminals = await resolve(item.report) else {
      park(item, atFront: probe)
      return
    }
    lastLookup[sid] = nil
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
    var sequence = probe ? [item.report] : []
    sequence.append(contentsOf: waiting.map(\.report))
    if !probe { sequence.append(item.report) }
    // 对上的每个终端各有一份状态（上报自带终端号时只有一个），同一串上报落到每一份上
    for terminal in terminals.sorted() {
      switchTerminal(terminal, to: sid)
      let key = Key(sessionId: sid, terminal: terminal)
      var entry = sessions[key] ?? Entry()
      for report in sequence { apply(report, to: &entry, terminal: terminal) }
      sessions[key] = entry
    }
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
        "mods: 会话 \(sid) 的上报自带终端 \(term)，与反查结果 \(candidates.sorted().joined(separator: ",")) 不一致，按反查结果"
      )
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

  // MARK: - 一份上报落到一份状态上

  private func apply(_ report: ModsReport, to entry: inout Entry, terminal: String) {
    switch report.event {
    case .row(let row):
      // 新路：原样交给开着的 OpenProjected 流，旧路的状态一概不动
      entry.recentRows.append(row)
      entry.recentRowBytes += report.sizeEstimate
      while entry.recentRows.count > Self.recentRowLimit || entry.recentRowBytes > Self.recentRowBytes,
        let oldest = entry.recentRows.first
      {
        entry.recentRows.removeFirst()
        entry.recentRowBytes -= HcJSON.object(oldest.message).encoded().count
      }
      if row.agentId == nil, row.door == "response" {
        entry.projectedLandedTools.formUnion(ProjectedLiveArea.toolUseIds(in: row.message))
      }
      forwardProjected(.row(row), to: &entry)
    case .hello(let plugin, let carried):
      // Mods 报到（会话启动、心跳、失败后的补报），并交代它手上进行中的各块：把手上的对齐成那一份。
      // 心跳不结束这一轮——这一轮里已落盘的消息、归一化状态都不动，否则每 5 秒一次心跳就把正在显示的内容清掉
      let wasConnected = entry.connected
      entry.connected = true
      if !wasConnected {
        options.log(
          "mods: 会话 \(report.sessionId) 在终端 \(terminal) 上的 Mods 已报到" + (plugin.map { "（\($0)）" } ?? ""))
        send(&entry, terminal: terminal, .modsState(true))
      }
      // bridge 在一轮中途重启：Mods 补报时手上有回复的块（不只是排队的话），这一轮还在说
      if carried.contains(where: { $0.kind != .userInput }) { entry.turnActive = true }
      alignBlocks(carried, in: &entry, terminal: terminal)
      forwardProjected(.hello(blocks: carried), to: &entry)
    case .tool(let id, let name, let summary):
      beginTurn(&entry, terminal: terminal)
      // 一次工具调用开始执行：开一张卡。同一个调用号只开一次（REPL 读超长输出时一个调用号下连着十几次 tool.call）；
      // 调用那一行已经落盘的（不经 REPL 的环境里它先于 tool.call）已是正式卡片，不再开
      let key = ModsBlockKey.tool(id)
      if !entry.blocks.contains(where: { $0.key == key }) && !entry.normalizer.hasTool(id) {
        start(&entry, key: key, kind: .tool, text: "", toolName: name, summary: summary, terminal: terminal)
      }
      forwardProjected(.tool(id: id, name: name, summary: summary), to: &entry)
    case .delta(let step, let blockIndex, let kind, let text):
      beginTurn(&entry, terminal: terminal)
      let key = ModsBlockKey.response(step: step, block: blockIndex)
      if let i = entry.blocks.firstIndex(where: { $0.key == key }) {
        grow(&entry, at: i, to: entry.blocks[i].text + text, terminal: terminal)
      } else {
        start(&entry, key: key, kind: kind, text: text, terminal: terminal)
      }
      forwardProjected(.delta(step: step, block: blockIndex, kind: kind, text: text), to: &entry)
    case .prompt(let id, let text, let queued):
      // 新路（message-model 05）：你说的话的占位由投影层出；命令与任务通知不是你说的话
      if spokenText(text) != nil { forwardProjected(.promptSubmitted(text: text, queued: queued), to: &entry) }
      beginTurn(&entry, terminal: terminal)
      // 与历史同一口径（spokenText）：剥掉系统标签后是空的、或是后台任务通知，就不是你说的话
      let key = ModsBlockKey.prompt(id)
      guard let said = spokenText(text), !entry.blocks.contains(where: { $0.key == key }) else { break }
      start(&entry, key: key, kind: .userInput, text: said, terminal: terminal)
    case .userAppend(let prompts, let uuid, let message):
      // 落的是你说的话（排队的那句）才算下一轮开始；工具结果行、打断提示这类不带你的话的用户行属于上一轮
      // （07 实测：打断后它们排在迟到的合成行前面到）
      if !prompts.isEmpty { beginTurn(&entry, terminal: terminal) }
      // 落的是哪几句输入由 Mods 配好（排队的几句被合成一行落盘时是几句）
      let ids = Set(prompts.map { ModsBlockKey.prompt($0) })
      land(
        LiveSessions.userRecord(uuid: uuid, time: report.time, message: message),
        replacing: { ids.contains($0.key) }, in: &entry, terminal: terminal)
    case .append(let step, let uuid, let message):
      // 同一请求里排在这一行前面（或与它同类）的进行中的块，都已被这一行取代：思考行落盘时只收
      // 思考的（正文还在往外流，不能收）；正文行落盘时连思考的一起收——哪怕思考行那一条上报丢了，也不留半截；
      // 工具调用那一行落盘时正文也必然写完了（06 票）。这一行里的工具调用各自取代同一调用号的工具卡。
      // 合成行（step 为 nil）不属于哪次请求，只取代它自己的工具卡
      let frontier = LiveSessions.frontier(of: message) ?? -1
      let calls = LiveSessions.toolUseIds(in: message)
      land(
        LiveSessions.record(step: step, uuid: uuid, time: report.time, message: message),
        replacing: { block in
          if case .tool(let id) = block.key { return calls.contains(id) }
          return step != nil && block.key.step == step && LiveSessions.order(block.kind) <= frontier
        },
        in: &entry, terminal: terminal)
    case .turnDone(let aborted, let waiting):
      // 这一轮结束（含被打断，07 票）：已经显示出来的半截留在屏幕上，到下一轮开始才撤（beginTurn）；
      // 没有可显示的（空的思考、没被等着的用户输入）现在就撤。
      // 回复进行中发的那几句（排队）要等这一轮结束才落盘：Mods 说还在等的照常留着
      let stale = finishTurn(&entry, keeping: Set(waiting.map { ModsBlockKey.prompt($0) }))
      if !stale.isEmpty { send(&entry, terminal: terminal, .drop(stale)) }
      send(&entry, terminal: terminal, .turnDone)
      entry.projectedLandedTools = []
      forwardProjected(.turnDone(aborted: aborted), to: &entry)
    case .commands(let list):
      entry.commands = list
    case .usage:
      // 账户级读数由 ModsRouting 分流进用量板，不会走到这里；万一直接喂进来也不属于哪条会话
      break
    }
  }

  /// 更新新路进行中快照（给后来打开的流补发用），并原样转交给当前开着的所有 OpenProjected 流。
  private func forwardProjected(_ input: ProjectedInput, to entry: inout Entry) {
    entry.projectedLive.apply(input, landedTools: entry.projectedLandedTools)
    for subscriber in entry.projectedSubscribers.values { subscriber.receive(input) }
  }

  /// 一行记录落盘：喂给这一轮的归一化，撤掉被它取代的进行中的块，发落盘取代。这一行显示不出来（空的思考行、
  /// 带图片的用户行——历史里也不显示它）时没有正式消息可换，被取代的块照样撤：思考已经想完、那句话已经落盘。
  private func land(
    _ record: [String: HcJSON], replacing covered: (Block) -> Bool, in entry: inout Entry, terminal: String
  ) {
    var normalizer = entry.normalizer
    let touched = normalizer.apply(record, mark: 0)
    entry.normalizer = normalizer
    let replaced = entry.blocks.filter(covered).map(\.id)
    entry.blocks.removeAll(where: covered)
    if let i = touched, i < entry.normalizer.messages.count, !entry.normalizer.messages[i].parts.isEmpty {
      send(&entry, terminal: terminal, .commit(drop: replaced, message: entry.normalizer.messages[i]))
    } else if !replaced.isEmpty {
      send(&entry, terminal: terminal, .drop(replaced))
    }
  }

  /// 新起一块（id 在这里定）：started（工具块带名称与说明），再把全文（有的话）作为第一段追加发下去。
  private func start(
    _ entry: inout Entry, key: ModsBlockKey, kind: ModsBlockKind, text: String,
    toolName: String = "", summary: String = "", terminal: String
  ) {
    let block = Block(id: "b\(entry.nextBlock)", key: key, kind: kind, text: text, toolName: toolName, summary: summary)
    entry.nextBlock += 1
    entry.blocks.append(block)
    send(&entry, terminal: terminal, .started(block))
    if !block.shown.isEmpty { send(&entry, terminal: terminal, .delta(id: block.id, text: block.shown)) }
  }

  /// 一块长到新的全文：手机上那一份多出来的部分发下去（思考过了显示上限就不再多出来；空的片段什么都不发）。
  private func grow(_ entry: inout Entry, at i: Int, to text: String, terminal: String) {
    let before = entry.blocks[i].shown
    entry.blocks[i].text = text
    let after = entry.blocks[i].shown
    guard after.count > before.count, after.hasPrefix(before) else { return }
    send(&entry, terminal: terminal, .delta(id: entry.blocks[i].id, text: String(after.dropFirst(before.count))))
  }

  /// 块的种类在响应里的先后：思考、正文、工具调用。用户输入不在响应里、工具卡按调用号认，都不按它收。
  private static func order(_ kind: ModsBlockKind) -> Int {
    switch kind {
    case .thinking: return 0
    case .text, .userInput: return 1
    case .tool: return 2
    }
  }

  /// 一行助手记录里的工具调用号（外壳工具也算：它们不出卡，取代不到什么）。
  private static func toolUseIds(in message: [String: HcJSON]) -> Set<String> {
    Set((message["content"]?.array ?? []).compactMap { block in
      block["type"]?.string == "tool_use" ? block["id"]?.string : nil
    })
  }

  /// 把进行中的块对齐成 Mods 交代的那一份（按「哪次请求的第几块」认同一块）：Mods 不再有的撤掉、新的建起来；
  /// 同一块 Mods 的全文以手上的为前缀时只把多出来的那段发下去（bridge 重启那几秒里漏掉的片段），
  /// 对不上前缀（Mods 重新起、内容变了）就撤掉旧的按新的重来。
  /// 上一轮留下的半截不参与对齐（Mods 一轮结束就不再交代它们）。
  private func alignBlocks(_ carried: [ModsLiveBlock], in entry: inout Entry, terminal: String) {
    let kept = Set(carried.map(\.key))
    let stale = entry.blocks.filter { !$0.leftover && !kept.contains($0.key) }.map(\.id)
    entry.blocks.removeAll { !$0.leftover && !kept.contains($0.key) }
    if !stale.isEmpty { send(&entry, terminal: terminal, .drop(stale)) }
    for block in carried {
      // 用户输入块存的是按历史口径剥过的正文，Mods 交代的是原文：同一口径（spokenText）处理了再比
      let spoken = block.kind == .userInput ? spokenText(block.text) : block.text
      guard let text = spoken else { continue }
      // 调用那一行已经落盘（hello 排在落盘之前发出、之后才到）：已是正式卡片
      if case .tool(let id) = block.key, entry.normalizer.hasTool(id) { continue }
      if let i = entry.blocks.firstIndex(where: { !$0.leftover && $0.key == block.key }) {
        if block.kind == entry.blocks[i].kind && text.hasPrefix(entry.blocks[i].text) {
          grow(&entry, at: i, to: text, terminal: terminal)
          continue
        }
        let old = entry.blocks.remove(at: i).id
        send(&entry, terminal: terminal, .drop([old]))
      }
      start(
        &entry, key: block.key, kind: block.kind, text: text, toolName: block.toolName, summary: block.summary,
        terminal: terminal)
    }
  }

  /// 一行助手记录里最靠后的那种块（思考、正文、工具调用）排在响应的第几位。没有可对应的块为 nil。
  private static func frontier(of message: [String: HcJSON]) -> Int? {
    (message["content"]?.array ?? []).compactMap { block -> ModsBlockKind? in
      switch block["type"]?.string {
      case "text": return .text
      case "thinking": return .thinking
      case "tool_use": return .tool
      default: return nil
      }
    }.map(order).max()
  }

  /// 一轮收尾：已落盘的消息挪进 recent（有界），归一化状态换新的。进行中的块：还在等落盘的用户输入照旧留着，
  /// 显示得出来的半截标成「上一轮留下的」留到下一轮开始，其余丢掉。返回丢掉的块（要发 drop 的）。
  private func finishTurn(_ entry: inout Entry, keeping kept: Set<ModsBlockKey>) -> [String] {
    let landed = entry.normalizer.messages.filter { !$0.parts.isEmpty }
    entry.recent = Array((entry.recent + landed).suffix(options.recentLimit))
    entry.normalizer = TranscriptNormalizer(terminal: "")
    entry.turnActive = false
    var dropped: [String] = []
    entry.blocks = entry.blocks.compactMap { block in
      if kept.contains(block.key) { return block }
      guard LiveSessions.lingers(block) else {
        dropped.append(block.id)
        return nil
      }
      var left = block
      left.leftover = true
      return left
    }
    return dropped
  }

  /// 一轮结束时这一块留不留在屏幕上（07 票）：工具卡留（打断后合成行迟到）；正文、思考有字才留。
  private static func lingers(_ block: Block) -> Bool {
    switch block.kind {
    case .tool: return true
    case .text, .thinking: return !block.text.isEmpty
    case .userInput: return false
    }
  }

  /// 下一轮开始（你的一句、新的片段、工具开始、排队的那句落盘）：上一轮留下的半截撤掉。
  /// 迟到的落盘行不算——助手行（打断后补写的合成行）、不带你的话的用户行（工具结果）都属于上一轮，
  /// 合成行照常原位取代半截。
  private func beginTurn(_ entry: inout Entry, terminal: String) {
    entry.turnActive = true
    let stale = entry.blocks.filter(\.leftover).map(\.id)
    guard !stale.isEmpty else { return }
    entry.blocks.removeAll(where: \.leftover)
    send(&entry, terminal: terminal, .drop(stale))
  }

  /// 上报里的用户记录 → 会话文件那一行的形状。事件给的 content 是「请求携带的形态」（块数组），文件里是
  /// 字符串：全是文字块时拼成字符串（与文件一致）；带图片等别的块时原样——文件里也不是字符串，历史不显示它。
  /// 文字块用换行拼：与 Mods 配原文时的拼法（register.js 的 contentText）是同一条规则，改一边要改另一边。
  private static func userRecord(uuid: String, time: Date, message: [String: HcJSON]) -> [String: HcJSON] {
    var row = message
    if let blocks = message["content"]?.array, !blocks.isEmpty,
      blocks.allSatisfy({ $0["type"]?.string == "text" && $0["text"]?.string != nil })
    {
      row["content"] = .string(blocks.compactMap { $0["text"]?.string }.joined(separator: "\n"))
    }
    return [
      "type": "user",
      "uuid": .string(uuid),
      "timestamp": .string(time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))),
      "message": .object(row),
    ]
  }

  /// 上报里的记录 → 会话文件那一行的形状，喂给与读文件同一套归一化。
  /// 事件原样给的 `message` 没有 `id`，而文件按 `message.id` 把同一请求的各行归成一条消息
  /// （消息编号 = 首行的 uuid）：这里用请求（turnId + 序号）顶替，分组结果与文件一致——一条请求一条消息。
  private static func record(
    step: ModsStep?, uuid: String, time: Date, message: [String: HcJSON]
  ) -> [String: HcJSON] {
    var row = message
    // 合成行没有所属请求：它在文件里自成一条消息（message.id 是一个 UUID），这里用行 uuid 顶替
    if message["type"]?.string == "assistant" {
      row["id"] = .string(step.map { "live:\($0.turn)/\($0.index)" } ?? "live-synthetic:\(uuid)")
    }
    return [
      "type": message["type"] ?? "assistant",
      "uuid": .string(uuid),
      "timestamp": .string(time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))),
      "message": .object(row),
    ]
  }

  // MARK: - 发给开着的流

  private enum Out {
    case started(Block)
    case delta(id: String, text: String)
    /// 落盘取代：先撤掉这些临时块，再并入正式消息。
    case commit(drop: [String], message: ChatMsg)
    case drop([String])
    case turnDone
    case modsState(Bool)
  }

  private func send(_ entry: inout Entry, terminal: String, _ out: Out) {
    for (id, subscriber) in entry.subscribers {
      var subscriber = subscriber
      let kind: Bridge_V1_ChatLive.OneOf_Kind
      switch out {
      case .started(let block):
        kind = LiveSessions.startedKind(block)
      case .delta(let blockId, let text):
        kind = .delta(.with { $0.blockID = blockId; $0.text = text })
      case .drop(let ids): kind = .drop(.with { $0.blockIds = ids })
      case .turnDone: kind = .turnDone(.init())
      case .modsState(let connected): kind = .modsState(.with { $0.connected = connected })
      case .commit(let drop, let message):
        var proto = toProto(message)
        proto.terminal = terminal
        if subscriber.sentIds.contains(message.id) {
          kind = .commit(.with { $0.dropBlockIds = drop; $0.update = proto })
        } else {
          subscriber.sentIds.insert(message.id)
          kind = .commit(.with { $0.dropBlockIds = drop; $0.append = proto })
        }
      }
      entry.subscribers[id] = subscriber
      subscriber.continuation.yield(.live(.with { $0.terminal = terminal; $0.kind = kind }))
    }
  }

  private static func proto(_ kind: ModsBlockKind) -> Bridge_V1_LiveBlockKind {
    switch kind {
    case .text: return .text
    case .thinking: return .thinking
    case .userInput: return .userInput
    case .tool: return .tool
    }
  }

  private static func startedKind(_ block: Block) -> Bridge_V1_ChatLive.OneOf_Kind {
    .started(.with {
      $0.blockID = block.id
      $0.kind = proto(block.kind)
      $0.toolName = block.toolName
      $0.summary = block.summary
    })
  }

  private static func started(_ block: Block, terminal: String) -> Bridge_V1_ChatEvent.OneOf_Kind {
    .live(.with {
      $0.terminal = terminal
      $0.kind = startedKind(block)
    })
  }

  // MARK: - Open 流的订阅

  /// 打开会话时原子地做三件事：记下这条流已有哪些消息编号（快照里的）、把重放事件排进这条流、
  /// 登记为「这个终端上的这条会话」的订阅者——同一拍里完成，重放之后到的事件才是增量，中间不会漏也不会重。
  /// 重放 = 快照里没有的已完成消息（append），再是每个进行中的块的 started 和带全文的 delta。
  /// 没有会话号（pid 文件还没写出来）= 先挂在「会话号未知」上，这个终端第一次对上会话号时按切换重开。
  ///
  /// `snapshot`：会话切换后重新订阅时给（首次打开时快照由服务层先写，不经这里）——带上此刻的 Mods 状态，
  /// 排在重放前面；这条流已经关了就不再登记（切换途中手机关流）。返回 Mods 此刻是否已为这条会话报到。
  ///
  /// `seenSwitch`：读会话文件之前从 ``lastSwitch(terminal:)`` 拿到的序号。读的期间终端又换了会话、
  /// 读到的不是眼下这个 → 不登记，推 reset 交回去重读。
  @discardableResult
  func subscribe(
    sessionId: String?, terminal: String, knownIds: [String], snapshot: Bridge_V1_ChatSnapshot? = nil,
    seenSwitch: Int, id: UUID, continuation: AsyncStream<Bridge_V1_ChatEvent.OneOf_Kind>.Continuation,
    reopen: @escaping @Sendable () -> Void
  ) -> Bool {
    if let current = terminalSessions[terminal], current.lastSwitch != seenSwitch, current.sessionId != sessionId {
      options.log("mods: 终端 \(terminal) 读会话期间又换到了 \(current.sessionId)，重开")
      continuation.yield(.reset(.init()))
      reopen()
      return false
    }
    let key = Key(sessionId: sessionId, terminal: terminal)
    var entry = sessions[key] ?? Entry()
    if var snapshot {
      snapshot.modsConnected = entry.connected
      if case .terminated = continuation.yield(.snapshot(snapshot)) { return entry.connected }
    }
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
      guard !block.shown.isEmpty else { continue }
      continuation.yield(.live(.with {
        $0.terminal = terminal
        $0.kind = .delta(.with { $0.blockID = block.id; $0.text = block.shown })
      }))
    }
    // 一轮已经结束（只挂着上一轮的半截、排队的话）：补一条 turn_done，手机上的光标不亮（07 票）
    if !entry.blocks.isEmpty && !entry.turnActive {
      continuation.yield(.live(.with { $0.terminal = terminal; $0.kind = .turnDone(.init()) }))
    }
    entry.subscribers[id] = Subscriber(continuation: continuation, sentIds: sent, reopen: reopen)
    sessions[key] = entry
    return entry.connected
  }

  /// 新路（message-model 03 / 04）：OpenProjected 流登记到「这个终端上的这条会话」。登记的同一拍先把最近原样转发的行
  /// 与此刻进行中快照作为种子交给它，之后到的事件逐条转交。
  func subscribeProjected(sessionId: String, terminal: String, id: UUID, _ subscriber: ProjectedSubscriber) {
    let key = Key(sessionId: sessionId, terminal: terminal)
    var entry = sessions[key] ?? Entry()
    subscriber.seed(entry.recentRows, entry.projectedLive)
    entry.projectedSubscribers[id] = subscriber
    sessions[key] = entry
  }

  /// 往上翻页（message-model 07）：问这个终端上开着的新路流（会话换号时旧会话的流已整条清掉），谁的整串里有这个编号
  /// 就由谁切。同一会话的每条流整串相同，取第一个答得上的。没有开着的流、或都不认这个编号 → nil。
  func projectedPage(terminal: String, before id: String, limit: Int) -> Bridge_V1_ProjectedHistoryReply? {
    for (key, entry) in sessions where key.terminal == terminal {
      for subscriber in entry.projectedSubscribers.values {
        if let page = subscriber.page(id, limit) { return page }
      }
    }
    return nil
  }

  /// 按引用取图（message-model 08）：这个终端上开着的新路流打开时读的那份会话文件（会话换号时旧会话的流已整条清掉）。
  /// 同一会话的每条流读的是同一个文件，取第一个已读完的。没有开着的流 → nil。
  func projectedImageSource(terminal: String) -> ProjectedImageSource? {
    for (key, entry) in sessions where key.terminal == terminal {
      for subscriber in entry.projectedSubscribers.values {
        if let source = subscriber.imageSource() { return source }
      }
    }
    return nil
  }

  func unsubscribeProjected(terminal: String, id: UUID) {
    guard
      let key = sessions.first(where: { $0.key.terminal == terminal && $0.value.projectedSubscribers[id] != nil })?.key,
      var entry = sessions[key]
    else { return }
    entry.projectedSubscribers[id] = nil
    sessions[key] = entry
    pruneIfIdle(key)
  }

  /// 手机发了一句（message-model 05）：记下「待落盘的发送」，投影层出「发送中」占位，开着这条会话的每条新路流都看到。
  /// 只记在这个终端上开着新路流的那份状态上（旧路不受影响）；不记的：Mods 没为它报到（没有 Mods 就等不到落盘，占位会一直挂着）、
  /// 以 `/` 开头的命令（不落成一句话，Mods 也不报它的 prompt.submit）。`sent: false` = 没送到终端，撤回。
  func recordSend(terminal: String, text: String, sent: Bool = true) {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") else { return }
    for (key, value) in sessions where key.terminal == terminal && value.connected && !value.projectedSubscribers.isEmpty {
      var entry = value
      forwardProjected(sent ? .phoneSent(text) : .phoneSendFailed(text), to: &entry)
      sessions[key] = entry
    }
  }

  /// 这个终端最近一次换会话的序号（0 = 没记录）：订阅时用来判断读文件期间有没有又换过。
  func lastSwitch(terminal: String) -> Int {
    terminalSessions[terminal]?.lastSwitch ?? 0
  }

  /// 退订：按终端与订阅 id 找（流开着期间可能换过会话，不按打开时的会话号找）。
  func unsubscribe(terminal: String, id: UUID) {
    guard let key = sessions.first(where: { $0.key.terminal == terminal && $0.value.subscribers[id] != nil })?.key,
      var entry = sessions[key]
    else { return }
    entry.subscribers[id] = nil
    sessions[key] = entry
    pruneIfIdle(key)
  }

  private func pruneIfIdle(_ key: Key) {
    guard let entry = sessions[key] else { return }
    if entry.subscribers.isEmpty && !entry.connected && entry.blocks.isEmpty && entry.recent.isEmpty
      && entry.normalizer.messages.isEmpty && entry.projectedSubscribers.isEmpty && entry.recentRows.isEmpty
      && entry.projectedLive.isEmpty && entry.commands.isEmpty
    {
      sessions[key] = nil
    }
  }

  /// 会话切换（票 10）：这个终端现在是会话 `sid`（Mods 带着它报来并对上了终端，或 hc 表变了时读到的进程文件），
  /// 它上面别的会话的条目都已过时——整条清掉，开着的流各推一个 reset、交回 Open 那边读新快照再订回来。
  /// 被离开的会话迟到的上报对不上这个终端（进程文件已是新会话号），进不来。
  private func switchTerminal(_ terminal: String, to sid: String) {
    if terminalSessions[terminal]?.sessionId != sid {
      switchSerial += 1
      terminalSessions[terminal] = TerminalSession(sessionId: sid, lastSwitch: switchSerial)
    }
    for key in sessions.keys where key.terminal == terminal && key.sessionId != sid {
      guard let entry = sessions.removeValue(forKey: key) else { continue }
      for subscriber in entry.projectedSubscribers.values { subscriber.switched() }
      guard !entry.subscribers.isEmpty else { continue }
      let from = key.sessionId ?? "（未知）"
      options.log("mods: 终端 \(terminal) 的会话从 \(from) 换成了 \(sid)，重开 \(entry.subscribers.count) 条流")
      for subscriber in entry.subscribers.values {
        subscriber.continuation.yield(.reset(.init()))
        subscriber.reopen()
      }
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
    // hc 表变了，暂存着的可能现在对得上：每个会话排一个「再试一次」到队首；
    // 试成了 process 会把该会话暂存的一并按序补上
    if !parked.isEmpty {
      queue.insert(contentsOf: parked.keys.sorted().map { Queued.probe(sessionId: $0) }, at: 0)
      retryNow.formUnion(parked.keys)
      kick()
    }
    // 终端还在、进程文件已是别的会话号（/clear、/resume 前后状态在动，hc 表先变了）：按会话切换处理——
    // 旧会话的条目清掉、开着的流 reset 到新会话，而不是丢掉，不然 Mods 随后为新会话报到时已没有流可切。
    // 终端结束了：那份状态整条清掉。还开着这条流的手机先把进行中的块撤掉（终端都没了，这一轮不会再有
    // 下文），再收到「没有 Mods 在为这条会话上报了」，不至于留半截、对着一条再也不会有事件的流干等
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    // 有条目的终端、以及只有会话记录的终端（重开读文件期间流不在任何条目上，切换要靠记录才看得见）
    let tracked = Set(sessions.keys.map(\.terminal)).union(terminalSessions.keys)
    for terminal in tracked where kind == .snapshot || changed.contains(terminal) {
      if let row = table[terminal], row.state == .live, let pid = row.foreground?.pid {
        // pid 文件读不出来（正在改写、还没写出来）时拿不准，当它还在
        if let current = sessionId(pid: pid, claudeDir: options.claudeDir) { switchTerminal(terminal, to: current) }
        continue
      }
      terminalSessions[terminal] = nil
      for key in sessions.keys where key.terminal == terminal {
        guard var entry = sessions.removeValue(forKey: key) else { continue }
        let stale = entry.blocks.map(\.id)
        if !stale.isEmpty { send(&entry, terminal: terminal, .drop(stale)) }
        if entry.connected { send(&entry, terminal: terminal, .modsState(false)) }
        for subscriber in entry.projectedSubscribers.values { subscriber.receive(.terminalGone) }
      }
    }
  }

  // MARK: - 给测试看的计数（业务逻辑不读）

  struct Progress: Equatable, Sendable {
    var blocks: Int
    var parked: Int
  }

  /// 这条会话眼下进行中的块数（各终端上的加起来）、暂存着的上报数——「一轮结束后归零」用计数断言，
  /// 不看全进程内存。
  func inProgress(sessionId: String) -> Progress {
    let blocks = sessions.reduce(0) { $0 + ($1.key.sessionId == sessionId ? $1.value.blocks.count : 0) }
    return Progress(blocks: blocks, parked: parked[sessionId]?.count ?? 0)
  }

  var sessionCount: Int { sessions.count }

  /// 开着的 Open 流（各条目上的订阅者加起来）。
  var subscriberCount: Int { sessions.values.reduce(0) { $0 + $1.subscribers.count } }

  /// 等到队列里的上报都处理完（测试在喂完上报、断言内部计数之前调）。
  func settle() async {
    while draining || !queue.isEmpty {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  func landedCount(sessionId: String) -> Int {
    sessions.reduce(0) { $0 + ($1.key.sessionId == sessionId ? $1.value.recent.count : 0) }
  }

  func modsConnected(sessionId: String) -> Bool {
    sessions.contains { $0.key.sessionId == sessionId && $0.value.connected }
  }
}

extension LiveSessions: CommandSource {

  /// 这个终端当前会话由 Mods 上报的斜杠命令清单（保留 Claude 原生顺序；Mods 未报到时为空）。
  public func commands(for terminal: String) -> [CatalogCommand] {
    if let sid = terminalSessions[terminal]?.sessionId,
      let entry = sessions[Key(sessionId: sid, terminal: terminal)]
    {
      return entry.commands
    }
    return sessions.first(where: { $0.key.terminal == terminal && !$0.value.commands.isEmpty })?.value.commands ?? []
  }
}
