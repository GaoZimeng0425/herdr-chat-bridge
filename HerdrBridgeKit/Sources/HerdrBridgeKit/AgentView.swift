import Foundation
import HerdrBridgeKitProto

/// hc 终端 → 协议 Agent 视图（移植 bridge/src/ws/agentView.ts；技术方案 §3：
/// 列表过滤由调用方定，这里只做字段映射）。
/// tail：调用方（HcAgentSource）从该终端的 agent 适配器拿到后传入（Claude：deriveTranscriptTail）。
/// tools：角标数，同由适配器给；nil = 取 hc 的记录条数（Claude 上报给 hc 的就是它）。
/// cwd：会话实际所在的目录，由适配器给；nil = 用终端登记的目录。
public func toAgent(
  _ t: HcTerminal,
  hasTranscript: Bool,
  tail: TranscriptTail = TranscriptTail(),
  tools: Int32? = nil,
  cwd: String? = nil
) -> Bridge_V1_Agent {
  let labels = t.labels
  // 非 agent 子会话名字：hc 终端名 → 终端标题 → 前台程序名（session-card-v2）
  let displayTitle: String =
    if t.isAgent {
      t.title ?? ""
    } else {
      [t.name, t.title, t.foreground?.name].compactMap { $0 }.first { !$0.isEmpty } ?? ""
    }
  return .with {
    $0.terminal = t.address
    $0.title = displayTitle
    $0.parent = t.parent
    $0.model = tail.model
    $0.effort = tail.effort
    $0.effortReportedAt = tail.effortReportedAt
    $0.contextUsedTokens = tail.contextUsedTokens
    $0.contextWindowTokens = tail.contextWindowTokens
    $0.isAgent = t.isAgent
    $0.where = labels["where"] ?? ""
    $0.space = labels["herdr.space"] ?? ""
    $0.cwd = cwd ?? t.sessionCwd
    $0.app = agentKind(of: t)
    $0.state = t.isAgent ? mapAgentState(t.status?.state) : .unspecified
    $0.stateSince = tail.stateSince
    $0.turn = Int32(t.turn)
    $0.withTranscript = hasTranscript
    $0.pinned = labels["herdr.pinned"] == "1"
    $0.tools = tools ?? Int32(t.tools ?? 0)
    $0.seen = labels["herdr.seen"].flatMap { Int32($0) } ?? 0
  }
}

/// 这个终端的 agent 种类：hc `status.app`（协议 `Agent.app` 就是它）。适配器按它选取，手机按它选图标与显示名。
public func agentKind(of t: HcTerminal) -> String {
  t.status?.app ?? (t.foreground?.name == "claude" ? "claude-code" : (t.foreground?.name ?? ""))
}

extension HcTerminal {
  /// 终端登记的目录：hc 终端 cwd，缺省取前台程序的 cwd；都没有为空串。会话实际所在的目录先问适配器（`CardFacts.cwd`）。
  var sessionCwd: String { cwd ?? foreground?.cwd ?? "" }
}

/// hc 状态 → 协议枚举；未知值归 UNSPECIFIED（hc 加新状态不炸客户端）。
func mapAgentState(_ state: HcAgentState?) -> Bridge_V1_AgentState {
  switch state {
  case .idle: .idle
  case .working: .working
  case .done: .done
  case .blocked: .blocked
  case .error: .error
  case .unknown, nil: .unspecified
  }
}

/// 从 hc 终端表聚合空间列表：new-space-and-session 01 起按 `herdr.space` 标签聚合（重名的空间分开；
/// where 还没到的终端也归进自己的空间），名字仍取组内第一个非空的 where 前缀；没有该标签的终端沿用
/// 旧口径（按 where 前缀归组、id 为空串）。目录 = 组内第一条终端的 cwd。live 终端全部计数（含普通终端）；
/// agent 数与最热状态只看 `isAgent`（与 Agent 列表同一口径）。顺序 = 各组首次出现的顺序。
public func toSpaces(_ terminals: [HcTerminal]) -> [Bridge_V1_Space] {
  let hotOrder: [HcAgentState] = [.blocked, .working, .idle, .done, .error]
  func rank(_ state: HcAgentState) -> Int {
    hotOrder.firstIndex(of: state) ?? 99
  }

  struct Group {
    var id: String = ""
    var name: String?  // 组内第一个非空的 where 前缀；nil = 还没有
    var folder = ""
    var terminals: Int32 = 0
    var agents: Int32 = 0
    var states: [HcAgentState] = []
  }

  var order: [String] = []
  var groups: [String: Group] = [:]
  for t in terminals where t.state == .live {
    let spaceId = t.labels["herdr.space"] ?? ""
    let prefix = (t.labels["where"] ?? "").components(separatedBy: " /").first ?? ""
    // 空间标签优先；没有的沿用旧口径按 where 前缀归组（id 为空）。前缀区分两类，避免 id 撞上 where 前缀
    let key = spaceId.isEmpty ? "where:\(prefix)" : "space:\(spaceId)"
    if groups[key] == nil {
      order.append(key)
      groups[key] = Group(id: spaceId)
    }
    var group = groups[key]!
    if group.name == nil, !prefix.isEmpty { group.name = prefix }
    if group.terminals == 0 { group.folder = t.sessionCwd }
    group.terminals += 1
    if t.isAgent, let status = t.status {
      group.agents += 1
      group.states.append(status.state)
    }
    groups[key] = group
  }
  return order.map { key in
    let group = groups[key]!
    // reduce 语义：rank 相等保留先出现的
    let hottest = group.states.reduce(nil as HcAgentState?) { acc, s in
      guard let acc else { return s }
      return rank(acc) <= rank(s) ? acc : s
    }
    return .with {
      $0.id = group.id
      $0.name = group.name ?? "—"
      $0.folder = group.folder
      $0.terminals = group.terminals
      $0.agents = group.agents
      $0.hottest = mapAgentState(hottest)  // 无 agent → UNSPECIFIED（WS 的 null）
    }
  }
}
