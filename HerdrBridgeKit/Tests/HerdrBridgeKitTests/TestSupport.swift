import Foundation

/// 等条件成立再断言（zcode 09 票，ChatHub/HcClient 共用）：满载并行下事件/轮询
/// 任务的调度可滞后数百毫秒（协作线程池饿死，同族先例=HcConnection 的
/// FileHandle.bytes 饿死注记），固定睡 300ms 的断言是间歇红根因——事件会到、
/// 只是晚到。5s 上限防真回归挂死。
func awaitUntil(
  _ cond: @Sendable () async -> Bool,
  timeout: Duration = .seconds(5)
) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await cond() { return true }
    try? await Task.sleep(for: .milliseconds(20))
  }
  return await cond()
}
