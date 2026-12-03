import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// HcAgentSource——AgentSource seam 的真 hc 实现（fake hc 子进程驱动，对齐 01 票
/// InMemoryAgentSource 的契约测试语义；对照 WS server.ts 的 onHcChange 推送逻辑）。
@Suite
struct HcAgentSourceTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  func withSource<R: Sendable>(
    env: [String: String] = [:],
    hasTranscript: @escaping @Sendable (Int32) -> Bool = { _ in false },
    claudeDir: URL? = nil,
    pendingSince: @escaping @Sendable (String) async -> Int64? = { _ in nil },
    _ body: (HcAgentSource) async throws -> R
  ) async throws -> R {
    let client = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: ProcessInfo.processInfo.environment.merging(env) { _, new in new },
      heartbeatTimeout: .seconds(10),
      backoffBase: .milliseconds(60),
      backoffMax: .milliseconds(200),
      requestTimeout: .seconds(2)
    ))
    let source = HcAgentSource(
      hc: client, hasTranscript: hasTranscript, claudeDir: claudeDir, pendingSince: pendingSince
    )
    do {
      try await source.start()
      // 09 票：start() 只等事件连接；请求连接独立起，满载下 python 冷启动可超请求期限
      // （label 等写路径撞 "hc connection closed"）——先等请求连接 hello 通再进用例
      #expect(await awaitUntil { (try? await client.request("hello", params: ["generation": 1])) != nil })
      let result = try await body(source)
      await source.stop()
      return result
    } catch {
      await source.stop()
      throw error
    }
  }

  func agentTerm(_ address: String, whereLabel: String, state: String = "working", pid: Int32 = 100) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string(state)]),
      "status_ms": .number(1000), "turn": .number(1), "title": .string("题-\(address)"),
      "labels": .object(["where": .string(whereLabel)]),
      "foreground": .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  func plainTerm(_ address: String, whereLabel: String) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": nil, "status_ms": nil, "turn": .number(0), "title": .string(""),
      "labels": .object(["where": .string(whereLabel)]),
    ])
  }

  func snapshotEnv(_ terminals: [HcJSON]) -> [String: String] {
    let json: HcJSON = ["seq": .number(100), "terminals": .array(terminals)]
    return ["FAKE_SNAPSHOT": String(decoding: json.encoded(), as: UTF8.self)]
  }

  func writeFrames(_ frames: [HcJSON]) throws -> String {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("hc-src-frames-\(UUID().uuidString).ndjson").path
    let text = frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n"
    try text.data(using: .utf8)!.write(to: URL(fileURLWithPath: path))
    return path
  }

  @Test func snapshotFiltersToAgentsAndAggregatesSpaces() async throws {
    let env = snapshotEnv([
      agentTerm("t1", whereLabel: "MEETING / 1"),
      plainTerm("t2", whereLabel: "MEETING / 2"),
      plainTerm("t3", whereLabel: "pulse / 1"),
    ])
    try await withSource(env: env, hasTranscript: { $0 == 100 }) { source in
      let view = await source.snapshot()
      #expect(view.agents.map(\.terminal) == ["t1"])
      #expect(view.agents[0].withTranscript)  // pid=100 有 transcript
      #expect(view.agents[0].state == .working)
      func line(_ s: Bridge_V1_Space) -> String { "\(s.name) \(s.terminals)/\(s.agents)" }
      #expect(view.spaces.map(line) == ["MEETING 2/1", "pulse 1/0"])
    }
  }

  @Test func eventsFanOutAsUpdatedAndGone() async throws {
    let frames: [HcJSON] = [
      // t1 状态变化 → updated
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "blocked"]],
      ]],
      // t9 移除 → gone（finished → gone 的口径见 AgentLivenessTests）
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 102, "terminal": "t9", "type": "removed", "data": [:],
      ]],
    ]
    let framesPath = try writeFrames(frames)
    let gate = FrameGate()
    let env = snapshotEnv([agentTerm("t1", whereLabel: "MEETING / 1"), agentTerm("t9", whereLabel: "MEETING / 9", pid: 109)])
      .merging(gate.env(frames: framesPath)) { _, new in new }
    try await withSource(env: env) { source in
      let updates = await source.subscribe()
      gate.open()  // 订阅就绪才放帧（计时放帧满载下会抢跑漏收）
      var collected: [Bridge_V1_AgentEvent.OneOf_Kind] = []
      for await event in updates.stream {
        collected.append(event)
        if collected.count == 4 { break }
      }
      func describe(_ e: Bridge_V1_AgentEvent.OneOf_Kind) -> String {
        switch e {
        case .updated(let a): "updated:\(a.terminal):\(a.state)"
        case .gone(let t): "gone:\(t)"
        case .snapshot(let s): "snapshot[\(s.agents.map(\.terminal).joined(separator: ","))]"
        case .status(let s): "status:\(s.hcConnected)"
        case .usage: "usage"
        }
      }
      // 对齐 bun onHcChange：spaces 变化（含 hottest）→ 整表刷新；随后逐 addr 照发 update/gone
      #expect(collected.map(describe) == [
        "snapshot[t1,t9]",   // t1 blocked → 空间 hottest 变化
        "updated:t1:blocked",
        "snapshot[t1]",      // t9 removed → 空间计数变化
        "gone:t9",
      ])
      updates.cancel()
    }
  }

  @Test func missedToEmptyTableStillPushesSnapshot() async throws {
    // 声明偏差②：snapshot 类变更即使 changed 为空也要广播（客户端要全量刷新信号）
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "missed", "params": ["seq": 200, "terminals": []]],
    ]
    let framesPath = try writeFrames(frames)
    let gate = FrameGate()
    let env = snapshotEnv([agentTerm("t1", whereLabel: "MEETING / 1")])
      .merging(gate.env(frames: framesPath)) { _, new in new }
    try await withSource(env: env) { source in
      let updates = await source.subscribe()
      gate.open()  // 订阅就绪才放帧（计时放帧满载下会抢跑漏收）
      var collected: [Bridge_V1_AgentEvent.OneOf_Kind] = []
      for await event in updates.stream {
        collected.append(event)
        if collected.count == 1 { break }
      }
      guard case .snapshot(let snap) = collected[0] else {
        Issue.record("missed 到空表也应推 snapshot 事件，实际：\(collected[0])")
        return
      }
      #expect(snap.agents.isEmpty)
      #expect(snap.spaces.isEmpty)
      updates.cancel()
    }
  }

  @Test func missedNotificationPushesFullSnapshot() async throws {
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "missed", "params": [
        "seq": 200, "terminals": [agentTerm("t7", whereLabel: "NEW / 1", pid: 107)],
      ]],
    ]
    let framesPath = try writeFrames(frames)
    let gate = FrameGate()
    let env = snapshotEnv([agentTerm("t1", whereLabel: "MEETING / 1")])
      .merging(gate.env(frames: framesPath)) { _, new in new }
    try await withSource(env: env) { source in
      let updates = await source.subscribe()
      gate.open()  // 订阅就绪才放帧（计时放帧满载下会抢跑漏收）
      var collected: [Bridge_V1_AgentEvent.OneOf_Kind] = []
      for await event in updates.stream {
        collected.append(event)
        if collected.count == 1 { break }
      }
      guard case .snapshot(let snap) = collected[0] else {
        Issue.record("missed 后应推 snapshot 事件，实际：\(collected[0])")
        return
      }
      #expect(snap.agents.map(\.terminal) == ["t7"])
      #expect(snap.spaces.map(\.name) == ["NEW"])
      updates.cancel()
    }
  }

  @Test func plainTerminalCreationRefreshesSpacesViaSnapshot() async throws {
    // created 一个无 status 的普通终端：agents 不变，但空间计数变了 → Watch 整表刷新
    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t2", "type": "created", "data": plainTerm("t2", whereLabel: "MEETING / 2"),
      ]],
    ]
    let framesPath = try writeFrames(frames)
    let gate = FrameGate()
    let env = snapshotEnv([agentTerm("t1", whereLabel: "MEETING / 1")])
      .merging(gate.env(frames: framesPath)) { _, new in new }
    try await withSource(env: env) { source in
      let updates = await source.subscribe()
      gate.open()  // 订阅就绪才放帧（计时放帧满载下会抢跑漏收）
      var collected: [Bridge_V1_AgentEvent.OneOf_Kind] = []
      for await event in updates.stream {
        collected.append(event)
        if collected.count == 1 { break }
      }
      guard case .snapshot(let snap) = collected[0] else {
        Issue.record("空间变化应推 snapshot 事件，实际：\(collected[0])")
        return
      }
      #expect(snap.agents.map(\.terminal) == ["t1"])
      #expect(snap.spaces.map { "\($0.name) \($0.terminals)" } == ["MEETING 2"])
      updates.cancel()
    }
  }

  @Test func setLabelSendsHcRequestAndUnknownTerminalIsNil() async throws {
    try await withSource(env: snapshotEnv([agentTerm("t1", whereLabel: "MEETING / 1")])) { source in
      let updated = try await source.setLabel(terminal: "t1", labels: ["herdr.seen": "3"])
      #expect(updated != nil)
      let unknown = try await source.setLabel(terminal: "nope", labels: ["herdr.seen": "1"])
      #expect(unknown == nil)
    }
  }

  @Test func setLabelOnNonAgentThrowsNotAnAgent() async throws {
    try await withSource(env: snapshotEnv([plainTerm("t9", whereLabel: "MEETING / 1")])) { source in
      do {
        _ = try await source.setLabel(terminal: "t9", labels: ["herdr.seen": "1"])
        Issue.record("非 agent 终端 setLabel 应抛 notAnAgent")
      } catch let error as ChatSourceError {
        #expect(error == .notAnAgent("t9"))
      }
    }
  }
}
