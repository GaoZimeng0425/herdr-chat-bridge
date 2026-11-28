import Foundation
import HerdrBridgeKitProto

/// hc 终端 → 协议 Agent 视图（移植 bridge/src/ws/agentView.ts；技术方案 §3：
/// status 为 null 的终端不进聊天列表，由调用方过滤；这里只做字段映射）。
/// stateSince / model：调用方（HcAgentSource）一次读会话 jsonl 末尾推导后传入（deriveTranscriptTail）。
public func toAgent(
  _ t: HcTerminal, hasTranscript: Bool, stateSince: Int64, model: String = ""
) -> Bridge_V1_Agent {
  let labels = t.labels
  return .with {
    $0.terminal = t.address
    $0.title = t.title ?? ""
    $0.parent = t.parent
    $0.model = model
    $0.where = labels["where"] ?? ""
    $0.space = labels["herdr.space"] ?? ""
    $0.cwd = t.cwd ?? t.foreground?.cwd ?? ""
    $0.app = t.status?.app ?? (t.foreground?.name == "claude" ? "claude-code" : (t.foreground?.name ?? ""))
    $0.state = mapAgentState(t.status?.state)
    $0.stateSince = stateSince
    $0.turn = Int32(t.turn)
    $0.withTranscript = hasTranscript
    $0.pinned = labels["herdr.pinned"] == "1"
    $0.helpers = Int32(t.helpers ?? 0)
    $0.seen = labels["herdr.seen"].flatMap { Int32($0) } ?? 0
    // index 空 = 未分类（WS 的 null → proto 的缺省）
    if let index = labels["index"], !index.isEmpty {
      $0.index = index
    } else {
      $0.clearIndex()
    }
  }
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
