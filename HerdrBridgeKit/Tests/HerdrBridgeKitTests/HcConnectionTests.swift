import Foundation
import HerdrBridgeKit
import Testing

/// 单条 hc 连接——逐条移植 bridge/test/hc/hcConnection.test.ts（bun 版为规格）。
@Suite
struct HcConnectionTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  /// 无论成败都 kill，不悬挂子进程（对应 bun 版 afterEach 清理数组）。
  func withFake<R: Sendable>(
    _ env: [String: String] = [:],
    _ body: (HcConnection) async throws -> R
  ) async throws -> R {
    let conn = await HcConnection.start(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      options: .init(
        env: ProcessInfo.processInfo.environment.merging(env) { _, new in new },
        requestTimeout: .seconds(2)
      )
    )
    do {
      let result = try await body(conn)
      await conn.kill()
      return result
    } catch {
      await conn.kill()
      throw error
    }
  }

  @Test func helloReturnsCoreInfo() async throws {
    try await withFake { conn in
      let result = try await conn.request("hello", params: ["generation": 1])
      #expect(result["core"]?["name"]?.string == "fake-mac")
      #expect(result["generation"]?.int64 == 1)
    }
  }

  @Test func unknownMethodIsRejectedWithRpcError() async throws {
    try await withFake { conn in
      do {
        // 别拿 terminal.* 当探针：send/keys 等 04 票起被 fake hc 实装了
        _ = try await conn.request("terminal.no_such_method", params: ["terminal": "t1"])
        Issue.record("未知方法应被 JSON-RPC error 拒绝")
      } catch let error as HcRpcError {
        #expect(error.code == -32_601)
      }
    }
  }

  @Test func notificationsAreDeliveredAfterSubscribe() async throws {
    let frames = FileManager.default.temporaryDirectory
      .appendingPathComponent("hc-frames-\(UUID().uuidString).ndjson")
    let frame: HcJSON = [
      "jsonrpc": "2.0",
      "method": "event",
      "params": [
        "seq": 101, "terminal": "t1", "type": "created",
        "data": ["address": "t1", "state": "live", "status": nil, "status_ms": nil, "turn": 0, "title": "", "labels": [:]],
      ],
    ]
    try (String(decoding: frame.encoded(), as: UTF8.self) + "\n").data(using: .utf8)!.write(to: frames)
    defer { try? FileManager.default.removeItem(at: frames) }

    try await withFake(["FAKE_SNAPSHOT": "{\"seq\":100,\"terminals\":[]}", "FAKE_FRAMES": frames.path]) { conn in
      _ = try await conn.request("hello", params: ["generation": 1])
      let seen = NotificationLog()
      await conn.onNotification { method, _ in
        await seen.append(method)
      }
      _ = try await conn.request("events.subscribe", params: [:])
      // 09 票：固定睡 300ms 改等条件（满载下帧的读取/派发可滞后）
      _ = await awaitUntil { await seen.all.contains("event") }
      let methods = await seen.all
      #expect(methods.contains("event"))
    }
  }

  @Test func pendingRequestsAreRejectedWhenProcessExits() async throws {
    try await withFake(["FAKE_DIE_AFTER_SUBSCRIBE": "1"]) { conn in
      _ = try await conn.request("hello", params: ["generation": 1])
      // 挂一个永远没人回的请求，再触发订阅让 fake 自杀
      let pending: Task<HcJSON, Error> = Task {
        try await conn.request("hang", params: [:])
      }
      _ = try? await conn.request("events.subscribe", params: [:])
      await conn.exited
      do {
        _ = try await pending.value
        Issue.record("子进程退出后挂起的请求应被拒绝")
      } catch {
        // 预期路径：连接关闭拒绝
      }
    }
  }

  @Test func killEndsProcessAndExitedResolves() async throws {
    try await withFake { conn in
      _ = try await conn.request("hello", params: ["generation": 1])
      await conn.kill()
      let alive = await conn.isAlive()
      #expect(!alive)
    }
  }

  @Test func startInstallsSigpipeIgnoreProcessWide() async throws {
    // 09 票回归锁（signal 13 假红族）：writeLine 写已死子进程 stdin 的竞态窗
    // （kill→finish 落地前的并发写）唯一防线=进程级 SIGPIPE 忽略。窗口本身是
    // 竞态、无确定性测试缝（死透后的请求会被 request 入口的 dead 拦截，触达
    // 不了 writeLine）——以信号处置断言直接锁修复点：重置默认 → 起连接 →
    // 处置必须翻回 SIG_IGN。删掉 ignoreSigpipe 时本条确定性变红。
    // 「重置」用空处理函数而非 SIG_DFL：测试并行跑，SIG_DFL 窗口里任何并发的
    // 写死管道都会把整个测试进程 signal 13 带走（09 票崩溃族之一）；空处理函数
    // 同样能区分「被置回 SIG_IGN」，且窗口内 EPIPE 照常以错误返回。
    signal(SIGPIPE) { _ in }
    try await withFake { conn in
      _ = try await conn.request("hello", params: ["generation": 1])
    }
    let previous = signal(SIGPIPE, SIG_IGN)  // 读当前处置并恢复忽略（后续测试的窗口防线）
    // sig_t 是 C 函数指针（非 Equatable）——按位比较与 SIG_IGN 常量的一致性
    let wasIgn = previous.map { unsafeBitCast($0, to: Int.self) } == unsafeBitCast(SIG_IGN, to: Int.self)
    #expect(wasIgn)
  }
}

/// 跨 actor 收集通知 method 的小账本。
actor NotificationLog {
  private(set) var all: [String] = []
  func append(_ method: String) {
    all.append(method)
  }
}
