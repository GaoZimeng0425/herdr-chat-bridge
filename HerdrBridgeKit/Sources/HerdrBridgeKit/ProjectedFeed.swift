import Foundation
import HerdrBridgeKitProto

/// 一条 OpenProjected 流手上的那份整投影（message-model 03 / 04）：打开时整读文件得到，跟着流留在内存直到流关掉；
/// 之后实时会话台转交的中立事件（落盘的行、流式片段、工具开始、一轮结束…）逐条 apply 上去，历史变化（末尾加一条 / 按编号改一条）
/// 与进行中区域变化（接字 / 整段重设）排进这条流。
///
/// 订阅先于读文件登记（读的那一两秒里到的事件不丢）：订阅那一拍收到实时会话台手上的最近行与进行中快照作为种子，
/// 读文件期间新到的事件攒在 `pending` 里；`start` 时依次接上最近行 → 进行中快照 → 读期间攒下的事件，算进首条整串
/// （重叠的行投影层按 uuid 只认一次）。事件由实时会话台在它的 actor 上同步交进来，这里用锁而不是 actor，保证次序。
///
/// 手动压缩（message-model 06）：投影层接到 `/compact` 那一行时要会话文件尾部（`tailWanted`）——这里去补读
/// （`CompactionTailReader`），补读期间到的输入同样攒在 `pending`，补读的行接上之后再依次接。
final class ProjectedFeed: @unchecked Sendable {

  private let lock = NSLock()
  private let continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation
  /// nil = 文件还没读完（种子与事件先攒着）
  private var projection: TranscriptProjection?
  /// 订阅那一拍交入的种子：还没写进文件的最近落盘的行。
  private var seeds: [NeutralEvent] = []
  private var seedLive: ProjectedLiveArea?
  private var pending: [NeutralEvent] = []
  /// 手动压缩后补读会话文件尾部（message-model 06）；没有会话文件时为 nil。
  private var tail: CompactionTailReader?
  /// 按引用取行（message-model 08 取图、tool-detail 取工具调用详情）：打开时读的那份会话文件与可按引用取的行的位置；
  /// 文件还没读完 / 没有会话文件为 nil。
  private var file: ProjectedFileSource?
  /// 正在补读：这期间到的输入先攒着，补读的行接上之后再按到达先后接（与文件先后一致）。
  private var catchingUp = false

  init(continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation) {
    self.continuation = continuation
  }

  /// 订阅那一拍交入的种子：还没写进文件的最近落盘的行 + 此刻进行中区域快照。
  func seed(recent: [NeutralEvent], live: ProjectedLiveArea) {
    lock.lock()
    defer { lock.unlock() }
    seeds = recent
    seedLive = live
  }

  /// 文件读完：依次接上最近行、订阅时的进行中快照、读文件期间攒下的事件，交出首条整串（含进行中全文与光标）。
  func start(
    with read: TranscriptProjection, limit: Int, tail: CompactionTailReader? = nil, file: ProjectedFileSource? = nil
  ) -> Bridge_V1_ProjectedList {
    lock.lock()
    defer { lock.unlock() }
    self.tail = tail
    self.file = file
    var projection = read
    var rest = feed(&projection, seeds)
    seeds = []
    if let seedLive {
      projection.seedLive(seedLive)
      self.seedLive = nil
    }
    rest += pending
    if !catchingUp { rest = feed(&projection, rest) }
    _ = projection.takeChanges()
    projection.syncReportedLive()
    self.projection = projection
    pending = rest
    return projectedList(projection.entries, limit: limit, live: projection.liveSnapshot)
  }

  /// 实时会话台（或 omp 适配器）转交的一批中立事件：全部接上之后只发布一次——流是按上报发布的，一份上报只发一次，
  /// 攒着几条一起来的那份不会在流上多出中间态。
  func receive(_ events: [NeutralEvent]) {
    guard !events.isEmpty else { return }
    lock.lock()
    defer { lock.unlock() }
    guard var projection, !catchingUp else {
      pending.append(contentsOf: events)
      return
    }
    pending = feed(&projection, events)
    publish(&projection)
    self.projection = projection
  }

  func receive(_ event: NeutralEvent) {
    receive([event])
  }

  /// 往上翻页（message-model 07）：从这条流常驻的整投影里取编号 `id` 之前的至多 `limit` 条；文件还没读完或编号不在
  /// 整串里 → nil。
  func page(before id: String, limit: Int) -> Bridge_V1_ProjectedHistoryReply? {
    lock.lock()
    defer { lock.unlock() }
    return projection.flatMap { projectedPage($0.entries, before: id, limit: limit) }
  }

  /// 按引用取行（message-model 08 取图、tool-detail 取详情）：这条流打开时读的那份会话文件；文件还没读完或没有会话文件 → nil。
  func fileSource() -> ProjectedFileSource? {
    lock.lock()
    defer { lock.unlock() }
    return file
  }

  /// 一次调用的两行编号（tool-detail）：这条流常驻的整投影里有这个调用号 → 它的调用那一行、结果那一行；
  /// 文件还没读完或整串里没有这个调用号 → nil。
  func toolRow(_ id: String) -> ToolRowRef? {
    lock.lock()
    defer { lock.unlock() }
    return projection?.toolRows[id]
  }

  /// 依次接上；接到一条要补读文件尾部的（手动压缩）就停下、开始补读，交回还没接的那些。
  private func feed(_ projection: inout TranscriptProjection, _ events: [NeutralEvent]) -> [NeutralEvent] {
    for (index, event) in events.enumerated() {
      projection.apply(event)
      if let wanted = projection.tailWanted {
        catchUp(through: wanted)
        return Array(events[(index + 1)...])
      }
    }
    return []
  }

  private func catchUp(through uuid: String) {
    catchingUp = true
    let tail = self.tail
    Task { [weak self] in
      let rows = await tail?.rows(through: uuid)
      self?.tailArrived(rows)
    }
  }

  /// 补读完成（或等不到）：接上尾部的行，再接攒着的输入。
  private func tailArrived(_ rows: [NeutralRow]?) {
    lock.lock()
    defer { lock.unlock() }
    guard var projection else { return }
    projection.applyTail(rows)
    catchingUp = false
    let held = pending
    pending = feed(&projection, held)
    publish(&projection)
    self.projection = projection
  }

  /// 把上次以来的变化排进这条流。
  private func publish(_ projection: inout TranscriptProjection) {
    let changes = projection.takeChanges()
    let liveChange = projection.takeLiveChange()
    for entry in changes.updated { continuation.yield(.updated(toProto(entry))) }
    for entry in changes.appended { continuation.yield(.appended(toProto(entry))) }
    switch liveChange {
    case .none:
      break
    case .delta(let id, let text):
      continuation.yield(.liveDelta(.with { $0.id = id; $0.text = text }))
    case .reset(let state):
      continuation.yield(.liveReset(toProto(state)))
    }
  }
}
