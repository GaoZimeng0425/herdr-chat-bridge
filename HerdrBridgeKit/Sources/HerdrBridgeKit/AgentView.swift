import Foundation
import HerdrBridgeKitProto

/// hc 终端 → 协议 Agent 视图（移植 bridge/src/ws/agentView.ts；技术方案 §3：
/// 列表过滤由调用方定，这里只做字段映射）。
/// tail：调用方（HcAgentSource）从该终端的 agent 适配器拿到后传入（Claude：deriveTranscriptTail）。
/// tools：角标数，同由适配器给；nil = 取 hc 的记录条数（Claude 上报给 hc 的就是它）。
public func toAgent(
  _ t: HcTerminal,
  hasTranscript: Bool,
  tail: TranscriptTail = TranscriptTail(),
  branch: String = "",
  tools: Int32? = nil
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
    $0.contextUsedTokens = tail.contextUsedTokens
    $0.contextWindowTokens = tail.contextWindowTokens
    $0.isAgent = t.isAgent
    $0.branch = branch
    $0.where = labels["where"] ?? ""
    $0.space = labels["herdr.space"] ?? ""
    $0.cwd = t.sessionCwd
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
  /// 会话所在目录：hc 终端 cwd，缺省取前台程序的 cwd；都没有为空串。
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

/// 从 hc 终端表聚合空间列表（移植 spaceView.ts）：where 前缀为名，live 终端全部计数
/// （含普通终端）；agent 数与最热状态只看 `isAgent`（与 Agent 列表同一口径）。
/// 顺序 = 首次出现的顺序（对齐 bun Map 语义）。
public func toSpaces(_ terminals: [HcTerminal]) -> [Bridge_V1_Space] {
  let hotOrder: [HcAgentState] = [.blocked, .working, .idle, .done, .error]
  func rank(_ state: HcAgentState) -> Int {
    hotOrder.firstIndex(of: state) ?? 99
  }

  var order: [String] = []
  var byName: [String: (terminals: Int32, agents: Int32, states: [HcAgentState])] = [:]
  for t in terminals where t.state == .live {
    let prefix = (t.labels["where"] ?? "").components(separatedBy: " /").first ?? ""
    let name = prefix.isEmpty ? "—" : prefix
    if byName[name] == nil { order.append(name) }
    var entry = byName[name] ?? (terminals: 0, agents: 0, states: [])
    entry.terminals += 1
    if t.isAgent, let status = t.status {
      entry.agents += 1
      entry.states.append(status.state)
    }
    byName[name] = entry
  }
  return order.map { name in
    let entry = byName[name]!
    // reduce 语义：rank 相等保留先出现的
    let hottest = entry.states.reduce(nil as HcAgentState?) { acc, s in
      guard let acc else { return s }
      return rank(acc) <= rank(s) ? acc : s
    }
    return .with {
      $0.name = name
      $0.terminals = entry.terminals
      $0.agents = entry.agents
      $0.hottest = mapAgentState(hottest)  // 无 agent → UNSPECIFIED（WS 的 null）
    }
  }
}
