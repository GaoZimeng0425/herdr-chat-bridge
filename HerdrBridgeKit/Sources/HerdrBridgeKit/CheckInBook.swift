import Foundation

/// 靠探头对号的适配器（omp、opencode）共用的对号簿记（GLOSSARY「报到」「没报到」）：终端 → 眼下对上的会话，加这个终端上
/// 开着的会话流。哪一声报到认、认下算「第一次对上 / 换了会话 / 心跳」、开着的流什么时候以「会话换了」结束，规则只有这一份；
/// 换了会话要收拾什么是各家自己的事（omp 的实时状态、挂着的确认卡……），由 ``Admission`` 交给适配器、按先后去做。
struct CheckInBook<Stream: Sendable> {

  /// 一个终端上对上的会话。`sessionId` 空串 = 这个终端现在不在任何一条有编号的会话上（opencode 刚 `/new`、还没发过第一句）。
  struct Bound: Sendable, Equatable {
    var sessionId: String
    var sessionFile: String?
    var pid: Int32?
    /// 「名字@版本」。
    var probe: String?
    var agentVersion: String?
  }

  /// 一声认下的报到：适配器接着要做的事，按先后。
  struct Admission: Sendable {
    enum Change: Sendable, Equatable {
      /// 这个终端第一次对上。
      case first
      /// 换了会话 / 清了上下文 / 在会话树里换了节点。
      case switched
      /// 同一条会话的重复报到（心跳）。
      case again
    }

    let change: Change
    /// 同一条会话换了一个进程在跑：旧进程留下的东西不算了。
    let processChanged: Bool
    /// 换了会话：旧会话的东西不算了（在结束开着的流之前）。
    let sessionChanged: Bool
    /// 要结束的流：第一次对上、换了会话时这个终端上开着的全部。
    let ends: [@Sendable () -> Void]
  }

  /// 挂在终端上的一条流：对上（或换了）会话时调 `end`。`stream` 是适配器自己的东西（对上之后开着的流才有）。
  private struct Held: Sendable {
    let end: @Sendable () -> Void
    let stream: Stream?
    /// 登记序号：`opened(on:)` 按它从新到旧给一元查询选流，不看字典顺序。
    let seq: UInt64
  }

  /// 终端 → 眼下对上的会话。
  private(set) var sessions: [String: Bound] = [:]
  /// 打开时还没对上、挂在终端上等的流。
  private var waiting: [String: [UUID: Held]] = [:]
  /// 对上之后打开的流：等换会话。
  private var opened: [String: [UUID: Held]] = [:]
  /// 已经记过日志的丢弃（终端号或「-」+ 会话号）：同一件事不反复记。
  private var dropped: Set<String> = []
  /// 流的登记序号发号器。
  private var nextStreamSeq: UInt64 = 0

  /// 有簿记的终端（对上了、或者有流挂着）：hc 表变了时要看的就是它们。
  var tracked: Set<String> {
    Set(sessions.keys).union(waiting.keys).union(opened.keys)
  }

  /// 这个终端眼下对上的会话；没对上为 nil。
  subscript(terminal: String) -> Bound? {
    sessions[terminal]
  }

