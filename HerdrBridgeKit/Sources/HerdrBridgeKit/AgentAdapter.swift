import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 一种 agent 在 bridge 里的适配器（GLOSSARY「适配器」里 bridge 这一侧的一半；agent-adapters spec「适配器的形状」）。
/// 按 hc 状态里的 agent 种类选取（``AdapterRegistry``），负责这个终端上**会话内容**的几件事：对号、历史、实时、
/// 角标、适配器状态。不属于它、各 agent 共用的：发话、打断、读屏（都走 hc），确认卡的挂起与作答（挂起审批表），
/// 未读，会话状态的分组——都在 ``HcChatSource`` / ``HcAgentSource``。
public protocol AgentAdapter: Sendable {
  /// 适配的 agent 种类：hc `status.app` 的原值（如 "claude-code"）。
  var kind: String { get }

  /// 打开这个终端上的会话：算出首条整串，并订上之后的内容事件（整串之外的那几种操作）。读不下去就抛
  /// （调用方按 `read_transcript_failed` 回）。nil = 这个终端上没有内容可开，只有 ``Unadapted`` 这么回
  /// （调用方给缺省状态的空整串）；登记了的适配器哪怕一时交不出内容（没报到 / 不可用），也要回一份带自己状态的
  /// 空整串——手机靠这个字决定提示什么。确认卡事件由调用方另行并进这条会话流，适配器不用管。
  func open(_ terminal: HcTerminal, limit: Int) async throws -> SessionContent?

  /// Agent 卡片上由这种 agent 给的那几项。
  func cardFacts(for terminal: HcTerminal) async -> CardFacts

  /// 往上翻页（message-model 07）：这个终端上开着的会话里、编号 `before` 之前的至多 `limit` 条。nil = 没有可翻的
  /// （没有开着的会话，或这种 agent 不提供），调用方按游标失效回。
  func page(_ terminal: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply?

  /// 按引用取图（message-model 08）与取工具调用详情（tool-detail）：取不到抛 FAILED_PRECONDITION，文件读不了抛 UNAVAILABLE。
  func image(_ terminal: HcTerminal, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply?
  func toolDetail(_ terminal: HcTerminal, toolUseId: String) async throws -> Bridge_V1_ProjectedToolDetailReply?

  /// 会话信息（session-info 02）：这种 agent 的会话里算得出的几项；算不出回全空。
  func sessionInfo(_ terminal: HcTerminal) async -> Bridge_V1_SessionInfoReply?

  /// 手机发了一句、还没落盘（message-model 05）：适配器据此出「发送中」占位；没送到终端（`delivered` = false）时撤回。
  func noteSend(_ terminal: HcTerminal, text: String, delivered: Bool) async
}

extension AgentAdapter {
  public func page(_ terminal: HcTerminal, before: String, limit: Int) async -> Bridge_V1_ProjectedHistoryReply? {
    nil
  }

  public func image(_ terminal: HcTerminal, ref: Bridge_V1_ImageRef) async throws -> Bridge_V1_ProjectedImageReply? {
    throw noOpenSessionImage()
  }

  public func toolDetail(_ terminal: HcTerminal, toolUseId: String) async throws
    -> Bridge_V1_ProjectedToolDetailReply?
  {
    throw noOpenSessionToolDetail()
  }

  public func sessionInfo(_ terminal: HcTerminal) async -> Bridge_V1_SessionInfoReply? {
    Bridge_V1_SessionInfoReply()
  }

  public func noteSend(_ terminal: HcTerminal, text: String, delivered: Bool) async {}
}

/// 按引用取图 / 取工具调用详情在这个终端上没有开着的会话时的错：协议的缺省实现（这种 agent 不提供）与
/// Claude 适配器（没有开着的流）共用同一句。
func noOpenSessionImage() -> RPCError {
  RPCError(
    code: .failedPrecondition,
    message: "image_unavailable: 这个终端上没有开着的会话（会话已换号或流已关），请重新打开会话")
}

func noOpenSessionToolDetail() -> RPCError {
  RPCError(
    code: .failedPrecondition,
    message: "tool_unavailable: 这个终端上没有开着的会话（会话已换号或流已关），请重新打开会话")
}

/// 适配器打开的一条会话内容：首条整串，加之后的内容事件流。适配器那边出了事（如终端换了会话）就以那个错误结束这条流。
public struct SessionContent: Sendable {
  public let list: Bridge_V1_ProjectedList
  public let events: CancellableEventStream<Bridge_V1_ProjectedEvent.OneOf_Kind>

  public init(
    list: Bridge_V1_ProjectedList,
    events: CancellableEventStream<Bridge_V1_ProjectedEvent.OneOf_Kind>
  ) {
    self.list = list
    self.events = events
  }
}

/// Agent 卡片上由适配器给的那几项（GLOSSARY「tools」与计时）。模型 / effort / 上下文用量目前只有 Claude 给得出。
public struct CardFacts: Sendable, Equatable {
  /// 有没有可打开的会话记录。
  public var hasTranscript: Bool
  public var tail: TranscriptTail
  /// 角标数：正在跑的命令与子代理。
  public var tools: Int32
  /// 会话实际所在的目录；nil = 适配器不知道，用终端登记的目录。
  public var cwd: String?

  public init(
    hasTranscript: Bool = false, tail: TranscriptTail = TranscriptTail(), tools: Int32 = 0, cwd: String? = nil
  ) {
    self.hasTranscript = hasTranscript
    self.tail = tail
    self.tools = tools
    self.cwd = cwd
  }
}

/// 没有适配器的情形：认不出的 agent 种类，或不是 agent 的终端。会话页是空白页，发话与打断照常（不走适配器）；
/// 卡片上不挂角标，计时取 hc 终端记录的状态时刻（agent-adapters 01）。
public final class Unadapted: AgentAdapter {
  public static let shared = Unadapted()

  public var kind: String { "" }

  public func open(_ terminal: HcTerminal, limit: Int) async throws -> SessionContent? { nil }

  public func cardFacts(for terminal: HcTerminal) async -> CardFacts {
    CardFacts(tail: TranscriptTail(stateSince: terminal.statusMs ?? 0))
  }
}

/// 适配器登记处：按终端的 agent 种类找适配器。
public struct AdapterRegistry: Sendable {
  private let byKind: [String: any AgentAdapter]

  /// 同一种类登记了几个，后登记的算。
  public init(_ adapters: [any AgentAdapter]) {
    byKind = Dictionary(adapters.map { ($0.kind, $0) }, uniquingKeysWith: { _, last in last })
  }

  /// 只登记了 Claude 的登记处——两个真实现（``HcChatSource`` / ``HcAgentSource``）没拿到登记处时的缺省。
  public static func claudeOnly(
    hc: HcClient,
    options: TranscriptOptions = TranscriptOptions(),
    live: LiveSessions? = nil,
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false }
  ) -> AdapterRegistry {
    AdapterRegistry([ClaudeAdapter(hc: hc, options: options, live: live, hasTranscript: hasTranscript)])
  }

  /// 这个终端的适配器：按它的 agent 种类找。没登记的种类、不是 agent 的终端 → ``Unadapted``。
  public func adapter(for terminal: HcTerminal) -> any AgentAdapter {
    guard terminal.isAgent else { return Unadapted.shared }
    return byKind[agentKind(of: terminal)] ?? Unadapted.shared
  }
}
