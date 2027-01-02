import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 实时会话台（mods-live-channel 02；message-model 09 起只剩新路）：按「会话号 + 终端」各存一份小状态——Mods 是否报到过、
/// 一本 Claude 词典（实时侧）、最近落盘的事件（会话文件比 Mods 的上报晚 0.1–8.7 秒才写出，打开会话时补给它）、进行中区域的
/// 快照（后来打开的流据此补发正在说的那段全文与光标）、命令清单、哪些 OpenProjected 流开着它。Mods 的上报经 ``ingest(_:)``
/// 进来，在这份状态上经词典翻成中立事件（agent-adapters 04），原样转交给开着「这个终端上的这条会话」的流（所有画法判断归
/// 投影层）；同一会话开着几条连接，各收各的；同一会话被两个进程打开（`claude --resume`）时两边各一份、互不干扰——每份上报
/// 带着自己所在终端的终端号，只动自己那一份。
///
/// 没有任何定时器：暂存的过期、条目的清理，都在「下一份上报到达」「hc 表变了」时顺手做。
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
    /// bridge 配套的 Mods 版本（打进 app 的 `plugin.json`）。nil = 不判：没接线时一律当正常，绝不出「版本旧」。
    public var expectedModsVersion: String?

    public init(
      claudeDir: URL? = nil,
      log: @escaping @Sendable (String) -> Void = { _ in },
      now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
      parkTTL: Duration = .seconds(30),
      lookupInterval: Duration = .seconds(1),
      expectedModsVersion: String? = nil
    ) {
      self.claudeDir = claudeDir
      self.log = log
      self.now = now
      self.parkTTL = parkTTL
      self.lookupInterval = lookupInterval
      self.expectedModsVersion = expectedModsVersion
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

  /// 正在进行的换模型：发起的那头在这里记号，钩子在这里问（model-effort-picker 03）。
  nonisolated let switches = ModelSwitches()
  nonisolated var claudeDir: URL? { options.claudeDir }

  /// 一份实时状态的键：哪个会话、在哪个终端上。OpenProjected 流按它订阅，上报按它落地。
  private struct Key: Hashable {
    var sessionId: String
    var terminal: String
  }

  private struct Entry {
    var connected = false
    /// 开着的 OpenProjected 流各登记一个，翻好的中立事件原样交给它们。
    var subscribers: [UUID: ProjectedSubscriber] = [:]
    /// 每条流的登记序号：`order` 越大越新。一元查询靠它确定性选流，不看字典顺序。
    var order: [UUID: UInt64] = [:]
    /// 这份状态上的 Claude 词典：Mods 的上报在这里翻成中立事件，排队的那几句也记在这里（agent-adapters 04）。
    var dictionary = ClaudeRowDictionary()
    /// 最近落盘的行翻成的事件（有界，按上报一份一份记）：会话文件比 Mods 的上报晚写，打开时文件里还没有的，
    /// 订阅时先补给它（按编号只认一次）。
    var recent: [RecentEvents] = []
    var recentBytes = 0
    /// 进行中区域的当前快照（与投影层同一套值类型）：后来打开会话时据此补发正在说的那段全文与光标。
    var live = ProjectedLiveArea()
    /// Mods `$.command.list()` 上报的当前会话命令清单（保留 Claude 原生顺序）。
    var commands: [CatalogCommand] = []
    /// 这条会话的 Mods 报到时自报的版本（`plugin` = 「名字@版本」，取最后一个 `@` 之后；没有 `@` 或后面为空 → nil = 没报版本）。
    var modsVersion: String?

    var isIdle: Bool {
      subscribers.isEmpty && !connected && recent.isEmpty && live.isEmpty && commands.isEmpty
    }
  }

  /// 一份上报里的落盘行翻成的事件（按先后）。最近窗口按上报记：窗口的条数与字节照旧按上报算。
  struct RecentEvents: Sendable {
    var events: [NeutralEvent]
    var bytes: Int
  }

  /// 一条开着的 OpenProjected 流。`switched`：这条流该结束、让手机重开（重开 = 重发整串）——终端换了会话，
  /// 或这条会话的 Mods 报到的版本与 bridge 不配套（开着的流是按「正常」发过整串的，重开才带「版本旧」）。
  struct ProjectedSubscriber: Sendable {
    let seed: @Sendable ([NeutralEvent], ProjectedLiveArea) -> Void
    let receive: @Sendable (NeutralEvent) -> Void
    let switched: @Sendable () -> Void
    /// 往上翻页（message-model 07）：从这条流常驻的整投影取编号之前的几条；编号不在它的整串里 → nil。
    let page: @Sendable (_ before: String, _ limit: Int) -> Bridge_V1_ProjectedHistoryReply?
    /// 按引用取行（message-model 08 取图、tool-detail 取工具调用详情）：这条流打开时读的那份会话文件；还没读完 → nil。
    let fileSource: @Sendable () -> ProjectedFileSource?
    /// 一次调用的两行编号（tool-detail）：这条流常驻的整投影里有这个调用号 → 它的调用那一行、结果那一行；没有 → nil。
    let toolRow: @Sendable (String) -> ToolRowRef?
  }

  /// 每份状态留多少份上报的落盘行：盖住「Mods 报了、文件还没写出来」的窗口（实测 0.1–8.7 秒）。
  /// 条数与字节两道上限，先到先丢最旧的（没人开着会话时也留着：手机随时可能打开）。
  static let recentReportLimit = 128
  static let recentReportBytes = 1 << 20

  private struct ParkedItem {
    var report: ModsReport
    /// 什么时候到的（过期按它算：重试失败再放回去时不重置）。
    var at: ContinuousClock.Instant
    var bytes: Int
  }

  private var sessions: [Key: Entry] = [:]
  /// 登记序号发号器（actor 内单调，跨会话/终端共用）。
  private var nextSubscriberOrder: UInt64 = 0
  /// 每个终端眼下对上的会话号（票 10）：换会话时据此清掉旧会话的条目；命令清单按它取。终端没了时清掉。
  private var terminalSessions: [String: String] = [:]
  /// 每个终端上 Claude 此刻的模型与 effort（model-effort-picker 01）。按终端记（`/clear` 换了会话号仍沿用），
  /// 带着前台进程号：同一终端里重开的另一个 Claude 不继承。
  private var terminalFacts: [String: (pid: Int32, facts: ModelFacts)] = [:]
  private var onFactsChange: (@Sendable (String) async -> Void)?
  /// 打开时对不上会话的流（Claude 刚起、进程文件还没写出来），按终端挂着等：这个终端第一次对上会话号时各自结束
  /// （手机重开就读到那条会话），终端没了时收到「终端没了」。
  private var awaitingSession: [String: [UUID: ProjectedSubscriber]] = [:]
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

    var byteSize: Int {
      switch self {
      case .report(let item): return item.bytes
      case .probe: return 0
      }
    }
  }
  private var queue: [Queued] = []
  /// 待处理队列也要有界：`parked` 的上限挡不住一份接一份的上报在 drain 里排队（每次处理都 await hc 查终端）。
  private var queueBytes = 0
  private static let queueCountLimit = 4_096
  private static let queueBytesLimit = 16 << 20
  private var draining = false
  private var dropHcChange: (@Sendable () async -> Void)?

  // MARK: - 当前模型与 effort

  /// 某个终端的当前值变了就叫一声（接到卡片重推上）。
  public func setOnFactsChange(_ observer: @escaping @Sendable (String) async -> Void) {
    onFactsChange = observer
  }

  /// 这个终端上进程号为 `pid` 的 Claude 报过的当前值；没报过为 nil。
  func modelFacts(terminal: String, pid: Int32) -> ModelFacts? {
    guard let held = terminalFacts[terminal], held.pid == pid else { return nil }
    return held.facts
  }

  /// 返回值有没有变。
  private func note(_ newer: ModelFacts, terminal: String) async -> Bool {
    guard let pid = await hc.get(terminal)?.foreground?.pid else { return false }
    var facts = terminalFacts[terminal].flatMap { $0.pid == pid ? $0.facts : nil } ?? ModelFacts()
    guard facts.merge(newer) else { return false }
    terminalFacts[terminal] = (pid, facts)
    return true
  }

  /// Mods（当前会话报到过、且是配套版本）实时报的模型短名；没有为 nil。
  func reportedModel(terminal: String, pid: Int32) -> String? {
    guard modsCurrent(terminal: terminal) else { return nil }
    return modelFacts(terminal: terminal, pid: pid)?.model.map { shortModelName($0.id) }
  }

  func effortLock(terminal: String, pid: Int32) -> String? {
    modelFacts(terminal: terminal, pid: pid)?.effortLock
  }

  /// 手机换成了 effort：不等下一次请求，卡片立刻换上。`replaced` = 换之前的那一档。
  func noteEffort(terminal: String, level: String, model: String, replaced: String) async {
    guard !model.isEmpty else { return }
    let reported = terminalFacts[terminal]?.facts.model?.id
    let id = reported.flatMap { shortModelName($0) == model ? $0 : nil } ?? fullModelId(model)
    let effort = ModelFacts.Effort(
      level: level, model: id, at: Int64(Date().timeIntervalSince1970 * 1000),
      replaced: Set([replaced]).subtracting(["", level]))
    if await note(ModelFacts(effort: effort), terminal: terminal) { await onFactsChange?(terminal) }
  }

  /// `PreModelSwitch` / `PostModelSwitch` 钩子来一次，返回值原样成为钩子的输出（空 = 不表态）。
  /// 只认终端前台那个 Claude 的会话：终端里嵌套起的别的 claude 带着同一个终端号。
  public func modelSwitchHook(_ hook: ModelSwitchHook) async -> Data {
    guard let pid = await hc.get(hook.terminal)?.foreground?.pid,
      sessionId(pid: pid, claudeDir: options.claudeDir) == hook.sessionId
    else { return Data() }
    switch hook.event {
    case .pre:
      let allowed = await switches.consumeAllowance(terminal: hook.terminal, toModel: hook.toModel)
      return allowed ? ModelSwitchHook.allow : Data()
    case .post:
      // 先记下当前值再确认：请求返回时卡片已是新值
      let model = ModelFacts.Model(
        id: hook.toModel, at: Int64(Date().timeIntervalSince1970 * 1000), replaced: hook.fromModel)
      if await note(ModelFacts(model: model), terminal: hook.terminal) { await onFactsChange?(hook.terminal) }
      await switches.confirm(terminal: hook.terminal, toModel: hook.toModel)
      return Data()
    }
  }

  // MARK: - 上报

  /// 一份上报进来：上报入口解析之后交进来（HTTP 收到的对象原样），测试也从解析之后那个口直接喂。
  /// Mods 的上报格式只到得了这里（解析、暂存、词典）；往前交给流的全是中立事件。
  /// 只入队、马上返回——处理按到达顺序排在后面做（中间要查终端，会让出 actor）。
  public func ingest(_ report: ModsReport) {
    // 子代理的片段、工具、输入、原样转发的行带着 agentId 原样转交（Mods 0.11.0 起照报），显不显示归投影层。
    // 报到、一轮结束、命令清单、用量只有主会话发：信封带 agentId 的不合线上格式，不收
    switch report.event {
    case .hello, .turnDone, .commands, .usage: guard report.agentId == nil else { return }
    case .row, .delta, .tool, .prompt: break
    }
    enqueue(.report(ParkedItem(report: report, at: options.now(), bytes: report.sizeEstimate)))
    kick()
  }

  private func kick() {
    guard !draining else { return }
    draining = true
    Task { await self.drain() }
  }

  /// 入队并限量：超了先丢最旧的（正文片段落盘后会被正式消息取代）；丢的时候记一笔日志。
  private func enqueue(_ item: Queued) {
    queue.append(item)
    queueBytes += item.byteSize
    trimQueue(droppingFromFront: true)
  }

  private func dequeue() -> Queued {
    let item = queue.removeFirst()
    queueBytes -= item.byteSize
    return item
  }

  private func trimQueue(droppingFromFront: Bool) {
    var dropped = 0
    if droppingFromFront {
      while (queue.count > Self.queueCountLimit || queueBytes > Self.queueBytesLimit), let first = queue.first {
        queue.removeFirst()
        queueBytes -= first.byteSize
        dropped += 1
      }
    } else {
      while queue.count > Self.queueCountLimit || queueBytes > Self.queueBytesLimit, let last = queue.last {
        queue.removeLast()
        queueBytes -= last.byteSize
        dropped += 1
      }
    }
    if dropped > 0 { options.log("mods: 待处理队列超限，丢掉 \(dropped) 份上报") }
  }

  private func drain() async {
    expireParked()
    while !queue.isEmpty {
      await process(dequeue())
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
      for report in sequence {
        if case .row(let row) = report.event, row.door == "command", row.agentId == nil {
          await switches.observeCommandRow(terminal: terminal, text: plainText(row.message["content"]))
        }
      }
      var changed = false
      for facts in sequence.compactMap(\.facts) {
        if await note(facts, terminal: terminal) { changed = true }
      }
      if changed { await onFactsChange?(terminal) }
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
    // 上报先经这份状态上的词典翻成中立事件（子代理的上报、命令清单、用量翻不出事件）；怎么画都在投影层判断
    let events = entry.dictionary.events(from: report)
    switch report.event {
    case .hello(let plugin, _):
      // Mods 报到（会话启动、心跳、失败后的补报）：这里只记一笔日志，它手上进行中的各块随事件交给投影层对齐
      if !entry.connected {
        entry.connected = true
        options.log(
          "mods: 会话 \(report.sessionId) 在终端 \(terminal) 上的 Mods 已报到" + (plugin.map { "（\($0)）" } ?? ""))
      }
      // 版本首次记下或变了才看一眼：与 bridge 配套版本不符时记一行（每个「会话 + 终端」一次，不随心跳刷屏）。
      // 说清后果：落盘的行不会实时出现，要用户在那条会话里 /reload-plugins（不自动敲、也不做旧版解析的兼容，用户拍板）
      let reported = Self.modsVersion(from: plugin)
      let changed = entry.modsVersion != reported
      entry.modsVersion = reported
      if changed, let reported, let expected = options.expectedModsVersion, reported != expected {
        options.log(
          "mods: 会话 \(report.sessionId) 在终端 \(terminal) 上的 Mods 是 \(reported)，不是本 bridge 配套的 \(expected)："
            + "落盘的行不会实时出现，要等用户在那条会话里 /reload-plugins")
        // 开着的流是按「正常」发过整串的（打开时这个版本还没记下，多半是 bridge 刚重启、心跳未到）：结束它们，
        // 手机重开拿到带「版本旧」的整串并提示——同会话切换那条路（UNAVAILABLE + session_switched，客户端重发整串）。
        // 版本再变（用户 /reload-plugins）同理再结束一次；之后的心跳版本不变，不再触发
        for subscriber in entry.subscribers.values { subscriber.switched() }
      }
    case .commands(let list):
      entry.commands = list
    case .row:
      let item = RecentEvents(events: events, bytes: report.sizeEstimate)
      entry.recent.append(item)
      entry.recentBytes += item.bytes
      while entry.recent.count > Self.recentReportLimit || entry.recentBytes > Self.recentReportBytes,
        let oldest = entry.recent.first
      {
        entry.recent.removeFirst()
        entry.recentBytes -= oldest.bytes
      }
    case .usage:
      // 账户级读数由 ModsRouting 分流进用量板，不会走到这里；万一直接喂进来也不属于哪条会话
      break
    default:
      break
    }
    for event in events { forward(event, to: &entry) }
  }

  /// 更新进行中快照（给后来打开的流补发用），并原样转交给当前开着的所有 OpenProjected 流。
  private func forward(_ event: NeutralEvent, to entry: inout Entry) {
    entry.live.apply(event)
    for subscriber in entry.subscribers.values { subscriber.receive(event) }
  }

  // MARK: - OpenProjected 流的订阅

  /// OpenProjected 流登记到「这个终端上的这条会话」。登记的同一拍先把最近原样转发的行与此刻进行中快照作为种子交给它，
  /// 之后到的事件逐条转交。
  func subscribe(sessionId: String, terminal: String, id: UUID, _ subscriber: ProjectedSubscriber) {
    let key = Key(sessionId: sessionId, terminal: terminal)
    var entry = sessions[key] ?? Entry()
    subscriber.seed(entry.recent.flatMap(\.events), entry.live)
    nextSubscriberOrder += 1
    entry.subscribers[id] = subscriber
    entry.order[id] = nextSubscriberOrder
    sessions[key] = entry
  }

  /// 打开时对不上会话的流登记在终端上等（见 `awaitingSession`）。
  func subscribeAwaitingSession(terminal: String, id: UUID, _ subscriber: ProjectedSubscriber) {
    awaitingSession[terminal, default: [:]][id] = subscriber
  }

  /// 往上翻页（message-model 07）：从「这个终端当前会话最近打开的那条流」取整串里编号之前的几条。
  /// 不再按字典顺序挑第一个答得上的——那可能是另一台设备或另一条会话的投影。没有开着的流或都不认 → nil。
  func page(terminal: String, before id: String, limit: Int) -> Bridge_V1_ProjectedHistoryReply? {
    answer(terminal: terminal) { $0.page(id, limit) }
  }

  /// 按引用取行（message-model 08 取图、tool-detail 取详情）：从这个终端当前会话最近打开的流打开时读的那份文件取。
  func fileSource(terminal: String) -> ProjectedFileSource? {
    answer(terminal: terminal) { $0.fileSource() }
  }

  /// 一次调用的两行编号（tool-detail）：问这个终端当前会话最近打开的流，谁认这个调用号就由谁给。
  func toolRow(terminal: String, id: String) -> ToolRowRef? {
    answer(terminal: terminal) { $0.toolRow(id) }
  }

  /// 一元查询的统一选流口：规则在 ``UnaryReadSelection``，字典顺序不参与决定。
  private func answer<T>(terminal: String, _ ask: (ProjectedSubscriber) -> T?) -> T? {
    let candidates: [UnaryReadSelection.Session<ProjectedSubscriber>] = sessions.compactMap { key, entry in
      guard key.terminal == terminal, !entry.subscribers.isEmpty else { return nil }
      return UnaryReadSelection.Session(
        sessionId: key.sessionId,
        subscribers: entry.subscribers.compactMap { id, subscriber in
          guard let seq = entry.order[id] else { return nil }
          return UnaryReadSelection.Candidate(seq: seq, subscriber: subscriber)
        })
    }
    return UnaryReadSelection.answer(
      currentSession: terminalSessions[terminal], sessions: candidates, ask: ask)
  }

  /// 退订：按终端与订阅 id 找。
  func unsubscribe(terminal: String, id: UUID) {
    if awaitingSession[terminal]?.removeValue(forKey: id) != nil {
      if awaitingSession[terminal]?.isEmpty == true { awaitingSession[terminal] = nil }
      return
    }
    guard
      let key = sessions.first(where: { $0.key.terminal == terminal && $0.value.subscribers[id] != nil })?.key,
      var entry = sessions[key]
    else { return }
    entry.subscribers[id] = nil
    entry.order[id] = nil
    sessions[key] = entry
    if entry.isIdle { sessions[key] = nil }
  }

  /// 手机发了一句（message-model 05）：记下「待落盘的发送」，投影层出「发送中」占位，开着这条会话的每条流都看到。
  /// 只记在这个终端上开着流的那份状态上；不记的：Mods 没为它报到（没有 Mods 就等不到落盘，占位会一直挂着）。
  /// 以 `/` 开头的命令不出占位——适配器在调这里之前判断（`ClaudeRowDictionary.isSpeech`）。`sent: false` = 没送到终端，撤回。
  func recordSend(terminal: String, text: String, sent: Bool = true) {
    // 以 `/` 开头的命令、通知不是「你说的一句话」，不出占位（与 prompt.submit 同一口径，由 Claude 词典认）；没送到的那句照常撤回
    if sent && !ClaudeRowDictionary.isSpeech(text) { return }
    for (key, value) in sessions where key.terminal == terminal && value.connected && !value.subscribers.isEmpty {
      var entry = value
      forward(sent ? .phoneSent(text) : .phoneSendFailed(text), to: &entry)
      sessions[key] = entry
    }
  }

  /// 会话切换（票 10）：这个终端现在是会话 `sid`（Mods 带着它报来并对上了终端，或 hc 表变了时读到的进程文件），
  /// 它上面别的会话的条目都已过时——整条清掉，开着的流各自结束（手机重开 = 重发新会话的整串）。
  /// 被离开的会话迟到的上报对不上这个终端（进程文件已是新会话号），进不来。
  private func switchTerminal(_ terminal: String, to sid: String) {
    terminalSessions[terminal] = sid
    for key in sessions.keys where key.terminal == terminal && key.sessionId != sid {
      guard let entry = sessions.removeValue(forKey: key) else { continue }
      if !entry.subscribers.isEmpty {
        options.log("mods: 终端 \(terminal) 的会话从 \(key.sessionId) 换成了 \(sid)，结束 \(entry.subscribers.count) 条流")
      }
      for subscriber in entry.subscribers.values { subscriber.switched() }
    }
    if let awaiting = awaitingSession.removeValue(forKey: terminal) {
      options.log("mods: 终端 \(terminal) 对上了会话 \(sid)，结束 \(awaiting.count) 条打开时还对不上会话的流")
      for subscriber in awaiting.values { subscriber.switched() }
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
      let probes = parked.keys.sorted().map { Queued.probe(sessionId: $0) }
      queue.insert(contentsOf: probes, at: 0)
      queueBytes += probes.reduce(0) { $0 + $1.byteSize }
      trimQueue(droppingFromFront: false)  // probe 插在队首：超限时丢队尾的新上报，保住重试标记
      retryNow.formUnion(parked.keys)
      kick()
    }
    // 终端还在、进程文件已是别的会话号（/clear、/resume 前后状态在动，hc 表先变了）：按会话切换处理——
    // 旧会话的条目清掉、开着的流结束让手机重开新会话。终端结束了：那份状态整条清掉，开着的流先收到「终端没了」
    // （投影层撤掉进行中的块、光标灭），不至于对着一条再也不会有事件的流干等
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    let tracked = Set(sessions.keys.map(\.terminal)).union(terminalSessions.keys).union(awaitingSession.keys)
      .union(terminalFacts.keys)
    for terminal in tracked where kind == .snapshot || changed.contains(terminal) {
      if let row = table[terminal], row.state == .live, let pid = row.foreground?.pid {
        // pid 文件读不出来（正在改写、还没写出来）时拿不准，当它还在
        if let current = sessionId(pid: pid, claudeDir: options.claudeDir) { switchTerminal(terminal, to: current) }
        continue
      }
      terminalSessions[terminal] = nil
      terminalFacts[terminal] = nil
      for key in sessions.keys where key.terminal == terminal {
        guard let entry = sessions.removeValue(forKey: key) else { continue }
        for subscriber in entry.subscribers.values { subscriber.receive(.terminalGone) }
      }
      for subscriber in awaitingSession.removeValue(forKey: terminal)?.values ?? [:].values {
        subscriber.receive(.terminalGone)
      }
    }
  }

  // MARK: - 给测试看的计数（业务逻辑不读）

  struct Progress: Equatable, Sendable {
    var blocks: Int
    var parked: Int
  }

  /// 这条会话眼下进行中的块数（各终端上的加起来，含你说的话的占位）、暂存着的上报数——「一轮结束后归零」用计数断言，
  /// 不看全进程内存。
  func inProgress(sessionId: String) -> Progress {
    let blocks = sessions.reduce(0) { $0 + ($1.key.sessionId == sessionId ? $1.value.live.visibleBlocks.count : 0) }
    return Progress(blocks: blocks, parked: parked[sessionId]?.count ?? 0)
  }

  var sessionCount: Int { sessions.count }

  /// 开着的 OpenProjected 流（各条目上的订阅者加起来）。
  var subscriberCount: Int {
    sessions.values.reduce(0) { $0 + $1.subscribers.count } + awaitingSession.values.reduce(0) { $0 + $1.count }
  }

  /// 等到队列里的上报都处理完（测试在喂完上报、断言内部计数之前调）。
  func settle() async {
    while draining || !queue.isEmpty {
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  func modsConnected(sessionId: String) -> Bool {
    sessions.contains { $0.key.sessionId == sessionId && $0.value.connected }
  }

  /// 这个终端当前会话的 Mods 报到的版本与 bridge 配套版本不符（落盘的行不会实时出现）。只看当前会话那一份状态：
  /// 它的 Mods 没报到、或报到时没带版本，就不算旧——不拿同一终端上别的会话的版本顶替（那是另一条会话的事）；
  /// 这边没接线（配套版本 nil）也不算。
  func modsOutdated(terminal: String) -> Bool {
    guard let expected = options.expectedModsVersion else { return false }
    guard
      let sid = terminalSessions[terminal],
      let reported = sessions[Key(sessionId: sid, terminal: terminal)]?.modsVersion
    else { return false }
    return reported != expected
  }

  /// 这个终端当前会话的 Mods 报到过、且不是旧版。
  func modsCurrent(terminal: String) -> Bool {
    guard let sid = terminalSessions[terminal], let entry = sessions[Key(sessionId: sid, terminal: terminal)],
      entry.connected
    else { return false }
    return !modsOutdated(terminal: terminal)
  }

  /// `plugin` = 「名字@版本」：取最后一个 `@` 之后的部分（名字里也可能有 `@`）；没有 `@` 或后面为空 → nil。
  static func modsVersion(from plugin: String?) -> String? {
    guard let plugin, let at = plugin.lastIndex(of: "@") else { return nil }
    let version = plugin[plugin.index(after: at)...]
    return version.isEmpty ? nil : String(version)
  }
}

extension LiveSessions: CommandSource {

  /// 这个终端当前会话由 Mods 上报的斜杠命令清单（保留 Claude 原生顺序；Mods 未报到时为空）。
  public func commands(for terminal: String) -> [CatalogCommand] {
    if let sid = terminalSessions[terminal], let entry = sessions[Key(sessionId: sid, terminal: terminal)] {
      return entry.commands
    }
    return sessions.first(where: { $0.key.terminal == terminal && !$0.value.commands.isEmpty })?.value.commands ?? []
  }
}
