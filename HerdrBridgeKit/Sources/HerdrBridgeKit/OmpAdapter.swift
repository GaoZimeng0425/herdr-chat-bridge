import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// omp 的适配器（agent-adapters 05 对号、06 历史、07 实时、08 审批、09 提问）：靠探头（omp 的一个扩展）认「这个 hc 终端里是哪条 omp 会话」，
/// 对上之后打开会话就整读一次那条会话的文件；之后新说的话、新的回复靠探头的实时上报接着长。
///
/// - **没报到**：登记了这个适配器、但这个终端上还没有探头的报到（装了探头、这条 omp 会话还没重启）。打开会话得到一份
///   带「没报到」状态的空整串——手机据此显示「重启 omp 后自动接入」；这条流挂在终端上等。
/// - **报到**：探头带着终端号与会话号报来（会话启动、换会话、心跳；上报入口按 `agent` 分过来，见 ``ProbeHello``）。
///   认得出终端就记下「终端 → 会话」。会话号与原先记的不一样（第一次对上、`/new`、`/resume`、fork），或者你清了上下文
///   （omp 的 `/clear`）、在会话树里换了节点（`/tree`；会话号都不变），这个终端上开着的流一律以「会话换了」结束——手机重开，
///   重开拿到的整串说「正常」。心跳什么都不动。
/// - **认不出终端的报到丢弃并记日志**：没带终端号、终端不在 hc 表里或不 live、同一条终端上另有一个进程在报而它不是
///   前台进程（被挂起没退的前一个 omp）。同一件事只记一次，心跳再来不刷屏；不影响别的会话。
///   bridge 重启后这里空了：开着的 omp 会话靠心跳重新报到，第一次心跳就当「第一次对上」。
/// - **历史（06）**：打开时把报到里那条会话文件整读一次，经 omp 词典翻成中立行、只取当前分支（`readOmpProjectionRead`），
///   整份投影跟着这条流留在内存；往上翻页从这份投影里取，不读文件。文件还没写出来 = 空会话；读不下去 → 抛给调用方
///   （`read_transcript_failed`），不给半截整串。读的期间换了会话，这条流照样以「会话换了」结束（先登记、后读）。
/// - **实时（07）**：探头报这个终端上这条会话里刚发生的事（流式片段、工具调用开始、omp 会话管理器里新出现的记录、
///   一次运行结束，见 ``OmpLiveReport``）。每个终端留一份小状态（``Live``：最近落盘的事件、进行中区域的快照、正在跑的
///   工具），与 Claude 的实时会话台是同一份职责：上报经 omp 词典翻成中立事件后原样转交给开着这个终端的每条流，怎么画归
///   投影层；新开的流先拿这份状态当种子再读文件（读的那一会儿到的上报不丢）。落盘的记录与读文件是同一种中立行、同一个
///   编号，实时出现的与重开后从文件里读到的那一行只认一次。bridge 重启后实时上报比报到的心跳先到时回「先不认」（入口
///   回 409），探头会先报一声到再送。
/// - **审批（08）**：omp 要审批一次工具调用，探头把这条审批挂在上报入口上送来（``OmpApprovalOpen``）。这里把它挂上挂起审批表
///   （与 Claude 的 hook 同一张表，``PendingApprovals``）——开着这个终端的流上出确认卡；手机批准或拒绝，作答经那条挂着的请求
///   回给探头、由它交回 omp。结束信号是 omp 自己的：探头报这条审批在 omp 那头结束了（在 Mac 上答了 → 「在别处答了」，
///   这一轮被打断 → 「被打断」），换会话 / 清上下文 / 切换分支 / 终端没了 → 「被打断」；hc 离开 blocked 仍然兜底。
/// - **提问（09）**：omp 问你一道题（`ask` 工具），探头报它开始（``OmpLiveItem/question``）。这里读表单：恰好一道题的单选 / 多选 /
///   下拉 / 填空挂成答得了的卡，其余挂成「去 Mac」的卡（原文）。提问的开始事件比 omp 的原生框早（排在审批框后面、或者同批的前一个
///   提问后面），所以等 hc 报「需要你、等的是提问、提示文字正是这道题的问题」才挂，一个终端同时只挂一张。手机作答 = 按键一步一步
///   发进那个框，每一步之前再核对一遍；发完等 omp 那头的结束信号，拿它收到的答案与手机上选的核对。
///
/// 发话、打断、读屏不在这里（各 agent 共用）；确认卡的挂起与作答在挂起审批表（各 agent 共用），这里只管把 omp 的审批、提问送上去、
/// 把 omp 那头的结束信号报给它。常驻的定时器一个没有：终端结束时清掉它对上的会话、实时状态、开着的提问与挂着等手机的审批，
/// 在「hc 表变了」时顺手做；提问这一路有两处一次性的延时（认不准时等状态稳下来、发完键等 omp 收下），都不是常驻的。
public actor OmpAdapter: AgentAdapter {

  public let kind = "omp"

  /// 核对过的 omp 版本（spec「探头与上报通道」）：报到带的是别的大版本时不拦，只在第一次对上时提一句。
  static let checkedVersionPrefix = "19."

  struct CheckIn: Sendable, Equatable {
    var sessionId: String
    var sessionFile: String?
    var pid: Int32?
    var probe: String?
    var ompVersion: String?
  }

  /// 一个终端上的实时状态（与 Claude 的实时会话台是同一份职责，按终端记）。换会话、清上下文、终端结束时从头来。
  struct Live: Sendable {
    /// 最近落盘的事件（有界）：omp 的记录一进内存探头就报，写进文件可能晚一步——打开会话读文件时文件里还没有的那几行，
    /// 新开的流先从这里补上（与文件里的同一行按编号只认一次）。
    var recent: [NeutralEvent] = []
    /// 进行中区域的当前快照（与投影层同一套值类型）：后来打开会话时据此带上正在说的那段全文与光标。
    var live = ProjectedLiveArea()
    /// 正在跑的命令与子代理（GLOSSARY「tools」），按调用号。
    var running: Set<String> = []
    /// 探头的上报序号记到哪了（没送到的那批会原样重发，按它只认第一次），连同报它的进程号——omp 重启后序号从头来。
    /// nil = 这个终端上还没收到过。
    var seqMark: (pid: Int32?, last: Int64)?
  }

  /// 最近落盘的事件最多留几条：盖住「记录已进内存、还没写进文件」的那一小段。
  static let recentLimit = 32

  /// 这个终端上开着的一条 OpenProjected 流：对上了会话（或换了会话）时调 `switched`，这条流以「会话换了」结束；
  /// 中立事件交给 `receive`（还没读出历史的、挂着等报到的流没有东西可接）；往上翻页问 `page`。
  private struct OpenStream: Sendable {
    let switched: @Sendable () -> Void
    let receive: @Sendable ([NeutralEvent]) -> Void
    let page: (@Sendable (_ before: String, _ limit: Int) -> Bridge_V1_ProjectedHistoryReply?)?
  }

  private let hc: HcClient
  private let log: @Sendable (String) -> Void
  /// 读一份 omp 会话文件算出整串。缺省读真实文件（读文件不占着这个 actor）；测试注入别的读法。
  private let read: @Sendable (String) async throws -> TranscriptProjection
  /// 手机的作答发进 omp 的原生框之后，最多等这么久它那头的结束信号（agent-adapters 09）；等不到按「没等到确认」回手机。
  private let confirmWait: Duration
  /// hc 的状态与开着的提问都稳了这么久，还是对不上 hc 报的是哪道题在等人：按「去 Mac」挂最老的那个。
  private let settleWait: Duration
  /// 终端 → 眼下对上的会话。
  private var checkIns: [String: CheckIn] = [:]
  /// 终端 → 它的实时状态（只有报过到的终端有）。
  private var lives: [String: Live] = [:]
  /// 打开时还没对上、挂在终端上等的流。
  private var waiting: [String: [UUID: OpenStream]] = [:]
  /// 对上之后打开的流：等换会话。
  private var opened: [String: [UUID: OpenStream]] = [:]
  /// 已经记过日志的丢弃（终端号或「-」+ 会话号）：同一件事不反复记。
  private var dropped: Set<String> = []
  private var dropHcChange: (@Sendable () async -> Void)?
  /// 角标数变了要重推卡片：宿主挂上（`HcAgentSource.refresh`），因为工具开始跑、跑完不改变 hc 的终端表。
  private var onToolsChange: (@Sendable (String) async -> Void)?
  /// 挂起审批表（各 agent 共用）：omp 的审批、提问在这里挂成确认卡、手机的作答经这里交回。宿主挂上（`setApprovals`）。
  private var approvals: PendingApprovals?
  /// 终端 → 它上面的提问簿记（agent-adapters 09）。只记主会话的；没有开着的提问的终端没有这一项。
  private var asking: [String: Asking] = [:]
  /// 终端 → 上次看到的 hc 状态：变了才值得看一眼该不该挂提问卡。
  private var lastStatus: [String: HcStatus] = [:]
  /// 「稳下来」那一下的延时（终端 → 在等的那一个）。
  private var settleChecks: [String: Task<Void, Never>] = [:]

  public init(hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in }) {
    self.init(hc: hc, log: log, read: { path in try readOmpProjectionRead(path: path) })
  }

  /// 注入读法（读出的整串是内部类型，所以这个初始化方法不公开）；两个时限测试调短。
  init(
    hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in },
    read: @escaping @Sendable (String) async throws -> TranscriptProjection,
    confirmWait: Duration = .seconds(3), settleWait: Duration = .milliseconds(500)
  ) {
    self.hc = hc
    self.log = log
    self.read = read
    self.confirmWait = confirmWait
    self.settleWait = settleWait
  }

  /// 挂上「角标数变了」（参数是终端号）。拆钩子传 nil。
  public func setOnToolsChange(_ handler: (@Sendable (String) async -> Void)?) {
    onToolsChange = handler
  }

  /// 挂上挂起审批表（omp 的审批挂成确认卡、手机的作答经它交回，agent-adapters 08）。没挂上时探头的审批上报先不认（409）。
  public func setApprovals(_ approvals: PendingApprovals?) {
    self.approvals = approvals
  }

  // MARK: - 上报

  /// 探头的上报（上报入口按 `agent` 分过来）：是报到、实时内容还是审批，在这里看。认不出的交出去，入口按 422 回。
  public func ingest(_ json: HcJSON) async -> ProbeAck {
    if let hello = ProbeHello.parse(json) { return await ingest(hello) ? .accepted : .notAccepted }
    if let report = OmpLiveReport.parse(json) { return await ingest(report) ? .accepted : .notAccepted }
    if let open = OmpApprovalOpen.parse(json) { return await ingest(open) }
    if let signal = OmpApprovalSignal.parse(json) { return await ingest(signal) ? .accepted : .notAccepted }
    return .unrecognized
  }

  // MARK: - 对号

  /// 探头的一报道到。交出这一声有没有被认下——没有的理由记日志。
  public func ingest(_ hello: ProbeHello) async -> Bool {
    let key = "\(hello.terminal ?? "-")|\(hello.sessionId)"
    guard let terminal = hello.terminal, !terminal.isEmpty else {
      return reject(key, "omp: 探头的报到没带终端号，已丢弃（会话 \(hello.sessionId)）")
    }
    guard let row = await hc.get(terminal), row.state == .live else {
      return reject(key, "omp: 认不出终端 \(terminal)，报到已丢弃（会话 \(hello.sessionId)）")
    }
    // 同一条终端上另有一个进程在报（被挂起没退的前一个 omp）：hc 给了前台进程号时以前台为准；没给分不出，以最近的为准
    if let known = checkIns[terminal], let pid = hello.pid, known.pid != pid,
      let foreground = row.foreground?.pid, foreground != pid
    {
      return reject(
        key, "omp: 终端 \(terminal) 的前台进程是 \(foreground)，报到的进程 \(pid) 不是前台进程，已丢弃（会话 \(hello.sessionId)）")
    }
    dropped.remove(key)
    let checkIn = CheckIn(
      sessionId: hello.sessionId, sessionFile: hello.sessionFile, pid: hello.pid, probe: hello.probe,
      ompVersion: hello.agentVersion)
    let previous = checkIns.updateValue(checkIn, forKey: terminal)
    // 核对过的版本之外的不拦：第一次对上、或换了一个没核对过的版本时提一句，心跳不重复
    if let version = hello.agentVersion, !version.hasPrefix(Self.checkedVersionPrefix),
      previous?.ompVersion != version
    {
      log("omp: omp \(version) 不在核对过的版本（\(Self.checkedVersionPrefix)x）里，按原样接")
    }
    // 在会话树里换节点（omp 的 /tree）：会话号没变，但 omp 现在显示的是另一串对话——同样结束开着的流，重开读到的才是当前分支
    // （/rewind 与分叉在 omp 里是另建一份会话文件、换会话号，走上面换会话那条路）
    let branched = hello.why == "branch"
    // 同一条会话换了一个进程在跑（omp 退出后又接着它）：前一个进程挂着等手机的审批随它一起没了
    if let old = previous, let pid = hello.pid, old.pid != pid {
      dropQuestions(on: terminal)
      await approvals?.endAll(terminal: terminal, outcome: .cancelled)
    }
    // 心跳：会话没换、没清上下文、没在会话树里换节点，只更新记下的那一笔
    guard previous?.sessionId != hello.sessionId || hello.clear || branched else { return true }
    switch previous {
    case .none:
      let probe = hello.probe.map { "，探头 \($0)" } ?? ""
      let agent = hello.agentVersion.map { "，omp \($0)" } ?? ""
      log("omp: 终端 \(terminal) 对上了会话 \(hello.sessionId)\(probe)\(agent)")
    case .some(let old) where old.sessionId == hello.sessionId:
      // 会话号没变的两种：带 clear 是清了上下文，否则是切了分支
      let what = hello.clear ? "清了上下文" : "切换了分支"
      log("omp: 终端 \(terminal) 的会话 \(hello.sessionId) \(what)")
    case .some(let old):
      log("omp: 终端 \(terminal) 的会话从 \(old.sessionId) 换成了 \(hello.sessionId)")
    }
    // 换会话、清上下文、切换分支：实时状态从头来（旧会话进行中的内容、最近落盘的行、正在跑的工具都不算了；探头的序号接着记）；
    // 旧会话里挂着等手机的审批同样不算了（omp 换会话时把它们全部作废，探头也把请求收走）
    if previous != nil {
      var fresh = Live()
      fresh.seqMark = lives[terminal]?.seqMark
      lives[terminal] = fresh
      dropQuestions(on: terminal)
      await approvals?.endAll(terminal: terminal, outcome: .cancelled)
    }
    lives[terminal] = lives[terminal] ?? Live()
    // 第一次对上、换会话、清上下文同一个动作：这个终端上开着的流都结束，手机重开
    for stream in waiting.removeValue(forKey: terminal)?.values ?? [:].values { stream.switched() }
    for stream in opened.removeValue(forKey: terminal)?.values ?? [:].values { stream.switched() }
    return true
  }

  private func reject(_ key: String, _ line: String) -> Bool {
    if dropped.insert(key).inserted { log(line) }
    return false
  }

  // MARK: - 实时

  /// 探头的一条实时上报。只认这个终端报到的正是这条会话的；别的（bridge 重启后这里还空着、换会话后旧会话迟到的）
  /// 不认——入口回 409，探头先报一声到再送。
  func ingest(_ report: OmpLiveReport) async -> Bool {
    guard let terminal = report.terminal, let checkIn = checkIns[terminal],
      checkIn.sessionId == report.sessionId
    else { return false }
    var live = lives[terminal] ?? Live()
    // 没送到的会原样重发：按探头的序号只认第一次（换了进程就不比了，序号从头来；没带进程号的也不比——分不清是不是同一个进程）
    var items = report.items
    if let mark = live.seqMark, let pid = report.pid, mark.pid == pid {
      items = items.filter { $0.seq > mark.last }
    }
    if let last = items.last { live.seqMark = (report.pid, last.seq) }
    guard !items.isEmpty else {
      lives[terminal] = live
      return true
    }
    noteCut(items, on: terminal)
    var toolsChanged = false
    // 提问的开始 / 结束要挂卡、撤卡（中间要等挂起审批表），等这份上报在实时状态上落完再按先后处理
    var questions: [(String, QuestionChange)] = []
    // 这份上报翻出来的全部事件：每条流一次交齐，投影层全部接上之后只发布一次
    var batch: [NeutralEvent] = []
    for item in items {
      if applyTools(item, to: &live) { toolsChanged = true }
      switch item {
      case .question(_, let id, let args, let at, let big):
        questions.append((id, .open(args: args, at: at, big: big)))
      case .questionEnd(_, let id, let cancelled, let answers):
        questions.append((id, .end(cancelled: cancelled, answers: answers)))
      default: break
      }
      for event in OmpRowDictionary.events(for: item) {
        if case .landed = event { remember(event, in: &live) }
        live.live.apply(event)
        batch.append(event)
      }
    }
    for stream in opened[terminal]?.values ?? [:].values { stream.receive(batch) }
    lives[terminal] = live
    if toolsChanged, let onToolsChange { await onToolsChange(terminal) }
    for (id, change) in questions { await applyQuestion(change, id: id, on: terminal) }
    return true
  }

  /// 角标（GLOSSARY「tools」）：命令与子代理开始跑时记上、结束时去掉。后台调用（task 一类）调用先返回、事情还在跑，
  /// 等它的进度说到结束（omp 的 `details.async.state` 不再是 running）才去掉。交出角标数有没有变（变了要重推卡片）。
  private func applyTools(_ item: OmpLiveItem, to live: inout Live) -> Bool {
    let before = live.running.count
    switch item {
    case .toolStart(_, let id, let name, _, _):
      if OmpRowDictionary.countsTowardsTools(name) { live.running.insert(id) }
    case .toolEnd(_, let id, _, let background):
      if !background { live.running.remove(id) }
    case .toolState(_, let id, _, let state):
      if state != "running" { live.running.remove(id) }
    case .delta, .rows, .turnDone, .question, .questionEnd:
      break
    }
    return live.running.count != before
  }

  /// 探头截短过的落盘记录：记一行说有几条（手机上这一条是截过的，重开会话从文件读到的是全文）。
  private func noteCut(_ items: [OmpLiveItem], on terminal: String) {
    let cut = items.flatMap { item -> [OmpLandedEntry] in
      if case .rows(_, let landed) = item { return landed.filter { !$0.cut.isEmpty } }
      return []
    }
    guard !cut.isEmpty else { return }
    let fields = cut.prefix(3).flatMap(\.cut).joined(separator: "、")
    log("omp: 终端 \(terminal) 的实时上报里有 \(cut.count) 条落盘记录太大、探头已截断（\(fields)）；完整内容以会话文件为准")
  }

  // MARK: - 审批

  /// 探头挂着的审批请求（agent-adapters 08）：只认这个终端报到的正是这条会话的（与实时上报同一个规矩）；还没挂上挂起审批表
  /// 同理先不认（409：探头先报一声到再来）。认下了就把它挂上挂起审批表——开着这个终端的流上出确认卡——一直等到手机的作答
  /// （回给探头，由它交回 omp）或这条审批没经手机就结束（回一份空话）。
  private func ingest(_ open: OmpApprovalOpen) async -> ProbeAck {
    guard let terminal = open.terminal, let checkIn = checkIns[terminal], checkIn.sessionId == open.sessionId,
      let approvals
    else { return .notAccepted }
    return .answered(OmpApprovalOpen.answerBody(await approvals.hold(open.chatPrompt(), terminal: terminal)))
  }

  /// 探头后来报的（`approval_gone` / `approval_result`，线上格式见 ``OmpApprovalOpen`` 的头注释）。只认这个终端报到的正是这条会话的。
  /// 交出认没认下。
  private func ingest(_ signal: OmpApprovalSignal) async -> Bool {
    guard let terminal = signal.terminal, let checkIn = checkIns[terminal], checkIn.sessionId == signal.sessionId,
      let approvals
    else { return false }
    switch signal.kind {
    case .gone(let aborted):
      // 在 Mac 上答了、按 Esc 拒绝了 = 在别处答了；这一轮被打断带走的 = 被打断
      await approvals.end(terminal: terminal, requestId: signal.id, outcome: aborted ? .cancelled : .answeredElsewhere)
    case .result(let ok) where !ok:
      // 先答者生效：omp 回 false = 这条审批已经不在了（多半是两头同时答、Mac 那头先到一步）。手机那边已经按成功收场，这里只记一笔
      log("omp: 手机对终端 \(terminal) 审批 \(signal.id.prefix(8)) 的作答没生效：omp 那头这次审批已经不在了")
    case .result:
      break
    }
    return true
  }

  private func remember(_ event: NeutralEvent, in live: inout Live) {
    live.recent.append(event)
    if live.recent.count > Self.recentLimit { live.recent.removeFirst() }
  }

  /// 手机发了一句（message-model 05）：开着这条会话的每条流上出「发送中」占位，omp 把它写进会话时落盘的那行对上撤掉。
  /// omp 没有排队，所以只有这一种占位。没报到的终端没有实时可等，不记；没送到终端的那句照常撤回。
  /// 以 `/` 开头的命令不出占位（是不是你说的话由 omp 词典认）。
  public func noteSend(_ row: HcTerminal, text: String, delivered: Bool) async {
    let terminal = row.address
    if delivered && !OmpRowDictionary.isSpeech(text) { return }
    guard checkIns[terminal] != nil else { return }
    var live = lives[terminal] ?? Live()
    let event: NeutralEvent = delivered ? .phoneSent(text) : .phoneSendFailed(text)
    live.live.apply(event)
    lives[terminal] = live
    for stream in opened[terminal]?.values ?? [:].values { stream.receive([event]) }
  }

  // MARK: - 打开会话

  /// 打开会话：对上了就整读一次会话文件给出首条整串（适配器状态「正常」），还没对上给「没报到」的空整串；
  /// 两种流都挂着等这个终端换会话（以 UNAVAILABLE `session_switched` 结束，手机重开）。
  public func open(_ row: HcTerminal, limit: Int) async throws -> SessionContent? {
    let terminal = row.address
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let failure = StreamFailure { continuation.finish() }
    let id = UUID()
    let switched: @Sendable () -> Void = {
      failure.fail(RPCError(code: .unavailable, message: "session_switched: \(terminal)"))
    }
    var list = Bridge_V1_ProjectedList()
    if let checkIn = checkIns[terminal] {
      // 先登记、拿种子，后读文件：读的那一会儿到的上报攒在这条流里、读完按先后接上；读的那一会儿换了会话，这条流照样被结束
      let feed = ProjectedFeed(continuation: continuation)
      let live = lives[terminal] ?? Live()
      feed.seed(recent: live.recent, live: live.live)
      opened[terminal, default: [:]][id] = OpenStream(
        switched: switched, receive: { feed.receive($0) }, page: { feed.page(before: $0, limit: $1) })
      continuation.onTermination = { _ in Task { await self.release(terminal: terminal, id: id) } }
      let projection: TranscriptProjection
      do {
        if let path = checkIn.sessionFile {
          projection = try await read(path)
        } else {
          // 无头一类的会话 omp 不给会话文件：没有历史
          projection = TranscriptProjection()
        }
      } catch {
        continuation.finish()
        throw error
      }
      list = feed.start(with: projection, limit: limit)
      list.adapterState = .ok
    } else {
      list.adapterState = .notReported
      waiting[terminal, default: [:]][id] = OpenStream(switched: switched, receive: { _ in }, page: nil)
      continuation.onTermination = { _ in Task { await self.release(terminal: terminal, id: id) } }
    }
    return SessionContent(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  private func release(terminal: String, id: UUID) {
    waiting[terminal]?[id] = nil
    if waiting[terminal]?.isEmpty == true { waiting[terminal] = nil }
    opened[terminal]?[id] = nil
    if opened[terminal]?.isEmpty == true { opened[terminal] = nil }
  }

  /// 往上翻页（message-model 07）：问这个终端上开着的历史流（会话换号时旧会话的流已结束），谁的整串里有这个编号就由谁切。
  /// 没有开着的历史流、或都不认这个编号 → nil（调用方按游标失效回）。取自内存里的整份投影，不读文件。
  public func page(_ row: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply? {
    for stream in opened[row.address]?.values ?? [:].values {
      if let page = stream.page?(before, limit) { return page }
    }
    return nil
  }

  // MARK: - 卡片

  /// 卡片上 omp 给的几项：计时取 hc 终端记录的状态时刻（与没有适配器时一致）；对上号了就有可打开的会话记录；
  /// 角标是正在跑的命令与子代理数（按探头上报的工具调用起止算）。
  public func cardFacts(for terminal: HcTerminal) async -> CardFacts {
    CardFacts(
      hasTranscript: checkIns[terminal.address] != nil,
      tail: TranscriptTail(stateSince: terminal.statusMs ?? 0),
      tools: Int32(lives[terminal.address]?.running.count ?? 0))
  }

  // MARK: - hc 表的变化

  /// 挂上 hc 的变化：终端结束时清掉它对上的会话、实时状态与开着的历史流。返回摘钩子。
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
    let tracked = Set(checkIns.keys).union(waiting.keys).union(opened.keys).union(asking.keys)
    guard !tracked.isEmpty else { return }
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    var finished: [String] = []
    // 状态变了的终端上要是开着提问，看该不该挂卡（hc 这才报 omp 在等人、或者换了一道题）
    var toShow: [String] = []
    for terminal in tracked where kind == .snapshot || changed.contains(terminal) {
      guard let row = table[terminal], row.state == .live else {
        finished.append(terminal)
        continue
      }
      // omp 等人时等的是什么（审批 → 提问、换了一道题）：变了就记下时刻
      if lastStatus[terminal] != row.status {
        lastStatus[terminal] = row.status
        asking[terminal]?.statusChanged = .now
        if asking[terminal] != nil { toShow.append(terminal) }
      }
    }
    for terminal in finished { await finishTerminal(terminal) }
    for terminal in toShow { await showQuestionCard(on: terminal) }
  }

  /// 终端结束了（omp 不在了）：清掉它对上的会话、实时状态与开着的提问，挂着等它那头作答的审批、提问一起结束；开着的流先收到
  /// 「终端没了」（投影层撤掉进行中的块与占位、光标灭），不至于对着一条再也不会有事件的流干等。
  private func finishTerminal(_ terminal: String) async {
    checkIns[terminal] = nil
    lives[terminal] = nil
    waiting[terminal] = nil
    lastStatus[terminal] = nil
    dropQuestions(on: terminal)
    await approvals?.endAll(terminal: terminal, outcome: .cancelled)
    // 开着的流先收到「终端没了」（投影层撤掉进行中的块与占位、光标灭），不至于对着一条再也不会有事件的流干等
    for stream in opened.removeValue(forKey: terminal)?.values ?? [:].values { stream.receive([.terminalGone]) }
  }

  // MARK: - 提问（agent-adapters 09）

  /// 一个终端上的提问簿记：开着的提问、挂着卡的那一道、两次「上次变化」的时刻，与挂卡的并发闸。
  struct Asking: Sendable {
    /// 开着、还没在 omp 那头结束的提问（omp 给这次调用的号 → 提问）。只记主会话的。
    var open: [String: OpenQuestion] = [:]
    /// 挂着卡的那道提问的调用号。
    var held: String?
    /// hc 的状态上次变了的时刻、开着的提问上次增减的时刻：对不上是哪道题在等人时，等它们都稳下来。
    var statusChanged: ContinuousClock.Instant?
    var openChanged: ContinuousClock.Instant?
    /// 正在给这个终端挂卡；挂的途中又要挂一回的并进这一趟（同一终端同时只有一趟）。
    var showing = false
    var showAgain = false

    /// 开着的提问，按探头见到它们的先后。
    var oldest: [(id: String, question: OpenQuestion)] {
      open.sorted { $0.value.at < $1.value.at }.map { (id: $0.key, question: $0.value) }
    }
  }

  /// 一道开着的提问。
  struct OpenQuestion: Sendable {
    var question: OmpQuestion
    /// 探头见到它开始的时刻（毫秒）；卡上的时刻。
    var at: Int64
    /// 手机的作答已经发进 omp 的原生框（提交的回车发出去了）：这是 omp 应当收到的答案。
    var submitted: String?
    /// 手机上怎么答这道题。
    var answering = Answering.byKeys
    /// 作答发进去之后 omp 那头结束信号的出口（提交的回车发出之前占上）；没有作答在等 = nil。
    var endSignal: AsyncStream<QuestionEnd>.Continuation?

    /// 手机上怎么答这道题。除了「发键」，卡都是「去 Mac」的（原文）。
    enum Answering: Sendable, Equatable {
      /// 发键作答。
      case byKeys
      /// 先按「去 Mac」挂着：认不准 omp 开的是不是这道题（hc 报的提示文字对不上）。hc 报上它的问题就换回发键——
      /// 不换的话 hc 晚一步，这道题在手机上就一直答不了。
      case waitingForHc
      /// 不再发键：发键发到一半出了岔子（位次从此数不准），或者发出去了没等到确认（不知道框还开不开）。
      case refused
    }
  }

  /// 探头的一条上报里关于一道提问的事。
  private enum QuestionChange {
    case open(args: HcJSON?, at: Int64?, big: Bool)
    case end(cancelled: Bool, answers: [OmpQuestionAnswer])
  }

  /// 一道提问在 omp 那头结束了：怎么结束的（撤卡的结局）与 omp 收到的答案。
  struct QuestionEnd: Sendable {
    var outcome: Bridge_V1_PromptOutcome
    var answers: [OmpQuestionAnswer]
  }

  /// 表单太大、探头带不上：手机上只能去 Mac。
  static let tooBigForm = OmpQuestion(
    form: .macOnly(.init(raw: "这张表单太大，手机上带不过来", why: "表单太大，探头没带上")), raw: "这张表单太大，手机上带不过来",
    statusMessage: nil)

  private static var now: Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }

  /// 这道提问怎么结束的。手机的作答发出去了：omp 收到的答案对得上才是手机答的，对不上是在别处答了（两头同时答、Mac 那头
  /// 先到一步，或者按键落错了地方）；没经手机就答了也是在别处答了；没答就关了是被打断。
  private static func outcome(
    cancelled: Bool, submitted: String?, answers: [OmpQuestionAnswer]
  ) -> Bridge_V1_PromptOutcome {
    switch (cancelled, submitted) {
    case (true, _): return .cancelled
    case (false, .some(let expected)): return answers.contains { $0.answer == expected } ? .answered : .answeredElsewhere
    case (false, nil): return .answeredElsewhere
    }
  }

  private static func send(_ end: QuestionEnd, to signal: AsyncStream<QuestionEnd>.Continuation?) {
    guard let signal else { return }
    signal.yield(end)
    signal.finish()
  }

  private func applyQuestion(_ change: QuestionChange, id: String, on terminal: String) async {
    switch change {
    case .open(let args, let at, let big):
      // 同一道题又报一遍（心跳重发、没送到的重发）：只当一声提醒，再看一眼该不该挂卡（bridge 重启后卡自己回来）
      guard asking[terminal]?.open[id] == nil else { return await showQuestionCard(on: terminal) }
      guard let question = big ? Self.tooBigForm : OmpQuestion.read(args: args) else { return }
      var state = asking[terminal] ?? Asking()
      state.open[id] = OpenQuestion(question: question, at: at ?? Self.now)
      state.openChanged = .now
      asking[terminal] = state
      switch question.form {
      case .answerable(let answerable): log("omp: 终端 \(terminal) 的提问 \(id)：\(answerable.question)")
      case .macOnly(let macOnly): log("omp: 终端 \(terminal) 的提问 \(id) 手机上答不了，去 Mac：\(macOnly.why)")
      }
      await showQuestionCard(on: terminal)
    case .end(let cancelled, let answers):
      await endQuestion(id: id, cancelled: cancelled, answers: answers, on: terminal)
    }
  }

  /// 这道提问在 omp 那头结束了（原生框关了）：撤它的卡，等结束信号的作答拿到结局，再看这个终端上别的提问该不该挂卡。
  private func endQuestion(id: String, cancelled: Bool, answers: [OmpQuestionAnswer], on terminal: String) async {
    guard var state = asking[terminal], let question = state.open.removeValue(forKey: id) else { return }
    state.openChanged = .now
    if state.held == id { state.held = nil }
    asking[terminal] = state
    let outcome = Self.outcome(cancelled: cancelled, submitted: question.submitted, answers: answers)
    await approvals?.end(terminal: terminal, requestId: id, outcome: outcome)
    let how = cancelled ? "被取消了" : question.submitted == nil ? "没经手机就答了" : "手机的作答\(outcome == .answered ? "对上了" : "没对上")"
    log("omp: 终端 \(terminal) 的提问 \(id) 结束：\(how)")
    Self.send(QuestionEnd(outcome: outcome, answers: answers), to: question.endSignal)
    await showQuestionCard(on: terminal)
  }

  /// 这个终端上开着的提问不算了（换会话、清上下文、终端没了）：卡由调用方撤，等着结束信号的作答拿到「被打断」。
  /// 簿记本身留着（可能正有一趟挂卡没走完），走完见没有开着的提问就自己收掉。
  private func dropQuestions(on terminal: String) {
    for question in asking[terminal]?.open.values ?? [:].values {
      Self.send(QuestionEnd(outcome: .cancelled, answers: []), to: question.endSignal)
    }
    asking[terminal]?.open = [:]
    asking[terminal]?.held = nil
    asking[terminal]?.openChanged = nil
    settleChecks.removeValue(forKey: terminal)?.cancel()
  }

  /// 这个终端上开着的提问里，该挂卡的挂上。一个终端同时只挂一张；同一趟里又要挂的并进这一趟。
  private func showQuestionCard(on terminal: String) async {
    if asking[terminal]?.showing == true {
      asking[terminal]?.showAgain = true
      return
    }
    var state = asking[terminal] ?? Asking()
    state.showing = true
    state.showAgain = false
    asking[terminal] = state
    defer {
      var state = asking[terminal] ?? Asking()
      state.showing = false
      state.showAgain = false
      asking[terminal] = state.open.isEmpty ? nil : state
    }
    repeat {
      asking[terminal]?.showAgain = false
      await refreshQuestionCard(on: terminal)
    } while asking[terminal]?.showAgain == true
  }

  /// 挂卡的一趟：挂着的那张先认清——被别的信号撤了就不管它了，在等 hc 报上这道题问题的看 hc 报上没；然后看 hc 报的是不是
  /// 这里某道提问在等人。
  private func refreshQuestionCard(on terminal: String) async {
    settleChecks.removeValue(forKey: terminal)?.cancel()
    guard let approvals, checkIns[terminal] != nil else { return }
    let status = await status(of: terminal)
    if let held = asking[terminal]?.held {
      if await approvals.isHeld(requestId: held) {
        // 认不准 omp 开的是不是这道题时先按「去 Mac」挂了，hc 现在报上了它的问题：换回能答的——同一个编号，卡重发、
        // 不出结束事件。不换的话 hc 晚一步，这道题在手机上就一直答不了。
        let waiting = asking[terminal]?.open[held]
        guard let waiting, waiting.answering == .waitingForHc,
          status?.asks(waiting.question.statusMessage) == true
        else { return }
        log("omp: 终端 \(terminal) 的提问 \(held) hc 报上了它的问题，卡换回能答的")
        return await holdCard(waiting, id: held, on: terminal, hcReportsIt: true)
      }
      asking[terminal]?.held = nil
    }
    guard let state = asking[terminal], !state.open.isEmpty else { return }
    guard let status, status.isAskingAQuestion else { return }
    let open = state.oldest
    // 提示文字一字不差：开着的就是这道题的原生框
    if let (id, match) = open.first(where: { status.asks($0.question.question.statusMessage) }) {
      return await holdCard(match, id: id, on: terminal, hcReportsIt: true)
    }
    // 对不上：多半是 hc 的提示文字比探头的信号晚到一步（连着两个提问时常见）。等 hc 的状态与开着的提问都稳了一会儿再说
    // （两次变化里晚的那次起算）
    let lastChange = [state.statusChanged, state.openChanged].compactMap { $0 }.max() ?? .now
    let waited = ContinuousClock.now - lastChange
    guard waited >= settleWait else {
      scheduleSettleCheck(on: terminal, after: settleWait - waited)
      return
    }
    // 稳了还是对不上（这里算出的问题与 omp 报的不一样，或者开着的是别的原生框）：不猜，最老的那个先按「去 Mac」挂，
    // hc 后来报上它的问题再换回能答的
    guard let (id, oldest) = open.first else { return }
    let reported = (status.msg ?? "").prefix(80)
    log("omp: 终端 \(terminal) 的提问 \(id) 与 hc 报的提示对不上（hc：「\(reported)」），先按去 Mac 挂")
    await holdCard(oldest, id: id, on: terminal, hcReportsIt: false)
  }

  /// 隔一会儿再看一眼（只排一个；先看一眼的理由没了就由那一趟自己收场）。
  private func scheduleSettleCheck(on terminal: String, after delay: Duration) {
    guard settleChecks[terminal] == nil else { return }
    settleChecks[terminal] = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      await self?.settleCheckFired(on: terminal)
    }
  }

  private func settleCheckFired(on terminal: String) async {
    settleChecks[terminal] = nil
    await showQuestionCard(on: terminal)
  }

  /// `hcReportsIt`：hc 此刻是不是正报着这道题的问题（决定在等 hc 的那些换不换回发键）。
  private func holdCard(_ question: OpenQuestion, id: String, on terminal: String, hcReportsIt: Bool) async {
    guard let approvals else { return }
    let entry = question.held(hcReportsIt: hcReportsIt)
    asking[terminal]?.open[id] = entry
    asking[terminal]?.held = id
    await approvals.hold(entry.chatPrompt(id: id), terminal: terminal, answer: questionSender(id: id, terminal: terminal))
  }

  /// 这道提问换一种形态重挂（答得了的换成了「去 Mac」的）：同一个编号，卡重发、不出结束事件。卡已经被别的信号撤了就不重挂。
  private func holdAgain(_ entry: OpenQuestion, id: String, on terminal: String) async {
    asking[terminal]?.open[id] = entry
    guard let approvals, asking[terminal]?.held == id, await approvals.isHeld(requestId: id) else { return }
    await approvals.hold(entry.chatPrompt(id: id), terminal: terminal, answer: questionSender(id: id, terminal: terminal))
  }

  /// 手机的作答交到这里来发（挂起审批表按编号找回来调）。
  private func questionSender(id: String, terminal: String) -> @Sendable (Bridge_V1_AnswerPromptRequest.OneOf_Answer?) async throws -> Void {
    { [weak self] answer in
      guard let self else { throw PendingApprovals.alreadyResolved(id) }
      try await self.answerQuestion(id: id, on: terminal, answer: answer)
    }
  }

  /// 手机答一道提问：作答 → 按键，一步一步发进 omp 的原生框，每一步之前核对这道题还开着、卡还挂着、hc 报的正是这道题在等人；
  /// 发完等 omp 那头的结束信号，拿它收到的答案与手机上选的核对。成了卡已经撤掉（``endQuestion``），这里正常返回；不成的都抛错。
  private func answerQuestion(
    id: String, on terminal: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    guard let entry = asking[terminal]?.open[id] else { throw PendingApprovals.alreadyResolved(id) }
    guard case .answerable(let answerable) = entry.question.form, entry.answering == .byKeys else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 这道题手机上答不了，请在电脑上回答")
    }
    guard case .question(let response)? = answer, response.responses.count == 1, response.responses[0].index == 0 else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 缺少这道题的作答（选项，或文字）")
    }
    let plan = try answerable.field.plan(labels: response.responses[0].labels, text: response.responses[0].text)
    let statusMessage = entry.question.statusMessage ?? ""
    var endStream: AsyncStream<QuestionEnd>?

    for (index, step) in plan.steps.enumerated() {
      guard let approvals, asking[terminal]?.open[id] != nil, await approvals.isHeld(requestId: id) else {
        // 别的结束信号先到（在 Mac 上答了、被打断、终端没了）：卡已经撤了，一个键都不再发
        throw PendingApprovals.alreadyResolved(id)
      }
      guard await dialogIsUp(terminal, asking: statusMessage) else {
        throw await handToMac(id: id, on: terminal, reason: "没把作答发完——认不准 omp 的原生框还开着；请到电脑上看")
      }
      if index == plan.steps.count - 1 {
        // 回车发出去就是交卷了：先把「omp 应当收到什么」记下、把结束信号的出口占上——框一关结束信号就可能到
        let (stream, signal) = AsyncStream<QuestionEnd>.makeStream()
        var submitted = entry
        submitted.submitted = plan.expected
        submitted.endSignal = signal
        asking[terminal]?.open[id] = submitted
        endStream = stream
        endSignalGivesUp(id: id, on: terminal)
      }
      do {
        try await hc.passthrough(
          "terminal.keys", params: ["terminal": .string(terminal), "keys": .array(step.map(HcJSON.string))],
          failPrefix: "hc keys")
      } catch {
        // 不知道这一步落下去了没有：位次从此数不准，手机上不再答这道题
        log("omp: 终端 \(terminal) 的提问 \(id) 发键出错：\(error)")
        throw await handToMac(id: id, on: terminal, reason: "发键发到一半 hc 报了错（\(error)）；请到电脑上看")
      }
    }

    guard var end = await firstEnd(of: endStream) else {
      throw await handToMac(id: id, on: terminal, reason: "作答已经发给 omp，但没等到它收下的确认；请到电脑上看 omp 还问不问")
    }
    // 之后这道题怎么结束都不再有人等：出口收掉
    asking[terminal]?.open[id]?.endSignal = nil
    switch end.outcome {
    case .answered:
      return
    case .answeredElsewhere:
      let got = end.answers.first?.answer
      throw RPCError(
        code: .failedPrecondition,
        message: got.map { "answer_mismatch: omp 收到的答案是「\($0)」，和你在手机上选的不一样，请核对" }
          ?? "answer_mismatch: omp 没收到这道题的答案，请到电脑上看")
    default:
      throw PendingApprovals.alreadyResolved(id)
    }
  }

  /// hc 报的这个终端的状态：终端在、还活着、上报过状态才给。
  private func status(of terminal: String) async -> HcStatus? {
    guard let row = await hc.get(terminal), row.state == .live, let status = row.status else { return nil }
    return status
  }

  /// omp 的原生框正开着、问的正是这道题（hc 报「需要你、等的是提问」，提示文字与这道题的问题一字不差）。
  private func dialogIsUp(_ terminal: String, asking statusMessage: String) async -> Bool {
    guard let status = await status(of: terminal) else { return false }
    return status.asks(statusMessage)
  }

  /// 这道题手机上不再答了：卡换成「去 Mac」的（同一个编号、不出结束事件），等 omp 那头的结束信号撤它。
  /// 交出给手机的回执（「没等到确认」：不是已被处理，卡还在）。
  private func handToMac(id: String, on terminal: String, reason why: String) async -> RPCError {
    guard let entry = asking[terminal]?.open[id] else { return PendingApprovals.alreadyResolved(id) }
    log("omp: 终端 \(terminal) 的提问 \(id) 手机上不再答：\(why)")
    await holdAgain(entry.refusingKeys(), id: id, on: terminal)
    return RPCError(code: .unavailable, message: "answer_unconfirmed: \(why)")
  }

  /// 等了这么久 omp 那头还没结束：把出口收尾，等着的那一个拿到 nil（没等到）。
  private func endSignalGivesUp(id: String, on terminal: String) {
    Task { [weak self] in
      try? await Task.sleep(for: self?.confirmWait ?? .zero)
      await self?.giveUpWaiting(id: id, on: terminal)
    }
  }

  private func giveUpWaiting(id: String, on terminal: String) {
    asking[terminal]?.open[id]?.endSignal?.finish()
  }

  /// 结束信号流的第一条；流被收尾而一条都没来 = nil。
  private func firstEnd(of stream: AsyncStream<QuestionEnd>?) async -> QuestionEnd? {
    guard let stream else { return nil }
    var first: QuestionEnd?
    for await end in stream {
      first = end
      break
    }
    return first
  }

  // MARK: - 给测试看的（业务逻辑不读）

  func session(for terminal: String) -> CheckIn? {
    checkIns[terminal]
  }
}

