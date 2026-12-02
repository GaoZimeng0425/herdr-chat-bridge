import Foundation
import HerdrBridgeKitProto

/// 一条 OpenProjected 流手上的那份整投影（message-model 03 / 04）：打开时整读文件得到，跟着流留在内存直到流关掉；
/// 之后 Mods 原样转发的行与流式片段 / 工具 / 心跳 / 轮结束逐条 apply 上去，历史变化（末尾加一条 / 按编号改一条）
/// 与进行中区域变化（接字 / 整段重设）排进这条流。
///
/// 订阅先于读文件登记（读的那一两秒里到的事件不丢）：订阅那一拍收到实时会话台手上的最近行与进行中快照作为种子，
/// 读文件期间新到的事件攒在 `pending` 里；`start` 时依次接上最近行 → 进行中快照 → 读期间攒下的事件，算进首条整串
/// （重叠的行投影层按 uuid 只认一次）。事件由实时会话台在它的 actor 上同步交进来，这里用锁而不是 actor，保证次序。
final class ProjectedFeed: @unchecked Sendable {

  private let lock = NSLock()
  private let continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation
  /// nil = 文件还没读完（种子与事件先攒着）
  private var projection: TranscriptProjection?
  private var seedRows: [ModsRow] = []
  private var seedLive: ProjectedLiveArea?
  private var pending: [ProjectedInput] = []

  init(continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation) {
    self.continuation = continuation
  }

  /// 订阅那一拍由实时会话台同步交入的种子：还没写进文件的最近行 + 此刻进行中区域快照。
  func seed(recentRows: [ModsRow], live: ProjectedLiveArea) {
    lock.lock()
    defer { lock.unlock() }
    seedRows = recentRows
    seedLive = live
  }

  /// 文件读完：依次接上最近行、订阅时的进行中快照、读文件期间攒下的事件，交出首条整串（含进行中全文与光标）。
  func start(with read: TranscriptProjection, limit: Int) -> Bridge_V1_ProjectedList {
    lock.lock()
    defer { lock.unlock() }
    var projection = read
    for row in seedRows { projection.apply(mods: row) }
    seedRows = []
    if let seedLive {
      projection.seedLive(seedLive)
      self.seedLive = nil
    }
    for input in pending { projection.apply(input) }
    pending = []
    _ = projection.takeChanges()
    projection.syncReportedLive()
    self.projection = projection
    return projectedList(projection.entries, limit: limit, live: projection.liveSnapshot)
  }

  /// 实时会话台转交的一条输入（行 / 流式片段 / 工具 / 心跳 / 轮结束 / 终端结束）。
  func receive(_ input: ProjectedInput) {
    lock.lock()
    defer { lock.unlock() }
    guard var projection else {
      pending.append(input)
      return
    }
    projection.apply(input)
    let changes = projection.takeChanges()
    let liveChange = projection.takeLiveChange()
    self.projection = projection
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
