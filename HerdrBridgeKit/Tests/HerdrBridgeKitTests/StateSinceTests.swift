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

  func assistant(_ text: String, _ ts: String, model: String? = nil) -> String {
    let modelField = model.map { "\"model\":\"\($0)\"," } ?? ""
    return #"{"type":"assistant","uuid":"a-\#(ts)","timestamp":"\#(ts)","message":{\#(modelField)"id":"m-\#(ts)","role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
  }

  func epochMs(_ iso: String) -> Int64 {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return Int64(f.date(from: iso)!.timeIntervalSince1970 * 1000)
  }

  /// 该状态下的 Agent 视图（状态起点 + 模型名都从它读：两样出自同一次读会话末尾）。
  func view(state: String, claudeDir: URL) async throws -> Bridge_V1_Agent? {
    let env = base.snapshotEnv([base.agentTerm("t1", whereLabel: "MEETING / 1", state: state)])
    return try await base.withSource(env: env, claudeDir: claudeDir) { source in
      await source.snapshot().agents.first
    }
  }

  func stateSince(state: String, claudeDir: URL) async throws -> Int64? {
    try await view(state: state, claudeDir: claudeDir)?.stateSince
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

  /// 队友 / 别的会话发来的消息同样开启一轮：「正在回复」从它算起，不从你上一句（可能是几小时前）算起。
  @Test(arguments: [false, true])
  func workingStartsAtAPeerMessageToo(isMeta: Bool) async throws {
    let row: HcJSON = [
      "type": "user", "uuid": "peer", "isMeta": .bool(isMeta), "timestamp": "2026-11-23T09:00:00.000Z",
      "message": ["role": "user", "content": .string(PeerMessageTests.teammate)],
    ]
    let dir = try makeClaudeDir(lines: [
      userInput("很早的一句", "2026-11-23T01:00:00.000Z"),
      assistant("好", "2026-11-23T01:00:03.000Z"),
      String(decoding: row.encoded(), as: UTF8.self),
      assistant("在看", "2026-11-23T09:00:05.000Z"),
    ])
    #expect(try await stateSince(state: "working", claudeDir: dir) == epochMs("2026-11-23T09:00:00.000Z"))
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
      .merging(gate.env(frames: try base.writeFrames(frames))) { _, new in new }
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

  // MARK: - 模型名（parity-1-discover 00：与状态起点出自同一次倒序扫描，不新增读盘）

  @Test func modelIsShortNameOfLastAssistantRecord() async throws {
    let dir = try makeClaudeDir(lines: [
      userInput("你好", "2026-11-23T01:00:00.000Z"),
      assistant("在", "2026-11-23T01:00:05.000Z", model: "claude-opus-5-5"),
      assistant("好了", "2026-11-23T01:00:06.000Z", model: "claude-sonnet-5"),
    ])
    let agent = try await view(state: "idle", claudeDir: dir)
    #expect(agent?.model == "sonnet-5")  // 最近一条助手消息的；去掉 claude- 前缀
    // 状态起点不受影响：仍是末条记录的时间
    #expect(agent?.stateSince == epochMs("2026-11-23T01:00:06.000Z"))
  }

  @Test func modelStaysWhenSidechainIsLast() async throws {
    // 末尾是子 agent 的对话（sidechain）：不算这个会话的模型
    let dir = try makeClaudeDir(lines: [
      assistant("在", "2026-11-23T01:00:05.000Z", model: "claude-opus-5-5"),
      #"{"type":"assistant","uuid":"a-side","isSidechain":true,"timestamp":"2026-11-23T01:00:09.000Z","message":{"id":"m-side","role":"assistant","model":"claude-haiku-5-5","content":[{"type":"text","text":"子 agent"}]}}"#,
    ])
    #expect(try await view(state: "idle", claudeDir: dir)?.model == "opus-5-5")
  }

  @Test func modelEmptyWithoutAssistantRecordOrSessionFile() async throws {
    let onlyUser = try makeClaudeDir(lines: [userInput("你好", "2026-11-23T01:00:00.000Z")])
    #expect(try await view(state: "idle", claudeDir: onlyUser)?.model == "")
    // pid 文件在、jsonl 未落盘
    let unwritten = try makeClaudeDir(lines: nil)
    #expect(try await view(state: "idle", claudeDir: unwritten)?.model == "")
  }

  @Test func workingScanCarriesModelWithoutGoingFurther() async throws {
    // working 的扫描本来就要走回上一条用户输入：模型半路取到，状态起点照旧是那条输入
    let dir = try makeClaudeDir(lines: [
      userInput("跑测试", "2026-11-23T02:00:00.500Z"),
      assistant("开始", "2026-11-23T02:00:02.000Z", model: "claude-opus-5-5"),
      toolResult("2026-11-23T02:00:09.000Z"),
    ])
    let agent = try await view(state: "working", claudeDir: dir)
    #expect(agent?.stateSince == epochMs("2026-11-23T02:00:00.500Z"))
    #expect(agent?.model == "opus-5-5")
  }

  @Test func syntheticAssistantRecordIsNotAModel() async throws {
    // 宿主合成的助手记录（API 出错提示、「No response requested.」）model 是 <synthetic>：不算模型，
    // 接着往前找真正的助手消息；全是合成记录 → 留空（本机 576 个会话里有 2 个末条就是它）
    func synthetic(_ uuid: String) -> String {
      #"{"type":"assistant","uuid":"\#(uuid)","isApiErrorMessage":true,"timestamp":"2026-11-23T01:00:09.000Z","message":{"id":"m-\#(uuid)","role":"assistant","model":"<synthetic>","content":[{"type":"text","text":"API Error: 500"}]}}"#
    }
    let dir = try makeClaudeDir(lines: [
      userInput("你好", "2026-11-23T01:00:00.000Z"),
      assistant("在", "2026-11-23T01:00:05.000Z", model: "claude-opus-5-5"),
      synthetic("s1"),
    ])
    #expect(try await view(state: "idle", claudeDir: dir)?.model == "opus-5-5")
    let onlySynthetic = try makeClaudeDir(lines: [synthetic("s2")])
    #expect(try await view(state: "idle", claudeDir: onlySynthetic)?.model == "")
  }

  @Test func modelIsFoundBehindMegabytesOfImages() async throws {
    // 读图的结果一行就是几百 KB 到一两 MB（2027-01-01 实测末条助手消息离文件尾 2.5MB）：模型、effort、上下文照样取得到
    let image = String(repeating: "y", count: 1_200_000)
    var lines = [
      userInput("看图", "2026-11-23T06:00:00.000Z"),
      #"{"type":"assistant","uuid":"a1","effort":"high","timestamp":"2026-11-23T06:00:02.000Z","message":{"id":"m1","role":"assistant","model":"claude-opus-5-5","content":[],"usage":{"input_tokens":10,"cache_read_input_tokens":90}}}"#,
    ]
    for i in 3..<6 {
      let ts = "2026-11-23T06:00:0\(i).000Z"
      lines.append(#"{"type":"user","uuid":"r-\#(ts)","timestamp":"\#(ts)","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"\#(image)"}]}}"#)
    }
    let dir = try makeClaudeDir(lines: lines)
    let agent = try await view(state: "working", claudeDir: dir)
    #expect(agent?.model == "opus-5-5")
    #expect(agent?.effort == "high")
    #expect(agent?.contextUsedTokens == 100)
    #expect(agent?.contextWindowTokens == 1_000_000)
    #expect(agent?.stateSince == epochMs("2026-11-23T06:00:00.000Z"))
  }

  @Test func modelGivesUpAfterManyUnreadableAssistantRecordsWhileStateSinceStillScans() async throws {
    // 连着许多条助手消息都认不出模型（比如 Claude 改了字段名）：留空收手，不为它把整个文件读穿；
    // working 的状态起点不受这个上限约束，照旧走回上一条用户输入
    var lines = [
      userInput("长任务", "2026-11-23T06:00:00.000Z"),
      assistant("开始", "2026-11-23T06:00:02.000Z", model: "claude-opus-5-5"),
    ]
    for _ in 0..<80 { lines.append(assistant("认不出", "2026-11-23T06:00:03.000Z")) }
    let dir = try makeClaudeDir(lines: lines)
    let agent = try await view(state: "working", claudeDir: dir)
    #expect(agent?.model == "")
    #expect(agent?.effort == "")
    #expect(agent?.contextUsedTokens == 0)
    #expect(agent?.contextWindowTokens == 0)
    #expect(agent?.stateSince == epochMs("2026-11-23T06:00:00.000Z"))
  }

  @Test func missingUsageZeroesContextWindowEvenWhenModelKnown() async throws {
    // 助手有模型名但缺 usage：取不到用量 → contextUsed 与 contextWindow 均为 0（不给客户端画全空进度条）
    let dir = try makeClaudeDir(lines: [
      userInput("你好", "2026-11-23T03:00:00.000Z"),
      assistant("收到", "2026-11-23T03:00:03.000Z", model: "claude-opus-5-5"),
    ])
    let agent = try await view(state: "done", claudeDir: dir)
    #expect(agent?.model == "opus-5-5")
    #expect(agent?.contextUsedTokens == 0)
    #expect(agent?.contextWindowTokens == 0)
  }

  @Test func modelStaysWhenBlockedUsesPendingSince() async throws {
    // blocked 且有挂起审批：状态起点改取审批产生时刻（10 票），模型名照旧来自会话记录
    let dir = try makeClaudeDir(lines: [
      userInput("删文件", "2026-11-23T03:00:00.000Z"),
      assistant("好的", "2026-11-23T03:00:03.000Z", model: "claude-opus-5-5"),
    ])
    let env = base.snapshotEnv([base.agentTerm("t1", whereLabel: "MEETING / 1", state: "blocked")])
    try await base.withSource(env: env, claudeDir: dir, pendingSince: { _ in 1_795_000_000_000 }) { source in
      let agent = await source.snapshot().agents.first
      #expect(agent?.stateSince == 1_795_000_000_000)
      #expect(agent?.model == "opus-5-5")
    }
  }
}
