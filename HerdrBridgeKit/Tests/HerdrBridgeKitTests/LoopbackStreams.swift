import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto

/// 回环用例里开着的一条 OpenProjected 流，两头的小零件（omp、opencode 各自的 world 共用：agent-adapters 05、10）。

/// 开着的流的后台任务：用例收尾时先把它们停掉（不然关客户端要等这些流的调用超时，每条 15 秒）。
final class StreamBag: @unchecked Sendable {
  private let lock = NSLock()
  private var tasks: [Task<Void, Never>] = []

  func add(_ task: Task<Void, Never>) {
    lock.lock()
    tasks.append(task)
    lock.unlock()
  }

  func stopAll() {
    lock.lock()
    let all = tasks
    tasks = []
    lock.unlock()
    for task in all { task.cancel() }
  }
}

/// 一条开着的 OpenProjected 流看到的东西：首条整串、事件数、怎么结束的。
actor Seen {
  private(set) var list: Bridge_V1_ProjectedList?
  private(set) var events = 0
  /// 这条流怎么结束的：nil = 还开着。
  private(set) var end: String?

  func note(_ event: Bridge_V1_ProjectedEvent) {
    events += 1
    if case .list(let list) = event.kind { self.list = list }
  }

  func finish(_ how: String) { end = how }

  func finish(_ error: Error) {
    if let rpc = error as? RPCError { end = "error \(rpc.code) \(rpc.message)" } else { end = "error \(error)" }
  }

  var isOpen: Bool { end == nil }
  var adapterState: Bridge_V1_AdapterState? { list?.adapterState }
  var entryCount: Int { list?.entries.count ?? -1 }
  var more: Bool { list?.more ?? true }
}
