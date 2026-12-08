import Foundation

/// 终端表：hc 事件流的归约器。纯逻辑，不碰进程与时间（移植 bridge/src/hc/terminalTable.ts）。
/// 关心的类型（技术方案 2.4）：created / finished / removed（列表）
/// 与 status / turn / title / foreground / labels（字段）；其余忽略但推进 seq。
public struct TerminalTable: Sendable, Equatable {
  public private(set) var rows: [String: HcTerminal] = [:]
  /// 插入序（对齐 bun Map 语义：快照/created 的出现顺序，list() 稳定输出）。
  private var order: [String] = []
  public private(set) var lastSeq: Int64 = 0

  public init() {}

  /// events.subscribe 结果与 missed 通知都走这里：整表替换。
  @discardableResult
  public mutating func applySnapshot(seq: Int64, terminals: [HcTerminal]) -> [String] {
    // event 路径有同样的门槛：迟到的 missed 快照不能把整表和 lastSeq 拉回去，
    // 否则它之后的真事件都会被当成旧事件静默丢掉。
    guard seq > lastSeq else { return [] }
    rows = terminals.reduce(into: [:]) { $0[$1.address] = $1 }
    order = []
    for terminal in terminals where rows[terminal.address] != nil {
      if !order.contains(terminal.address) { order.append(terminal.address) }
    }
    lastSeq = seq
    return order
  }

  /// 应用一条 event 通知；返回发生变化的 address（丢弃/忽略时为空）。
  /// `now`：这条事件到达的时刻（epoch 毫秒），只用来补 status_ms。hc 的 status 事件不带 status_ms（快照与 terminal.get
  /// 才有），而它是「状态词最后一次变了的时刻」：词换了就按到达的时刻记（hc 与 bridge 同机同时钟）。没给就不补。
  @discardableResult
  public mutating func applyEvent(_ ev: HcEvent, now: Int64? = nil) -> [String] {
    if ev.seq <= lastSeq { return [] }
    lastSeq = ev.seq
    switch ev.type {
    case "created":
      // data 是完整终端对象；address 缺失时用事件的 terminal 兜底
      if let t = HcTerminal(json: ev.data, fallbackAddress: ev.terminal) {
        if rows[ev.terminal] == nil { order.append(ev.terminal) }
        rows[ev.terminal] = t
        return [ev.terminal]
      }
      return []
    case "removed":
      rows[ev.terminal] = nil
      order.removeAll { $0 == ev.terminal }
      return [ev.terminal]
    default:
      break
    }
    guard var row = rows[ev.terminal] else { return [] }
    switch ev.type {
    case "finished":
      row.exitCode = ev.data["exit_code"]?.int64.map(Int.init)
      row.finishedMs = ev.data["finished_ms"]?.int64
      row.reason = ev.data["reason"]?.string
      row.signal = ev.data["signal"]?.string
      row.state = .finished
      rows[ev.terminal] = row
      return [ev.terminal]
    case "status":
      // hc 以后可能给 status 加字段，按已知形状放宽而不是拒收
      let before = row.status?.state
      if let status = ev.data["status"].flatMap(HcStatus.init(json:)) {
        row.status = status
      }
      // records = 正在并行的事（subagent 与正在跑的命令，键即个数）；没有就是 0。键也留下（opencode 的适配器拿它核对对号）
      row.tools = ev.data["records"]?.object?.count ?? 0
      row.recordIds = ev.data["records"]?.object?.keys.sorted() ?? []
      // 事件自己带了 status_ms 就以它为准；没带、词也没换，就留着原来的
      if let reported = ev.data["status_ms"]?.int64 {
        row.statusMs = reported
      } else if before != row.status?.state, let now {
        row.statusMs = now
      }
      rows[ev.terminal] = row
      return [ev.terminal]
    case "foreground":
      // foreground 事件的 data 是扁平的 {argv, cwd, name, pid}（实测）。
      let fg = HcForeground(json: ev.data)
      row.foreground = merge(row.foreground, fg)
      rows[ev.terminal] = row
      return [ev.terminal]
    case "labels", "turn", "title":
      if let newLabels = ev.data["labels"]?.object?.compactMapValues(\.string) {
        row.labels.merge(newLabels) { _, new in new }
      }
      if let turn = ev.data["turn"]?.int64 { row.turn = Int(turn) }
      if let title = ev.data["title"]?.string { row.title = title }
      rows[ev.terminal] = row
      return [ev.terminal]
    default:
      return []
    }
  }

  public func get(_ address: String) -> HcTerminal? {
    rows[address]
  }

  public func list() -> [HcTerminal] {
    order.compactMap { rows[$0] }
  }

  private func merge(_ old: HcForeground?, _ new: HcForeground) -> HcForeground {
    guard let old else { return new }
    return HcForeground(
      argv: new.argv ?? old.argv,
      cwd: new.cwd ?? old.cwd,
      name: new.name ?? old.name,
      pid: new.pid ?? old.pid
    )
  }
}
