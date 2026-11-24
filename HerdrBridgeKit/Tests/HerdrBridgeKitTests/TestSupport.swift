import Foundation

/// 等条件成立再断言（zcode 09 票，ChatHub/HcClient 共用）：满载并行下事件/轮询
/// 任务的调度可滞后数百毫秒（协作线程池饿死，同族先例=HcConnection 的
/// FileHandle.bytes 饿死注记），固定睡 300ms 的断言是间歇红根因——事件会到、
/// 只是晚到。5s 上限防真回归挂死。
func awaitUntil(
  timeout: Duration = .seconds(5),
  _ cond: @Sendable () async -> Bool
) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await cond() { return true }
    try? await Task.sleep(for: .milliseconds(20))
  }
  return await cond()
}

/// fake hc 帧闸门（09 票）：帧按「测试订阅完成之后」放行，而非按 FAKE_FRAME_GAP_MS 计时。
/// 计时放行在满载下会抢在 subscribe()/Watch 连上之前广播，订阅者漏帧、干等到心跳
/// 判死（status hc_connected=false 混入）——事件序必须由测试显式编排。
struct FrameGate: Sendable {
  let path = FileManager.default.temporaryDirectory
    .appendingPathComponent("frame-gate-\(UUID().uuidString)").path

  /// 并入 fake hc 环境：FAKE_FRAMES 等闸门文件出现才开始吐。
  func env(frames framesPath: String) -> [String: String] {
    ["FAKE_FRAMES": framesPath, "FAKE_FRAMES_WAIT_FILE": path]
  }

  /// 订阅就绪后调用：放行帧。
  func open() {
    FileManager.default.createFile(atPath: path, contents: nil)
  }
}
