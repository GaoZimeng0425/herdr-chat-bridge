import Foundation

/// Inbox 分组（IA 线稿 ② 拍板）：分组序 = 需要你（唯一要人出手的态）→ 置顶 →
/// 回复中 → 空闲 → 完成；组内按 stateSince 倒序（最近活跃在前）。
/// error 归「空闲」组（终端在、可尝试对话）；无状态（nil）的 agent 也归空闲。
public enum InboxGroup: String, CaseIterable, Sendable {
  case needsYou = "需要你"
  case pinned = "置顶"
  case working = "回复中"
  case idle = "空闲"
  case done = "完成"

  /// IA ②：完成组默认折叠（「显示已完成的 N 个 ▾」）。
  public var collapsedByDefault: Bool { self == .done }
}

public enum InboxGrouping: Sendable {
  /// 分组排序键：小值在前。blocked 最前（唯一需要人出手的态）。
  public static func rank(of state: AgentState?) -> Int {
    switch state {
    case .blocked: 0
    case .working: 1
    case .idle, .error, nil: 2
    case .done: 3
    }
  }

  /// 置顶优先于状态：只有非 blocked 的 pinned 才进「置顶」组
  /// （blocked 本身就是比置顶更强的「需要你」信号）。
  public static func group(of agent: Agent) -> InboxGroup {
    if agent.pinned, agent.state != .blocked { return .pinned }
    switch agent.state {
    case .blocked: return .needsYou
    case .working: return .working
    case .done: return .done
    case .idle, .error, nil: return .idle
    }
  }


  /// 全量分组（空组不返回；组内 stateSince 倒序、同值按 terminal 稳定排序）。
  /// 不嵌套的客户端（iOS）一律跳过 isAgent == false 的非 agent 子终端。
  public static func groups(agents: [Agent]) -> [(group: InboxGroup, agents: [Agent])] {
    let buckets: [InboxGroup: [Agent]] = {
      var b: [InboxGroup: [Agent]] = [:]
      for a in agents where a.isAgent { b[group(of: a), default: []].append(a) }
      return b
    }()
    return InboxGroup.allCases.compactMap { g in
      guard let list = buckets[g], !list.isEmpty else { return nil }
      let sorted = list.sorted {
        if $0.stateSince != $1.stateSince { return $0.stateSince > $1.stateSince }
        return $0.terminal < $1.terminal
      }
      return (g, sorted)
    }
  }
}
