import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// omp 的适配器（agent-adapters 05 对号、06 历史）：按探头（omp 的一个扩展）的报到认「这个 hc 终端里是哪条 omp 会话」，
/// 对上之后打开会话就整读一次那条会话的文件。
///
/// - **没报到**：登记了这个适配器、但这个终端上还没有探头的报到（装了探头、这条 omp 会话还没重启）。打开会话得到一份
///   带「没报到」状态的空整串——手机据此显示「重启 omp 后自动接入」；这条流挂在终端上等。
/// - **报到**：探头带着终端号与会话号报来（会话启动、换会话、心跳；上报入口按 `agent` 分过来，见 ``ProbeHello``）。
///   认得出终端就记下「终端 → 会话」。会话号与原先记的不一样（第一次对上、`/new`、`/resume`、fork）时，这个终端上
///   开着的流一律以「会话换了」结束——手机重开，重开拿到的整串说「正常」。心跳（会话号没变）什么都不动。
/// - **认不出终端的报到丢弃并记日志**：没带终端号、终端不在 hc 表里或不 live、同一条终端上另有一个进程在报而它不是
///   前台进程（被挂起没退的前一个 omp）。同一件事只记一次，心跳再来不刷屏；不影响别的会话。
///   bridge 重启后这里空了：开着的 omp 会话靠心跳重新报到，第一次心跳就当「第一次对上」。
/// - **历史（06）**：打开时把报到里那条会话文件整读一次，经 omp 词典翻成中立行、只取当前分支（`readOmpProjectionRead`），
///   整份投影跟着这条流留在内存；往上翻页从这份投影里取，不读文件。文件还没写出来 = 空会话；读不下去 → 抛给调用方
///   （`read_transcript_failed`），不给半截整串。读的期间换了会话，这条流照样以「会话换了」结束（先登记、后读）。
///
/// 实时内容（07）还没接：打开之后新说的话、新的回复要重开才看得到。发话、打断、读屏与确认卡不在这里（各 agent 共用）。
/// 没有任何定时器：终端结束时清掉它对上的会话，在「hc 表变了」时顺手做。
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

  /// 这个终端上开着的一条 OpenProjected 流：对上了会话（或换了会话）时调 `switched`，这条流以「会话换了」结束；
  /// 往上翻页问 `page`（还没读出历史的、挂着等报到的流没有）。
  private struct OpenStream: Sendable {
    let switched: @Sendable () -> Void
    let page: (@Sendable (_ before: String, _ limit: Int) -> Bridge_V1_ProjectedHistoryReply?)?
  }

  private let hc: HcClient
  private let log: @Sendable (String) -> Void
  /// 读一份 omp 会话文件算出整串。缺省读真实文件（读文件不占着这个 actor）；测试注入别的读法。
  private let read: @Sendable (String) async throws -> TranscriptProjection
  /// 终端 → 眼下对上的会话。
  private var checkIns: [String: CheckIn] = [:]
  /// 打开时还没对上、挂在终端上等的流。
  private var waiting: [String: [UUID: OpenStream]] = [:]
  /// 对上之后打开的流：等换会话。
  private var opened: [String: [UUID: OpenStream]] = [:]
  /// 已经记过日志的丢弃（终端号或「-」+ 会话号）：同一件事不反复记。
  private var dropped: Set<String> = []
  private var dropHcChange: (@Sendable () async -> Void)?

  public init(hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in }) {
    self.init(hc: hc, log: log, read: { path in try readOmpProjectionRead(path: path) })
  }

  /// 注入读法（读出的整串是内部类型，所以这个初始化方法不公开）。
  init(
    hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in },
    read: @escaping @Sendable (String) async throws -> TranscriptProjection
  ) {
    self.hc = hc
    self.log = log
    self.read = read
  }

  // MARK: - 对号

  /// 探头的一报道到（上报入口按 `agent` 分过来）。交出这一声有没有被认下——没有的理由记日志。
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
    // 心跳：会话没换，只更新记下的那一笔
    guard previous?.sessionId != hello.sessionId else { return true }
    switch previous {
    case .none:
      let probe = hello.probe.map { "，探头 \($0)" } ?? ""
      let agent = hello.agentVersion.map { "，omp \($0)" } ?? ""
      log("omp: 终端 \(terminal) 对上了会话 \(hello.sessionId)\(probe)\(agent)")
    case .some(let old):
      log("omp: 终端 \(terminal) 的会话从 \(old.sessionId) 换成了 \(hello.sessionId)")
    }
    // 第一次对上与换会话同一个动作：这个终端上开着的流都结束，手机重开
    for stream in waiting.removeValue(forKey: terminal)?.values ?? [:].values { stream.switched() }
    for stream in opened.removeValue(forKey: terminal)?.values ?? [:].values { stream.switched() }
    return true
  }

  private func reject(_ key: String, _ line: String) -> Bool {
    if dropped.insert(key).inserted { log(line) }
    return false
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
      // 先登记、后读文件：读的那一会儿换了会话，这条流照样被结束
      let feed = ProjectedFeed(continuation: continuation)
      opened[terminal, default: [:]][id] = OpenStream(switched: switched, page: { feed.page(before: $0, limit: $1) })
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
      waiting[terminal, default: [:]][id] = OpenStream(switched: switched, page: nil)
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

  /// 卡片上 omp 给的几项：计时取 hc 终端记录的状态时刻（与没有适配器时一致）；对上号了就有可打开的会话记录。
  /// 角标按工具调用的起止事件数是 07 票的事，现在为 0。
  public func cardFacts(for terminal: HcTerminal) async -> CardFacts {
    CardFacts(hasTranscript: checkIns[terminal.address] != nil, tail: TranscriptTail(stateSince: terminal.statusMs ?? 0))
  }

  // MARK: - hc 表的变化

  /// 挂上 hc 的变化：终端结束时清掉它对上的会话与开着的历史流。返回摘钩子。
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
    let tracked = Set(checkIns.keys).union(waiting.keys).union(opened.keys)
    guard !tracked.isEmpty else { return }
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    for terminal in tracked where kind == .snapshot || changed.contains(terminal) {
      if let row = table[terminal], row.state == .live { continue }
      checkIns[terminal] = nil
      waiting[terminal] = nil
      opened[terminal] = nil
    }
  }

  // MARK: - 给测试看的（业务逻辑不读）

  func session(for terminal: String) -> CheckIn? {
    checkIns[terminal]
  }
}
