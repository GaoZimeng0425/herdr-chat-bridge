import Foundation
import Testing

@testable import HerdrBridgeKit
import HerdrBridgeKitProto

/// bridge 停机不能让 hook / 探头的确认请求悬到 24 小时超时：挂起表要把它们全部放走。
@Suite
struct PendingApprovalsStopTests {

  private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bridge_V1_ProjectedEvent.OneOf_Kind] = []
    func add(_ event: Bridge_V1_ProjectedEvent.OneOf_Kind) {
      lock.lock()
      stored.append(event)
      lock.unlock()
    }
    func all() -> [Bridge_V1_ProjectedEvent.OneOf_Kind] {
      lock.lock()
      defer { lock.unlock() }
      return stored
    }
  }

  @Test func 停机撤掉所有还挂着的卡并放走请求() async {
    let approvals = PendingApprovals(options: .init(timeout: .seconds(60)))
    let box = EventBox()
    let drop = await approvals.subscribe(terminal: "t1") { box.add($0) }
    let prompt = Bridge_V1_ChatPrompt.with {
      $0.requestID = "r1"
      $0.content = .permission(.with { $0.toolName = "Bash"; $0.summary = "cmd" })
    }
    await approvals.hold(prompt, terminal: "t1") { _ in }
    #expect(await approvals.isHeld(requestId: "r1"))

    await approvals.cancelAll()

    #expect(!(await approvals.isHeld(requestId: "r1")))
    let resolved = box.all().compactMap { event -> Bridge_V1_PromptResolved? in
      guard case .resolved(let value) = event else { return nil }
      return value
    }
    #expect(resolved.count == 1)
    #expect(resolved.first?.requestID == "r1")
    #expect(resolved.first?.outcome == .cancelled)
    await drop()
  }

  @Test func 没有挂起时停机是空操作() async {
    let approvals = PendingApprovals()
    await approvals.cancelAll()
    #expect(!(await approvals.isHeld(requestId: "none")))
  }
}
