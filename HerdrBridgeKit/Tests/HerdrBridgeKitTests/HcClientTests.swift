import Foundation
import HerdrBridgeKit
import Testing

/// hc 客户端监督循环——逐条移植 bridge/test/hc/hcClient.test.ts（bun 版为规格）。
@Suite
struct HcClientTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  /// 无论成败都 stop，不悬挂子进程（对应 bun 版 afterEach 清理数组）。
  func withClient<R: Sendable>(
    _ env: [String: String] = [:],
    _ body: (HcClient, String) async throws -> R
  ) async throws -> R {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("hc-client-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let logPath = dir.appendingPathComponent("conn.log").path
    let merged = ProcessInfo.processInfo.environment
      .merging(["FAKE_LOG": logPath].merging(env) { _, new in new }) { _, new in new }
    let client = HcClient(
      options: .init(
        command: ["/usr/bin/python3", Self.fakeHcPath],
        env: merged,
        heartbeatTimeout: .milliseconds(400),
        backoffBase: .milliseconds(60),
        backoffMax: .milliseconds(200),
        requestTimeout: .seconds(2)
      )
    )
    do {
      let result = try await body(client, logPath)
      await client.stop()
      return result
    } catch {
      await client.stop()
      throw error
    }
  }

  func term(_ address: String, _ over: [String: HcJSON] = [:]) -> HcJSON {
    var base: [String: HcJSON] = [
      "address": .string(address), "state": .string("live"), "status": nil, "status_ms": nil,
      "turn": .number(0), "title": .string("title-\(address)"), "labels": .object([:]),
    ]
    for (k, v) in over { base[k] = v }
    return .object(base)
  }

  func snapshotEnv(_ seq: Int64, _ terminals: [HcJSON]) -> [String: String] {
    let json: HcJSON = ["seq": .number(Double(seq)), "terminals": .array(terminals)]
    return ["FAKE_SNAPSHOT": String(decoding: json.encoded(), as: UTF8.self)]
  }

  func writeFrames(_ frames: [HcJSON]) throws -> String {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("hc-frames-\(UUID().uuidString).ndjson").path
    let text = frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n"
    try text.data(using: .utf8)!.write(to: URL(fileURLWithPath: path))
    return path
  }

  func logLines(_ path: String) -> [String] {
    (try? String(contentsOfFile: path, encoding: .utf8))?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .split(separator: "\n").map(String.init) ?? []
  }

  func happened(_ path: String, _ event: String) -> Int {
    logLines(path).filter { $0.hasSuffix(event) }.count
  }
}

/// 跨线程收集 onChange/onHcState 回调的小账本（锁保序：Task 包 actor 会乱序）。
final class ChangesLog: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [(addrs: [String], kind: String)] = []

  func add(_ addrs: [String], _ kind: String) {
    lock.lock()
    defer { lock.unlock() }
    items.append((addrs, kind))
  }

  var entries: [(addrs: [String], kind: String)] {
    lock.lock()
    defer { lock.unlock() }
    return items
  }
}

extension HcClientTests {

  @Test func startFillsTableFromSnapshotAndNotifies() async throws {
    try await withClient(snapshotEnv(100, [term("t1"), term("t2")])) { client, _ in
      let changes = ChangesLog()
      await client.onChange { addrs, kind in
        changes.add(addrs, kind == .snapshot ? "snapshot" : "event")
      }
      await client.start()
      let terminals = await client.terminals()
      #expect(terminals.map(\.address).sorted() == ["t1", "t2"])
      let entries = changes.entries
      #expect(entries.contains { $0.kind == "snapshot" && $0.addrs.sorted() == ["t1", "t2"] })
    }
  }