  /// 探头的一报道到，同步的一步：认不认、记下「终端 → 会话」、记日志，并把要结束的流从簿记里摘出来交给调用方去结束。
  /// nil = 认不下（理由已记日志，同一件事只记一次）——入口回 409，探头早点再报。
  /// - `row`：这个终端在 hc 表里的那一行（认不出终端传 nil）。
  /// - `name`：日志里这个 agent 的名字（"omp" / "opencode"）；核对过的版本之外时提的那一句也用它。
  /// - `probeNoun`：这种 agent 的探头叫什么（omp 的「探头」、opencode 的「插件」），只进日志。
  /// - `checkedVersion`：核对过的 agent 版本的前缀；别的大版本不拦、只提一句。
  mutating func admit(
    _ hello: ProbeHello,
    row: HcTerminal?,
    name: String,
    probeNoun: String,
    checkedVersion: String,
    log: (String) -> Void
  ) -> Admission? {
    let key = "\(hello.terminal ?? "-")|\(hello.sessionId)"
    guard let terminal = hello.terminal, !terminal.isEmpty else {
      return reject(key, "\(name): 探头的报到没带终端号，已丢弃（会话 \(hello.sessionId)）", log: log)
    }
    guard let row, row.state == .live else {
      return reject(key, "\(name): 认不出终端 \(terminal)，报到已丢弃（会话 \(hello.sessionId)）", log: log)
    }
    // 同一条终端上另有一个进程在报（被挂起没退的前一个）：hc 给了前台进程号时以前台为准；没给分不出，以最近的为准
    if let known = sessions[terminal], let pid = hello.pid, known.pid != pid,
      let foreground = row.foreground?.pid, foreground != pid
    {
      return reject(
        key,
        "\(name): 终端 \(terminal) 的前台进程是 \(foreground)，报到的进程 \(pid) 不是前台进程，已丢弃（会话 \(hello.sessionId)）",
        log: log)
    }
    dropped.remove(key)
    let bound = Bound(
      sessionId: hello.sessionId, sessionFile: hello.sessionFile, pid: hello.pid, probe: hello.probe,
      agentVersion: hello.agentVersion)
    let previous = sessions.updateValue(bound, forKey: terminal)
    // 核对过的版本之外的不拦：第一次对上、或换了一个没核对过的版本时提一句，心跳不重复
    if let version = hello.agentVersion, !version.hasPrefix(checkedVersion),
      previous?.agentVersion != version
    {
      log("\(name): \(name) \(version) 不在核对过的版本（\(checkedVersion)x）里，按原样接")
    }
    // 在会话树里换节点（omp 的 /tree）：会话号没变，但 omp 现在显示的是另一串对话——同样结束开着的流
    let branched = hello.why == "branch"
    let processChanged = previous.map { old in hello.pid.map { pid in old.pid != pid } ?? false } ?? false
    // 心跳：会话没换、没清上下文、没在会话树里换节点，只更新记下的那一笔
    guard previous?.sessionId != hello.sessionId || hello.clear || branched else {
      return Admission(change: .again, processChanged: processChanged, sessionChanged: false, ends: [])
    }
    let probe = hello.probe.map { "，\(probeNoun) \($0)" } ?? ""
    let agent = hello.agentVersion.map { "，\(name) \($0)" } ?? ""
    switch previous {
    case .none:
      if hello.sessionId.isEmpty {
        log("\(name): 终端 \(terminal) 对上了，现在不在任何一条有编号的会话上\(probe)\(agent)")
      } else {
        log("\(name): 终端 \(terminal) 对上了会话 \(hello.sessionId)\(probe)\(agent)")
      }
    case .some(let old) where old.sessionId == hello.sessionId:
      // 会话号没变的两种：带 clear 是清了上下文，否则是切了分支
      let what = hello.clear ? "清了上下文" : "切换了分支"
      log("\(name): 终端 \(terminal) 的会话\(Self.shown(old.sessionId)) \(what)")
    case .some(let old):
      log(
        "\(name): 终端 \(terminal) 的会话从\(Self.shown(old.sessionId)) 换成了\(Self.shown(hello.sessionId))")
    }
    // 第一次对上、换会话、清上下文、切换分支同一个动作：这个终端上开着的流都结束，手机重开
    var ends: [@Sendable () -> Void] = []
    for held in waiting.removeValue(forKey: terminal)?.values ?? [:].values { ends.append(held.end) }
    for held in opened.removeValue(forKey: terminal)?.values ?? [:].values { ends.append(held.end) }
    return Admission(
      change: previous == nil ? .first : .switched, processChanged: processChanged,
      sessionChanged: previous != nil, ends: ends)
  }

  /// 日志里的会话号：有号的前面空一格，没有的说成「还没有编号的新会话」。
  private static func shown(_ sessionId: String) -> String {
    sessionId.isEmpty ? "（还没有编号的新会话）" : " " + sessionId
  }

  private mutating func reject(_ key: String, _ line: String, log: (String) -> Void) -> Admission? {
    if dropped.insert(key).inserted { log(line) }
    return nil
  }

  // MARK: - 流

  /// 挂一条这个终端上的流。打开时对上了会话的（`bound` = true）等换会话，`stream` 是适配器交给它的东西；没对上的挂着等报到。
  mutating func hold(
    _ terminal: String, id: UUID, bound: Bool, end: @escaping @Sendable () -> Void, stream: Stream? = nil
  ) {
    nextStreamSeq += 1
    let held = Held(end: end, stream: stream, seq: nextStreamSeq)
    if bound {
      opened[terminal, default: [:]][id] = held
    } else {
      waiting[terminal, default: [:]][id] = held
    }
  }

  /// 一条流自己关了（手机退出了这条会话、或断开）：从挂着的那里摘掉。
  mutating func release(_ terminal: String, id: UUID) {
    waiting[terminal]?[id] = nil
    if waiting[terminal]?.isEmpty == true { waiting[terminal] = nil }
    opened[terminal]?[id] = nil
    if opened[terminal]?.isEmpty == true { opened[terminal] = nil }
  }

  /// 这个终端上对上之后开着的流，最近打开的排前面：一元查询（翻页）选第一个答得上的，
  /// 不能让字典顺序决定拿哪台设备的投影。
  func opened(on terminal: String) -> [Stream] {
    guard let held = opened[terminal] else { return [] }
    return held.values.sorted { $0.seq > $1.seq }.compactMap(\.stream)
  }

  /// 终端没了：忘掉它对上的会话与挂着的流，交出对上之后开着的流（调用方先给它们一个交代）。
  @discardableResult
  mutating func forget(_ terminal: String) -> [Stream] {
    sessions[terminal] = nil
    waiting[terminal] = nil
    let streams = opened(on: terminal)
    opened[terminal] = nil
    return streams
  }
}
