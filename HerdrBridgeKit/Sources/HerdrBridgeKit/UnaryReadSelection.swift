import Foundation

/// 一元查询（HistoryProjected / ImageProjected / ToolDetailProjected）从哪条流取数的选择规则。
///
/// 不能再按字典顺序取「第一个答得上的流」：同一终端可能有手机、Pad 各一条 OpenProjected 流，
/// 甚至旧会话的流还没收干净。选择规则只有这一份：先看这个终端当前对上的会话，会话内取最近打开的那条流；
/// 还没对上会话时取最近打开的会话里的流。序号由登记处给，字典顺序不参与决定。
enum UnaryReadSelection {

  /// 一条候选流：`seq` 越大越新（登记处按到达顺序发号）。
  struct Candidate<Subscriber: Sendable>: Sendable {
    let seq: UInt64
    let subscriber: Subscriber
  }

  /// 一份会话的候选集合。
  struct Session<Subscriber: Sendable>: Sendable {
    let sessionId: String
    let subscribers: [Candidate<Subscriber>]
  }

  /// 按规则问各条流，取第一个答得上的答案；没有开着的流或都答不上 → nil。
  static func answer<Subscriber: Sendable, Answer>(
    currentSession: String?,
    sessions: [Session<Subscriber>],
    ask: (Subscriber) -> Answer?
  ) -> Answer? {
    let withSubscribers = sessions.filter { !$0.subscribers.isEmpty }
    guard !withSubscribers.isEmpty else { return nil }

    let preferred: [Session<Subscriber>]
    if let currentSession, let current = withSubscribers.first(where: { $0.sessionId == currentSession }) {
      preferred = [current]
    } else {
      // 还没对上会话（或那条会话没有流）：按会话内最大序号排，最近打开的会话优先。
      preferred = withSubscribers.sorted {
        ($0.subscribers.map(\.seq).max() ?? 0) > ($1.subscribers.map(\.seq).max() ?? 0)
      }
    }

    for session in preferred {
      for candidate in session.subscribers.sorted(by: { $0.seq > $1.seq }) {
        if let hit = ask(candidate.subscriber) { return hit }
      }
    }
    return nil
  }
}