extension HcStatus {

  /// omp 正等着人答一道题（hc 报「需要你、等的是提问」），不看是哪一道。
  var isAskingAQuestion: Bool { state == .blocked && kind == "question" }

  /// omp 正等着人答的正是这道题：提示文字与它的问题一字不差。omp 开着原生框时报的提示文字就是这道题的问题
  /// （`OmpQuestion.statusMessage`）；不知道它会报什么（nil、空）= 对不上。
  func asks(_ statusMessage: String?) -> Bool {
    guard let statusMessage, !statusMessage.isEmpty else { return false }
    return isAskingAQuestion && msg == statusMessage
  }
}

extension OmpAdapter.OpenQuestion {

  /// 确认卡：答得了的 = 一道选择题（选项，或者没有选项的填空）+ 表单里的说明；答不了的 = 原文（手机上只读、提示去电脑上答）。
  /// 编号是 omp 给这次调用的号，时刻是探头见到提问开始的那一刻。
  func chatPrompt(id: String) -> Bridge_V1_ChatPrompt {
    .with {
      $0.requestID = id
      $0.createdAt = at
      $0.content = .question(.with { card in
        switch question.form {
        case .answerable(let answerable) where answering == .byKeys: card.questions = [answerable.card]
        case .answerable: card.macOnly = question.raw
        case .macOnly(let macOnly): card.macOnly = macOnly.raw
        }
      })
    }
  }

  /// 挂卡前定下手机上怎么答它。答不了的表单不发键；还发得了键的，hc 此刻正报着这道题的问题就发键（在等 hc 的到这儿换回来），
  /// 没报上就先按「去 Mac」挂着等它。不再发键的怎么挂都不变。
  func held(hcReportsIt: Bool) -> OmpAdapter.OpenQuestion {
    var out = self
    if !question.form.isAnswerable { out.answering = .refused }
    else if hcReportsIt {
      if out.answering == .waitingForHc { out.answering = .byKeys }
    } else if out.answering == .byKeys {
      out.answering = .waitingForHc
    }
    return out
  }

  /// 发键出了岔子：这道题手机上不再答，卡换成「去 Mac」的。
  func refusingKeys() -> OmpAdapter.OpenQuestion {
    var out = self
    out.answering = .refused
    return out
  }
}
