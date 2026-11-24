import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// state_since 从会话 jsonl 推导（stateless-bridge 06）：服务端不存锚，
/// 每次出 Agent 视图都按状态现读会话文件——working 取当前轮最后一条用户输入，
/// 其余状态取最后一条记录；会话文件不存在时为 0。
@Suite
struct StateSinceTests {
  let base = HcAgentSourceTests()

  /// 写 sessions/<pid>.json + projects/<dir>/<sessionId>.jsonl；lines 为 nil 时不落 jsonl。
  func makeClaudeDir(pid: Int32 = 100, lines: [String]?) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("state-since-\(UUID().uuidString)")
    let sessionId = UUID().uuidString
    let fm = FileManager.default
    try fm.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appendingPathComponent("projects/-Users-demo"), withIntermediateDirectories: true)
    try #"{"pid":\#(pid),"sessionId":"\#(sessionId)"}"#.write(
      to: dir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
    )
    if let lines {
      try (lines.joined(separator: "\n") + "\n").write(
        to: dir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl"), atomically: true, encoding: .utf8
      )
    }
    return dir
  }

  func userInput(_ text: String, _ ts: String) -> String {
    #"{"type":"user","uuid":"u-\#(ts)","timestamp":"\#(ts)","message":{"role":"user","content":"\#(text)"}}"#
  }

  func toolResult(_ ts: String) -> String {
    #"{"type":"user","uuid":"r-\#(ts)","timestamp":"\#(ts)","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}"#
  }

  func assistant(_ text: String, _ ts: String) -> String {
    #"{"type":"assistant","uuid":"a-\#(ts)","timestamp":"\#(ts)","message":{"id":"m-\#(ts)","role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
  }

  func epochMs(_ iso: String) -> Int64 {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return Int64(f.date(from: iso)!.timeIntervalSince1970 * 1000)
  }

  func stateSince(state: String, claudeDir: URL) async throws -> Int64? {
    let env = base.snapshotEnv([base.agentTerm("t1", whereLabel: "MEETING / 1", state: state)])
    return try await base.withSource(env: env, claudeDir: claudeDir) { source in
      await source.snapshot().agents.first?.stateSince
    }
  }

  @Test func idleTakesLastRecordTimestamp() async throws {
    let dir = try makeClaudeDir(lines: [
      userInput("你好", "2026-11-23T01:00:00.000Z"),
      assistant("在", "2026-11-23T01:00:05.250Z"),
    ])
    #expect(try await stateSince(state: "idle", claudeDir: dir) == epochMs("2026-11-23T01:00:05.250Z"))
  }

  @Test func workingTakesLastUserInputOfCurrentTurn() async throws {
    // 本轮：用户输入之后有助手回复与工具结果（tool_result 也是 type=user 但不是输入）
    let dir = try makeClaudeDir(lines: [
      userInput("上一轮", "2026-11-23T01:00:00.000Z"),
      assistant("好", "2026-11-23T01:00:03.000Z"),
      userInput("跑测试", "2026-11-23T02:00:00.500Z"),
      assistant("开始", "2026-11-23T02:00:02.000Z"),
      toolResult("2026-11-23T02:00:09.000Z"),
      assistant("还在跑", "2026-11-23T02:00:12.000Z"),
    ])
    #expect(try await stateSince(state: "working", claudeDir: dir) == epochMs("2026-11-23T02:00:00.500Z"))
  }

  @Test func workingIgnoresIsMetaUserRecords() async throws {
    // isMeta 的 user 记录（贴图的图片元信息等）是系统注入，不算用户输入（05 票的统一口径）
    let dir = try makeClaudeDir(lines: [
      userInput("看这张图", "2026-11-23T02:00:00.500Z"),
      #"{"type":"user","uuid":"meta","isMeta":true,"timestamp":"2026-11-23T02:00:00.600Z","message":{"role":"user","content":"[Image: original 3024x1896]"}}"#,
      assistant("看到了", "2026-11-23T02:00:05.000Z"),
    ])
    #expect(try await stateSince(state: "working", claudeDir: dir) == epochMs("2026-11-23T02:00:00.500Z"))
  }

  @Test func missingSessionFileIsZero() async throws {
    // pid 文件在、jsonl 未落盘 → 0
    let unwritten = try makeClaudeDir(lines: nil)
    #expect(try await stateSince(state: "idle", claudeDir: unwritten) == 0)
    // 连 pid 文件都没有（另一个 pid 的会话）→ 0
    let otherPid = try makeClaudeDir(pid: 999, lines: [assistant("x", "2026-11-23T01:00:00.000Z")])
    #expect(try await stateSince(state: "working", claudeDir: otherPid) == 0)
    // 有 jsonl 但没有一条带时间戳的记录 → 0（未知格式跳过，不抛错）
    let noTimestamps = try makeClaudeDir(lines: [#"{"type":"user"}"#, #"{"type":"assistant"}"#])
    #expect(try await stateSince(state: "idle", claudeDir: noTimestamps) == 0)
  }

  @Test func workingFindsUserInputBeyondOneReadChunk() async throws {
    // 本轮输入之后堆了 ~200KB 的工具输出（跨多个 64KB 读块），末行还是写了一半的半行
    let bulky = String(repeating: "y", count: 4000)
    var lines = [userInput("长任务", "2026-11-23T03:00:00.125Z")]
    for i in 0..<50 {
      lines.append(assistant("\(bulky)-\(i)", String(format: "2026-11-23T03:%02d:00.000Z", i % 60)))
    }
    lines.append(#"{"type":"assistant","timestamp":"2026-11-23T04:00:00.000Z","mess"#)
    let dir = try makeClaudeDir(lines: lines)
    #expect(try await stateSince(state: "working", claudeDir: dir) == epochMs("2026-11-23T03:00:00.125Z"))
  }

  @Test func valueSurvivesServerRebuildAndFollowsStatusEvents() async throws {
    // 不存锚：重建服务端（新 HcAgentSource）值不变；working → idle 的增量 updated
    // 里换成最后一条记录的时间
    let dir = try makeClaudeDir(lines: [
      userInput("开工", "2026-11-23T05:00:00.000Z"),
      assistant("收到", "2026-11-23T05:00:07.000Z"),
    ])
    let working = epochMs("2026-11-23T05:00:00.000Z")
    #expect(try await stateSince(state: "working", claudeDir: dir) == working)
    #expect(try await stateSince(state: "working", claudeDir: dir) == working)

    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 201, "terminal": "t1", "type": "status",
        "data": ["status": ["app": .string("claude-code"), "state": .string("idle")]],
      ]],
    ]
    let gate = FrameGate()
    let env = base.snapshotEnv([base.agentTerm("t1", whereLabel: "MEETING / 1", state: "working")])
      .merging(gate.env.merging(["FAKE_FRAMES": try base.writeFrames(frames)]) { _, new in new }) { _, new in new }
    try await base.withSource(env: env, claudeDir: dir) { source in
      let updates = await source.subscribe()
      gate.open()  // 订阅就绪才放帧
      for await event in updates.stream {
        if case .updated(let agent) = event {
          #expect(agent.state == .idle)
          #expect(agent.stateSince == epochMs("2026-11-23T05:00:07.000Z"))
          break
        }
      }
      updates.cancel()
    }
  }
}
