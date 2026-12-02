import Foundation
import HerdrBridgeKitProto

/// 一条 OpenProjected 流手上的那份整投影（message-model 03）：打开时整读文件得到，跟着流留在内存直到流关掉；
/// 之后 Mods 原样转发的行逐条 apply 上去，整串的变化（末尾加一条 / 按编号改一条）排进这条流。
///
/// 行在读文件之前就开始收（先登记订阅、后读文件，读的那一两秒里到的行不丢）：读完之前到的先攒着，
/// `start` 时接在文件后面一并算进首条整串；重叠的行投影层按 uuid 只认一次。行是实时会话台在它的 actor 上
/// 同步交进来的，这里用锁而不是 actor——交给 actor 要另起任务，先后次序就保不住了。
final class ProjectedFeed: @unchecked Sendable {

  private let lock = NSLock()
  private let continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation
  /// nil = 文件还没读完（行先攒在 pending 里）
  private var projection: TranscriptProjection?
  private var pending: [ModsRow] = []

  init(continuation: AsyncStream<Bridge_V1_ProjectedEvent.OneOf_Kind>.Continuation) {
    self.continuation = continuation
  }

  /// 文件读完：接上攒着的行，交出首条整串（取最后 limit 条）。之后到的行才发变化。
  func start(with read: TranscriptProjection, limit: Int) -> Bridge_V1_ProjectedList {
    lock.lock()
    defer { lock.unlock() }
    var projection = read
    for row in pending { projection.apply(mods: row) }
    pending = []
    _ = projection.takeChanges()
    self.projection = projection
    return projectedList(projection.entries, limit: limit)
  }

  /// Mods 原样转发的一行。
  func receive(_ row: ModsRow) {
    lock.lock()
    defer { lock.unlock() }
    guard var projection else {
      pending.append(row)
      return
    }
    projection.apply(mods: row)
    let changes = projection.takeChanges()
    self.projection = projection
    for entry in changes.updated { continuation.yield(.updated(toProto(entry))) }
    for entry in changes.appended { continuation.yield(.appended(toProto(entry))) }
  }
}
