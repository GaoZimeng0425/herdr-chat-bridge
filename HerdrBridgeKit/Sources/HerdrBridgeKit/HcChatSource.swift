import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 会话读取参数。
public struct TranscriptOptions: Sendable {
  /// Claude 的配置目录（默认 `~/.claude`）；测试用临时目录。
  public var claudeDir: URL?
  /// 手动压缩后补读会话文件尾部的等法（message-model 06，`CompactionTailReader`）；测试可调短。
  public var compactionTailWaits: [Duration]

  public init(claudeDir: URL? = nil, compactionTailWaits: [Duration] = CompactionTailReader.defaultWaits) {
    self.claudeDir = claudeDir
    self.compactionTailWaits = compactionTailWaits
  }
}

/// ChatSource 的真 hc 实现：hc 终端表查终端，会话内容按这个终端的 agent 种类分给适配器（``AdapterRegistry``，
/// agent-adapters 01）。认不出的种类没有适配器——空白页。
///
/// 打开会话（OpenProjected）：适配器交出首条整串与之后的内容事件（Claude：打开时整读一次会话文件算出整份投影，之后靠
/// Mods 的上报接着长），确认卡事件由这里并进同一条流。发话、打断、读屏与确认卡的作答各 agent 共用：send / interrupt /
/// readScreen 透传 hc；确认卡的生命周期与作答归挂起审批表（``PendingApprovals``，stateless-bridge 10）。
public actor HcChatSource: ChatSource {

  private let hc: HcClient
  /// 挂起审批表（各 agent 共用）。靠探头的适配器要把自己的审批挂上来，所以 internal（宿主 / 测试经 `OmpAdapter.setApprovals` 挂）。
  let approvals: PendingApprovals
  private let adapters: AdapterRegistry
  /// Claude 的实时会话台：没给登记处时自建的 Claude 适配器用它。宿主（mac app）自己建一台、同时交给上报入口。
  let live: LiveSessions
  /// 一次切换至多多久：hc 发送会等 Mac 上没打完的草稿最长 60 秒，发出去之后再给 Claude 15 秒报换成。
  public static let defaultSwitchLimit: Duration = .seconds(75)
  let switchLimit: Duration
  /// 切换的前置检查要用。
  var terminals: HcClient { hc }
  var adapterRegistry: AdapterRegistry { adapters }

  /// 还开着的确认卡订阅数。internal，只为让测试断言「客户端取消流后这条流的订阅确实退了」；业务逻辑不读。
  var promptSubscriberCount: Int {
    get async { await approvals.subscriberCount }
  }

  /// `adapters` 缺省 = 只登记了 Claude（用 `options` 与 `live` 建的那一个）。
  public init(
    hc: HcClient, options: TranscriptOptions = TranscriptOptions(),
    approvals: PendingApprovals = PendingApprovals(), live: LiveSessions? = nil,
    adapters: AdapterRegistry? = nil, switchLimit: Duration = HcChatSource.defaultSwitchLimit
  ) {
    self.switchLimit = switchLimit
    self.hc = hc
    self.approvals = approvals
    let live = live ?? LiveSessions(hc: hc, options: .init(claudeDir: options.claudeDir))
    self.live = live
    self.adapters = adapters ?? .claudeOnly(hc: hc, options: options, live: live)
  }

  /// 没有适配器的终端：空白页。
  private static let emptyList = Bridge_V1_ProjectedList()

  /// 打开会话（message-model 02 / 03）：原子地取整串并订阅之后的事件（四种操作与确认卡）。整串与内容事件来自这个终端的
  /// agent 的适配器；确认卡事件来自挂起审批表，并进同一条流。消费方释放流或调用 cancel() = 退订（两边的订阅一起退）。
  /// 返回 nil = 无此终端；终端在但非 agent 抛 ``ChatSourceError/notAnAgent``。
  /// 读不下去 → UNAVAILABLE（`read_transcript_failed`），不给半截整串。
  public func openProjected(terminal: String, limit: Int) async throws -> ProjectedSubscription? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.state != .finished else { throw ChatSourceError.finished(terminal) }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    let (stream, continuation) = AsyncStream.makeStream(of: Bridge_V1_ProjectedEvent.OneOf_Kind.self)
    let failure = StreamFailure { continuation.finish() }
    let content: SessionContent?
    do {
      content = try await adapters.adapter(for: row).open(row, limit: limit)
    } catch {
      throw RPCError(code: .unavailable, message: "read_transcript_failed: \(error)")
    }
    let stopContent = content.map { $0.events.relay(into: continuation, failure: failure) }
    let dropPrompts = await approvals.subscribe(terminal: terminal) { continuation.yield($0) }
    continuation.onTermination = { _ in
      Task {
        await dropPrompts()
        stopContent?()
      }
    }
    return ProjectedSubscription(
      list: content?.list ?? Self.emptyList,
      events: CancellableEventStream(stream: stream, failure: failure) { continuation.finish() })
  }

  /// 往上翻页（message-model 07）：问这个终端的适配器。编号对不上（会话已换号、流已关）→ FAILED_PRECONDITION
  /// （`cursor_expired`），手机重开 = 重发整串。
  public func historyProjected(
    terminal: String, before: String, limit: Int
  ) async throws -> Bridge_V1_ProjectedHistoryReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    guard let page = await adapters.adapter(for: row).page(row, before: before, limit: limit) else {
      throw RPCError(code: .failedPrecondition, message: "cursor_expired: 编号不在当前会话里（会话已换号或流已关），请重新打开会话")
    }
    return page
  }

  /// 按引用取图（message-model 08）与取工具调用详情（tool-detail）：问这个终端的适配器，取不到与读不了的错误由它给。
  public func imageProjected(terminal: String, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    return try await adapters.adapter(for: row).image(row, ref: ref)
  }

  public func toolDetailProjected(terminal: String, toolUseId: String) async throws -> Bridge_V1_ProjectedToolDetailReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    return try await adapters.adapter(for: row).toolDetail(row, toolUseId: toolUseId)
  }

  /// 发送前先把这句记成「待落盘的发送」（message-model 05：出「发送中」占位，多设备一致）——记在送进终端之前，
  /// 探头报来的输入不会抢在它前面；没送到终端（含终端不在、不是 agent）就撤回。记不记、怎么记归适配器。
  public func send(terminal: String, text: String) async throws {
    if let (row, adapter) = await dispatch(terminal) {
      await adapter.noteSend(row, text: text, delivered: true)
    }
    do {
      try await forwardToHc(
        terminal: terminal, method: "terminal.send", failPrefix: "hc send",
        params: ["terminal": .string(terminal), "text": .string(text)]
      )
    } catch {
      if let (row, adapter) = await dispatch(terminal) {
        await adapter.noteSend(row, text: text, delivered: false)
      }
      throw error
    }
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

  /// 会话信息（session-info 02）：抽屉打开 / 开着时会话有动静才来。nil = 无此终端；非 agent 抛 notAnAgent。
  public func sessionInfo(terminal: String) async throws -> Bridge_V1_SessionInfoReply? {
    guard let row = await hc.get(terminal) else { return nil }
    guard row.isAgent else { throw ChatSourceError.notAnAgent(terminal) }
    return await adapters.adapter(for: row).sessionInfo(row)
  }

  public func readScreen(terminal: String, lines: Int) async throws -> String {
    // session-card-v2：读屏对非 agent 子终端放开（只要求终端存在）；打开会话仍只对 agent
    guard await hc.get(terminal) != nil else { throw ChatSourceError.noSuchTerminal(terminal) }
    return try await hc.readScreen(terminal: terminal, lines: lines)
  }

  /// 这个终端与它的适配器（不是 agent 的终端也给出，适配器是 ``Unadapted``）；终端不在 → nil。
  private func dispatch(_ terminal: String) async -> (row: HcTerminal, adapter: any AgentAdapter)? {
    guard let row = await hc.get(terminal) else { return nil }
    return (row, adapters.adapter(for: row))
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
}
