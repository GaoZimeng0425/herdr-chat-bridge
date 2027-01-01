import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// opencode 的适配器（agent-adapters 10 对号、11 历史；实时内容在 12、审批与提问在 13）：靠 opencode 的界面插件（它的探头）
/// 认「这个 hc 终端里现在是哪条 opencode 会话」，打开会话时经 opencode 的本机服务把这条会话的消息拉全。
///
/// - **没报到**：登记了这个适配器、但这个终端上还没有插件的报到（卸了插件，或这条 opencode 里插件还没加载）。打开会话得到一份
///   带「没报到」状态的空整串——手机据此显示 opencode 的提示；这条流挂在终端上等。
/// - **报到**：插件带着终端号与会话号报来（加载时、换了会话、心跳；上报入口按 `agent` 分过来，见 ``ProbeHello``）。规则与 omp 是
///   同一份（``CheckInBook``）：认得出终端就记「终端 → 会话」；第一次对上、换了会话，这个终端上开着的流一律以「会话换了」结束——
///   手机重开，重开拿到的整串说「正常」。心跳什么都不动。认不出终端的报到丢弃并记日志。
/// - **没有会话号的新会话**：opencode 的 `/new` 只是把界面切回首页，会话号要到第一句发出时才生成。插件这时报空会话号：算对上了、
///   适配器状态「正常」、整串为空（它确实还没有内容）；第一句一发、会话号有了，插件再报，流照样结束、手机重开。
///   不这么报的话，手机会一直挂着上一条会话。
/// - **历史（11）**：打开时把报到里那条会话的消息分页拉全（``OpencodeService``），经 opencode 词典翻成中立行
///   （``OpencodeRowDictionary``），整份投影跟着这条流留在内存；往上翻页从这份投影里取，不问服务。在 opencode 里撤销过的
///   会话只给撤销点之前的消息（界面只画这些）。
///   读的期间换了会话，这条流照样以「会话换了」结束（先登记、后读）。
/// - **本机服务用不了**（没开、连不上、口令不对）：打开得到一份带「不可用」的空整串，流开着等；之后每一声心跳上再试一次服务，
///   连得上就以「会话换了」结束它（手机重开拿历史）。没有定时器。服务在、只是没有这条会话：按空会话算，状态「正常」。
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
  /// opencode 的本机服务（读历史）。
  private let service: OpencodeService
  /// 一条开着的会话流在这个适配器里的全部：往上翻页问 `page`；终端没了时结束它（换会话的结束走 ``CheckInBook`` 的那一下）。
  struct OpenStream: Sendable {
    let id: UUID
    let end: @Sendable () -> Void
    let page: @Sendable (_ before: String, _ limit: Int) -> Bridge_V1_ProjectedHistoryReply?
  }

  private var book = CheckInBook<OpenStream>()
  /// 打开时本机服务用不了、还开着等的流（终端 → 流的编号）：插件的心跳到了就再试一次服务，连得上就以「会话换了」结束它们。
  private var unavailable: [String: Set<UUID>] = [:]
  /// 「历史拿不到」记过日志的情形（终端 → 那次的情形）：同一件事不反复记，情形变了才再记。
  private var noted: [String: OpencodeServiceError.Unavailable] = [:]
  /// 正在再试服务的终端：上一次再试还没回来，心跳又到了，不再叠一个请求。
  private var retrying: Set<String> = []
  /// 已经记过日志的「hc 与插件说的不是同一条会话」：终端 →（插件报的会话 + hc 列的那几条）。同一件事不反复记。
  private var crossChecks: [String: Set<String>] = [:]
  private var dropHcChange: (@Sendable () async -> Void)?

  public init(hc: HcClient, log: @escaping @Sendable (String) -> Void = { _ in }) {
    self.init(hc: hc, log: log, service: OpencodeService())
  }

  /// 注入 opencode 的本机服务客户端（读出的消息是内部类型，所以这个初始化方法不公开）；测试指向桩上的登记文件。
  init(hc: HcClient, log: @escaping @Sendable (String) -> Void, service: OpencodeService) {
    self.hc = hc
    self.log = log
    self.service = service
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
    // opencode 这头换了会话、换了进程都没有别的要收拾（实时内容与确认卡在后面的票）；开着的流都结束了，等服务的也就不在了
    for end in admission.ends { end() }
    guard let terminal = hello.terminal else { return admission.change }
    if admission.change == .again, unavailable[terminal]?.isEmpty == false {
      // 另起一个去再试：不让心跳的回包等它（服务卡着不回话时一个请求要等到时限，插件等回包只等 2 秒，会把这声心跳当成没送到）
      Task { await self.retryUnavailable(on: terminal) }
    } else if admission.change != .again {
      forgetUnavailable(terminal)
    }
    return admission.change
  }

  /// 插件的心跳到了、而这个终端上有打开时服务用不了、还开着等的流：再试一下服务（只取会话信息）。连得上（或者服务应了、
  /// 只是会话没有了）就以「会话换了」结束那些流——手机自动重开，重开拿历史；还连不上就什么都不动。
  /// 没有定时器，全靠插件的心跳；上一次再试还没回来时心跳又到了，不叠第二个请求。
  private func retryUnavailable(on terminal: String) async {
    guard let waiting = unavailable[terminal], !waiting.isEmpty, let checkIn = book[terminal],
      !retrying.contains(terminal)
    else { return }
    retrying.insert(terminal)
    defer { retrying.remove(terminal) }
    do {
      _ = try await service.info(of: checkIn.sessionId)
    } catch OpencodeServiceError.unavailable {
      return
    } catch {
      // 服务应了：会话没有了、回的东西不对，都算连上了——重开拿到的是什么就是什么
    }
    // 取信息的这一会儿换了会话、或者终端没了：那些流已经结束过了
    guard let still = unavailable[terminal]?.intersection(waiting), !still.isEmpty else { return }
    for stream in book.opened(on: terminal) where still.contains(stream.id) {
      book.release(terminal, id: stream.id)
      stream.end()
      forgetUnavailable(terminal, stream.id)
    }
    log("opencode: 终端 \(terminal) 的本机服务又连上了，开着的会话重开拿历史")
  }

  /// 等服务的流不算了（流结束了、换会话了、终端没了）。只摘掉 `id` 这一条时传它，整个终端的都摘掉时不传。
  private func forgetUnavailable(_ terminal: String, _ id: UUID? = nil) {
    if let id {
      unavailable[terminal]?.remove(id)
    } else {
      unavailable[terminal] = nil
    }
    if unavailable[terminal]?.isEmpty ?? true {
      unavailable[terminal] = nil
      noted[terminal] = nil
    }
  }

  // MARK: - 打开会话

  /// 打开会话：对上了就把这条会话的消息拉全、给出「正常」的首条整串，还没对上给「没报到」的空整串；
  /// 这几种流都挂着等这个终端换会话（以 UNAVAILABLE `session_switched` 结束，手机重开）。
  ///
  /// 本机服务用不了（没开、连不上、口令不对）：给一份带「不可用」的空整串——手机据此提示怎么办——流照样开着等，
  /// 插件的心跳到了再试（``retryUnavailable(on:)``）。服务在、只是没有这条会话（在 opencode 里删了）：按空会话算、
  /// 状态「正常」。服务自己出了岔子（回的东西不对）：往外抛，手机走读会话失败。
  public func open(_ row: HcTerminal, limit: Int) async throws -> SessionContent? {
    let terminal = row.address
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let failure = StreamFailure { continuation.finish() }
    let id = UUID()
    let switched: @Sendable () -> Void = {
      failure.fail(RPCError(code: .unavailable, message: "session_switched: \(terminal)"))
    }
    var list = Bridge_V1_ProjectedList()
    if let checkIn = book[terminal] {
      // 先登记、后读：读的那一会儿换了会话，这条流照样以「会话换了」结束（旧会话的整串照发，手机重开拿新会话的）
      let feed = ProjectedFeed(continuation: continuation)
      book.hold(
        terminal, id: id, bound: true, end: switched,
        stream: OpenStream(id: id, end: switched, page: { feed.page(before: $0, limit: $1) }))
      continuation.onTermination = { _ in Task { await self.release(terminal: terminal, id: id) } }
      if checkIn.sessionId.isEmpty {
        // 还没有会话号的新会话：它确实还没有内容，不问服务
        list.adapterState = .ok
      } else {
        do {
          // 撤销点跟消息一起取（两个请求并行）；会话信息取不到不算读失败，只是不按撤销点裁
          async let fetched = service.messages(of: checkIn.sessionId)
          async let info = service.info(of: checkIn.sessionId)
          let messages = try await fetched
          let undone = (try? await info)?["revert"]?["messageID"]?.string
          var projection = TranscriptProjection()
          for row in OpencodeRowDictionary().rows(from: messages, revertedAt: undone) { projection.apply(row) }
          list = feed.start(with: projection, limit: limit)
          list.adapterState = .ok
        } catch OpencodeServiceError.notFound {
          list.adapterState = .ok
          log("opencode: 终端 \(terminal) 对上的会话 \(checkIn.sessionId) 在它的本机服务里已经没有了，按空会话打开")
        } catch OpencodeServiceError.unavailable(let why) {
          list.adapterState = .unavailable
          // 读的那一会儿换了会话的话，这条流已经结束、从簿记里摘掉了，不用再等
          if book.opened(on: terminal).contains(where: { $0.id == id }) {
            unavailable[terminal, default: []].insert(id)
            if noted[terminal] != why {
              noted[terminal] = why
              log("opencode: 终端 \(terminal) 的历史拿不到：本机服务\(why.shown)；服务恢复后，插件的心跳到了会再试")
            }
          }
        }
      }
    } else {
      list.adapterState = .notReported
      book.hold(terminal, id: id, bound: false, end: switched)
      continuation.onTermination = { _ in Task { await self.release(terminal: terminal, id: id) } }
    }
    return SessionContent(
      list: list,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  private func release(terminal: String, id: UUID) {
    book.release(terminal, id: id)
    forgetUnavailable(terminal, id)
  }

  /// 往上翻页（message-model 07）：问这个终端上开着的历史流（会话换号时旧会话的流已结束），谁的整串里有这个编号就由谁切。
  /// 没有开着的历史流、或都不认这个编号 → nil（调用方按游标失效回）。取自内存里的整份投影，不问服务。
  public func page(_ row: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply? {
    for stream in book.opened(on: row.address) {
      if let page = stream.page(before, limit) { return page }
    }
    return nil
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
        forgetUnavailable(terminal)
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