  @Test func eventFramesUpdateTableAndCallbackChangedAddresses() async throws {
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "working"], "reported": true],
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 102, "terminal": "t9", "type": "created", "data": term("t9"),
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 103, "terminal": "t2", "type": "removed", "data": [:],
      ]],
    ]
    let framesPath = try writeFrames(frames)
    try await withClient(snapshotEnv(100, [term("t1"), term("t2")]).merging(["FAKE_FRAMES": framesPath]) { _, new in new }) { client, _ in
      let changes = ChangesLog()
      await client.onChange { addrs, kind in
        changes.add(addrs, kind == .snapshot ? "snapshot" : "event")
      }
      await client.start()
      // 09 票：固定睡 300ms 改等条件（满载下三帧事件的处理可滞后；帧间隔 30ms）
      let settled = await awaitUntil {
        let t1 = await client.get("t1")
        let hasT9 = await client.get("t9") != nil
        let hasT2 = await client.get("t2") != nil
        let addrs = changes.entries.flatMap(\.addrs)
        return t1?.status == HcStatus(app: "claude-code", state: .working) &&
          hasT9 && !hasT2 &&
          addrs.contains("t1") && addrs.contains("t9") && addrs.contains("t2")
      }
      let t1 = await client.get("t1")
      #expect(t1?.status == HcStatus(app: "claude-code", state: .working))
      let hasT9 = await client.get("t9") != nil
      let hasT2 = await client.get("t2") != nil
      #expect(hasT9)
      #expect(!hasT2)
      #expect(settled)
      let all = changes.entries.flatMap(\.addrs)
      #expect(all.contains("t1"))
      #expect(all.contains("t9"))
      #expect(all.contains("t2"))
    }
  }

  @Test func missedNotificationRebuildsTable() async throws {
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "missed", "params": ["seq": 200, "terminals": [term("t7")]]],
    ]
    let framesPath = try writeFrames(frames)
    try await withClient(snapshotEnv(100, [term("t1"), term("t2")]).merging(["FAKE_FRAMES": framesPath]) { _, new in new }) { client, _ in
      await client.start()
      // 09 票：同款固定睡改等条件（missed 通知触发的重建可滞后）
      let rebuilt = await awaitUntil { await client.terminals().map(\.address) == ["t7"] }
      let terminals = await client.terminals()
      #expect(rebuilt)
      #expect(terminals.map(\.address) == ["t7"])
    }
  }

  @Test func heartbeatTimeoutKillsAndResubscribes() async throws {
    // fake 吐完快照后没有任何心跳帧 → 400ms 判死
    try await withClient(snapshotEnv(100, [term("t1")])) { client, logPath in
      await client.start()
      // 事件连接 + 请求连接各自 spawn（start 只等事件连接首订阅，请求连接并行起）
      #expect(await awaitUntil { self.happened(logPath, "connect") >= 2 })
      // 满负载下子进程 spawn 有先后：重连完成度用轮询断言（判死 400ms + 退避 60ms 起；
      // 09 票收编：原 pollUntil 与 TestSupport.awaitUntil 同义，统一走 awaitUntil）
      #expect(await awaitUntil(timeout: .seconds(5)) { self.happened(logPath, "connect") >= 4 })
      #expect(await awaitUntil(timeout: .seconds(5)) { self.happened(logPath, "subscribe") >= 2 })
      let hasT1 = await client.get("t1") != nil  // 重连后快照重新应用
      #expect(hasT1)
    }
  }

  @Test func subprocessDeathRestartsWithBackoff() async throws {
    try await withClient(snapshotEnv(100, [term("t1")]).merging(["FAKE_DIE_AFTER_SUBSCRIBE": "1"]) { _, new in new }) { client, logPath in
      await client.start()
      // 09 票：固定睡 700ms 改等条件（满载下 python 子进程重启可超 700ms）
      #expect(await awaitUntil { self.happened(logPath, "subscribe") >= 2 })
    }
  }

  @Test func requestUsesRequestConnection() async throws {
    try await withClient(snapshotEnv(100, [term("t1")])) { client, _ in
      await client.start()
      let result = try await client.request("terminal.list", params: [:])
      #expect(result["terminals"]?.array?.count == 1)
      // 请求连接不能订阅（plain 模式规则），但 hello/普通请求都在同一条连接上
      let hello = try await client.request("hello", params: ["generation": 1])
      #expect(hello["core"]?["name"]?.string == "fake-mac")
    }
  }

  @Test func stopCleansUpAndStopsReconnecting() async throws {
    try await withClient(snapshotEnv(100, [term("t1")])) { client, logPath in
      await client.start()
      await client.stop()
      let connectsAtStop = happened(logPath, "connect")
      try await Task.sleep(for: .milliseconds(400))
      #expect(happened(logPath, "connect") == connectsAtStop)
    }
  }

  @Test func noDownBroadcastBeforeFirstUp() async throws {
    // 声明偏差③：首连重试期的失败不算「断连」——没 up 过就不广播 down
    let states = ChangesLog()
    let client = HcClient(
      options: .init(
        command: ["/usr/bin/false"],  // spawn 即退：永远连不上
        heartbeatTimeout: .milliseconds(200),
        backoffBase: .milliseconds(30),
        backoffMax: .milliseconds(100),
        requestTimeout: .milliseconds(200)
      )
    )
    await client.onHcState { state in
      states.add([state.rawValue], "state")
    }
    // 只起监督（start 会挂等首订阅）：直接 cancel 兜底
    let starting = Task { await client.start() }
    try await Task.sleep(for: .milliseconds(500))
    starting.cancel()
    await client.stop()
    let flat = states.entries.flatMap(\.addrs)
    #expect(flat.isEmpty)  // 一次 down 都没有
  }

  @Test func hcStateGoesUpDownUp() async throws {
    try await withClient(snapshotEnv(100, [term("t1")]).merging(["FAKE_DIE_AFTER_SUBSCRIBE": "1"]) { _, new in new }) { client, _ in
      let states = ChangesLog()
      await client.onHcState { state in
        states.add([state.rawValue], "state")
      }
      await client.start()
      let flat = states.entries.flatMap(\.addrs)
      #expect(flat.first == "up")
      // fake 订阅即死 → down → 重连 → up …（09 票：固定睡改等条件）
      _ = await awaitUntil {
        let all = states.entries.flatMap(\.addrs)
        return all.contains("down") && all.filter { $0 == "up" }.count >= 2
      }
      let flatAfter = states.entries.flatMap(\.addrs)
      #expect(flatAfter.contains("down"))
      #expect(flatAfter.filter { $0 == "up" }.count >= 2)
    }
  }

  /// 文档级事件（Herdr 的 doc：有 seq、有 type、没有 terminal）静默跳过，不再记「解析失败」；
  /// 缺 type 的事件照旧记（new-space-and-session 01）。末尾放一帧 labels 事件当完成信号：
  /// 它处理完时前面的 doc 与缺 type 帧都已按序处理完，才不会数到半截。
  @Test func docNotificationSkipsQuietlyAndUnparsableEventStillLogs() async throws {
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 1043, "type": "doc", "data": ["name": "herdr-app", "version": 1723],
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 1044, "terminal": "t1", "data": [:],  // 缺 type
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 1045, "terminal": "t1", "type": "labels", "data": ["labels": ["where": "LATE / 1"]],
      ]],
    ]
    let framesPath = try writeFrames(frames)
    let box = LogBox()
    let merged = snapshotEnv(100, [term("t1"), term("t2")]).merging(["FAKE_FRAMES": framesPath]) { _, new in new }
    let client = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: merged,
      heartbeatTimeout: .milliseconds(400), backoffBase: .milliseconds(60),
      backoffMax: .milliseconds(200), requestTimeout: .seconds(2), log: { box.record($0) }))
    await client.start()
    // 完成信号：labels 帧生效（同一条连接按序处理，此时前两帧都已处理完）
    #expect(await awaitUntil { await client.get("t1")?.labels["where"] == "LATE / 1" })
    await client.stop()
    #expect(box.lines.filter { $0.contains("hc 事件解析失败已跳过") }.count == 1, "只有缺 type 的那条要记：\(box.lines)")
    let terminals = await client.terminals().map(\.address).sorted()
    #expect(terminals == ["t1", "t2"], "doc 事件不进终端表：\(terminals)")
  }
}
