import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// opencode 的适配器（agent-adapters 10 对号；历史在 11、实时内容在 12、审批与提问在 13）：靠 opencode 的界面插件（它的探头）
/// 认「这个 hc 终端里现在是哪条 opencode 会话」。
///
/// - **没报到**：登记了这个适配器、但这个终端上还没有插件的报到（卸了插件，或这条 opencode 里插件还没加载）。打开会话得到一份
///   带「没报到」状态的空整串——手机据此显示 opencode 的提示；这条流挂在终端上等。
/// - **报到**：插件带着终端号与会话号报来（加载时、换了会话、心跳；上报入口按 `agent` 分过来，见 ``ProbeHello``）。规则与 omp 是
///   同一份（``CheckInBook``）：认得出终端就记「终端 → 会话」；第一次对上、换了会话，这个终端上开着的流一律以「会话换了」结束——
///   手机重开，重开拿到的整串说「正常」。心跳什么都不动。认不出终端的报到丢弃并记日志。
/// - **没有会话号的新会话**：opencode 的 `/new` 只是把界面切回首页，会话号要到第一句发出时才生成。插件这时报空会话号：算对上了、
///   适配器状态「正常」、整串为空（它确实还没有内容）；第一句一发、会话号有了，插件再报，流照样结束、手机重开。
///   不这么报的话，手机会一直挂着上一条会话。
/// - **hc 状态里的会话号只作核对**：opencode 在忙 / 等人时经 OSC 7501 报的子记录按会话号列出（hc `records` 的键，
///   ``HcTerminal/recordIds``）。与插件报的当前会话对不上就记一笔日志，以插件为准、不动对上的会话——开了多个标签页时当前标签页
///   空闲、另一条在忙，对不上是正常的；插件比 hc 晚看到换会话的一小会儿也一样。别的界面终端里一条会话在忙时，这个终端的
///   hc 记录里也会列它（界面共用一个后台服务）——那是别的终端对上的会话，不算对不上、不记。
/// - 终端结束时在「hc 表变了」时顺手清掉它对上的会话、结束它上面开着的流（手机重开时 bridge 说这条终端不在了），没有定时器。
public actor OpencodeAdapter: AgentAdapter {

  public let kind = "opencode"

  /// 核对过的 opencode 版本（spec「探头与上报通道」）：报到带的是别的大版本时不拦，只在第一次对上时提一句。
  static let checkedVersionPrefix = "2."

  private let hc: HcClient
  private let log: @Sendable (String) -> Void
  /// 一条开着的会话流在这个适配器里的全部：没有内容可给，只需要能在终端没了的时候结束它（换会话的结束走 ``CheckInBook`` 的那一下）。
  struct OpenStream: Sendable {
    let end: @Sendable () -> Void
  }

  private var book = CheckInBook<OpenStream>()
  /// 已经记过日志的「hc 与插件说的不是同一条会话」：终端 →（插件报的会话 + hc 列的那几条）。同一件事不反复记。
  private var crossChecks: [String: Set<String>] = [:]
  private var dropHcChange: (@Sendable () async -> Void)?

  public init(hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in }) {
    self.hc = hc
    self.log = log
  }

  // MARK: - 上报

  /// 插件的报到（上报入口按 `agent` 分过来）。只认报到；认不出的交出去，入口按 422 回。
  public func ingest(_ json: HcJSON) async -> ProbeAck {
    guard let hello = ProbeHello.parse(json) else { return .unrecognized }
    return await admit(hello) == nil ? .notAccepted : .accepted
  }

  private func admit(_ hello: ProbeHello) async -> CheckInBook<OpenStream>.Admission.Change? {
    var row: HcTerminal?
    if let terminal = hello.terminal, !terminal.isEmpty { row = await hc.get(terminal) }
    guard
      let admission = book.admit(
        hello, row: row, name: kind, probeNoun: "插件", checkedVersion: Self.checkedVersionPrefix, log: log)
    else { return nil }
    // opencode 这头换了会话、换了进程都没有别的要收拾（实时内容与确认卡在后面的票）
    for end in admission.ends { end() }
    return admission.change
  }

  // MARK: - 打开会话

  /// 打开会话：对上了给「正常」的空整串（历史在 11 票），还没对上给「没报到」的空整串；两种流都挂着等这个终端换会话
  /// （以 UNAVAILABLE `session_switched` 结束，手机重开）。
  public func open(_ row: HcTerminal, limit: Int) async throws -> SessionContent? {
    let terminal = row.address
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let failure = StreamFailure { continuation.finish() }
    let id = UUID()
    let switched: @Sendable () -> Void = {
      failure.fail(RPCError(code: .unavailable, message: "session_switched: \(terminal)"))
    }
    let bound = book[terminal] != nil
    var list = Bridge_V1_ProjectedList()
    list.adapterState = bound ? .ok : .notReported
    book.hold(terminal, id: id, bound: bound, end: switched, stream: OpenStream(end: switched))
    continuation.onTermination = { _ in Task { await self.release(terminal: terminal, id: id) } }
    return SessionContent(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  private func release(terminal: String, id: UUID) {
    book.release(terminal, id: id)
  }

  /// 这个终端眼下对上的会话号（空串 = 还没有会话号的新会话）；没对上为 nil。给测试看的，业务逻辑不读它。
  func sessionId(for terminal: String) -> String? {
    book[terminal]?.sessionId
  }

  // MARK: - 卡片

  /// 卡片上 opencode 给的几项：计时取 hc 终端记录的状态时刻（与没有适配器时一致）；对上了有编号的会话就有可打开的会话记录
  /// （还没有会话号的新会话没有）；角标在 12 票之前是 0。
  public func cardFacts(for terminal: HcTerminal) async -> CardFacts {
    CardFacts(
      hasTranscript: book[terminal.address]?.sessionId.isEmpty == false,
      tail: TranscriptTail(stateSince: terminal.statusMs ?? 0))
  }

  // MARK: - hc 表的变化

  /// 挂上 hc 的变化：终端结束时清掉它对上的会话、结束它上面开着的流；状态里带的会话号拿来核对。返回摘钩子。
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
    let tracked = book.tracked
    guard !tracked.isEmpty else { return }
    let table = Dictionary(await hc.terminals().map { ($0.address, $0) }, uniquingKeysWith: { _, new in new })
    for terminal in tracked where kind == .snapshot || changed.contains(terminal) {
      guard let row = table[terminal], row.state == .live else {
        // 终端没了：它上面开着的流都结束（手机重开时 bridge 说这条终端不在了），不至于对着一条再也不会有事件的流干等
        for stream in book.forget(terminal) { stream.end() }
        crossChecks[terminal] = nil
        continue
      }
      crossCheck(row)
    }
  }

  /// hc 报的在忙 / 等人的会话里没有插件报的当前会话：记一笔，以插件为准。同一件事只记一次。
  /// opencode 的界面共用一个后台服务：哪条会话在忙，别的界面终端的 hc 记录里也会列它（2026-12-08 真机日志）——列的恰好是
  /// 别的终端对上的会话时不算对不上，只有谁都没对上的会话才是真的解释不了。
  private func crossCheck(_ row: HcTerminal) {
    guard let bound = book[row.address], !row.recordIds.isEmpty else { return }
    let boundElsewhere = book.sessions.filter { $0.key != row.address }.map(\.value.sessionId)
    let unexplained = row.recordIds.filter { $0 != bound.sessionId && !boundElsewhere.contains($0) }
    guard !unexplained.isEmpty else { return }
    let signature = bound.sessionId + "\u{1f}" + unexplained.joined(separator: "\u{1f}")
    if crossChecks[row.address, default: []].insert(signature).inserted {
      let current = bound.sessionId.isEmpty ? "（还没有编号的新会话）" : " " + bound.sessionId
      log(
        "opencode: hc 报终端 \(row.address) 在忙 / 等人的会话是 \(unexplained.joined(separator: "、"))，"
          + "插件报的当前会话是\(current)，对不上；以插件为准")
    }
  }
}
