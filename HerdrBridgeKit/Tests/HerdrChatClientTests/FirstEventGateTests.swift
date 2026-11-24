import Foundation
import Testing
@testable import HerdrChatClient

/// 09 票回归锁：首事件闸门的取消竞态。RPC 瞬间失败（如停→启空窗里的
/// unavailable）时，闸门等待者在装上 continuation 之前就被取消——旧实现的
/// onCancel 扑空、随后装上的 continuation 无人 resume，任务组退出永久挂起，
/// 会话流既不报错也不重开（stopStart 满载间歇红的根因）。
@Suite struct FirstEventGateTests {

  @Test func cancelBeforeWaitStartsReturnsPromptly() async throws {
    let gate = FirstEventGate()
    let done = DoneFlag()
    // 先取消再开始等：取消处理先于 continuation 安装（确定性复现旧竞态）
    let waiter = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      _ = await gate.wait(timeout: .seconds(60))
      done.mark()
    }
    let returned = await poll(timeout: .seconds(3)) { done.value }
    waiter.cancel()
    #expect(returned, "已取消的等待必须立刻放行，不能挂到 60s 超时或永久")
  }

  @Test func fireBeforeWaitReturnsTrue() async {
    let gate = FirstEventGate()
    gate.fire()
    #expect(await gate.wait(timeout: .seconds(5)))
  }

  @Test func timeoutReturnsFalse() async {
    #expect(await FirstEventGate().wait(timeout: .milliseconds(50)) == false)
  }

  final class DoneFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    var value: Bool { lock.withLock { done } }
    func mark() { lock.withLock { done = true } }
  }

  func poll(timeout: Duration, _ cond: @Sendable () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if cond() { return true }
      try? await Task.sleep(for: .milliseconds(20))
    }
    return cond()
  }
}
