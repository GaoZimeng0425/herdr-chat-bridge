import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 「是 agent」单点判定（status 上报过、状态可识别、终端仍 live）在设备可见面上的口径：
/// fake hc 子进程 + loopback gRPC，只经 Watch/OpenProjected/Send 观察（stateless-bridge 票 02）。
@Suite
struct AgentLivenessTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  func term(_ address: String, whereLabel: String, state: String = "live", status: String? = "idle") -> HcJSON {
    .object([
      "address": .string(address), "state": .string(state),
      "status": status.map { .object(["app": .string("claude-code"), "state": .string($0)]) } ?? nil,
      "status_ms": .number(1000), "turn": .number(1), "title": .string("题-\(address)"),
      "labels": .object(["where": .string(whereLabel)]),
      "foreground": .object(["pid": .number(424_242), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  func writeFrames(_ frames: [HcJSON]) throws -> String {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("liveness-frames-\(UUID().uuidString).ndjson").path
    let text = frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n"
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return path
  }

  /// 起全套：fake hc（快照 + 闸门帧）+ HcAgentSource + HcChatSource + BridgeServer + gRPC 客户端。
  /// 有 frames 时须传 gate，并在 Watch 收到首快照后 gate.open() 放帧。
  func withBridge<R: Sendable>(
    terminals: [HcJSON],
    frames: [HcJSON] = [],
    gate: FrameGate? = nil,
    _ body: (Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>,
             Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    let snapshot: HcJSON = ["seq": .number(100), "terminals": .array(terminals)]
    var env = ["FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self)]
    if !frames.isEmpty {
      // 帧必须走闸门（Watch 先连上再放）；缺 gate 会退回 fake 的计时放帧——09 票根因
      precondition(gate != nil, "withBridge: 有 frames 必须传 FrameGate")
      env.merge(gate!.env(frames: try writeFrames(frames))) { _, new in new }
    }
    let hcClient = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: ProcessInfo.processInfo.environment.merging(env) { _, new in new },
      heartbeatTimeout: .seconds(10),
      requestTimeout: .seconds(2)
    ))
    let claudeDir = FileManager.default.temporaryDirectory.appendingPathComponent("liveness-\(UUID().uuidString)")
    let agents = HcAgentSource(hc: hcClient)
    await agents.start()
    let server = try await BridgeServer.start(
      agents: agents, chat: HcChatSource(hc: hcClient, options: .init(claudeDir: claudeDir))
    )
    defer { server.stop() }
    do {
      let result = try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext
        )
      ) { grpc in
        try await body(Bridge_V1_AgentsService.Client(wrapping: grpc), Bridge_V1_ChatService.Client(wrapping: grpc))
      }
      await agents.stop()
      return result
    } catch {
      await agents.stop()
      throw error
    }
  }

  func describe(_ kind: Bridge_V1_AgentEvent.OneOf_Kind?) -> String {
    switch kind {
    case .updated(let a): "updated:\(a.terminal)"
    case .gone(let t): "gone:\(t)"
    case .snapshot(let s): "snapshot[\(s.agents.map(\.terminal).joined(separator: ","))]"
    case .status, nil: "status"
    case .usage: "usage"
    }
  }

  func spaceLine(_ s: Bridge_V1_Space) -> String { "\(s.name) \(s.terminals)/\(s.agents)" }

  func firstSnapshot(
    _ agents: Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>
  ) async throws -> Bridge_V1_AgentSnapshot? {
    try await agents.watch(request: .init(message: .init()), options: options) { stream in
      for try await event in stream.messages {
        if case .snapshot(let s) = event.kind { return s }
        return nil
      }
      return nil
    }
  }

  func expectCode(_ code: RPCError.Code, _ op: () async throws -> Void) async {
    do {
      try await op()
      Issue.record("应抛 \(code)")
    } catch let error as RPCError {
      #expect(error.code == code)
    } catch {
      Issue.record("非 RPCError：\(error)")
    }
  }

  @Test func finishedTerminalPushesGoneAndLeavesSnapshotAndSpaces() async throws {
    let finished: HcJSON = ["jsonrpc": "2.0", "method": "event", "params": [
      "seq": 101, "terminal": "t1", "type": "finished",
      "data": ["exit_code": 0, "finished_ms": 1_795_147_708_981, "reason": "exited", "signal": nil],
    ]]
    let gate = FrameGate()
    try await withBridge(
      terminals: [term("t1", whereLabel: "MEETING / 1"), term("t2", whereLabel: "MEETING / 2")],
      frames: [finished],
      gate: gate
    ) { agents, chat in
      let seen: [String] = try await agents.watch(request: .init(message: .init()), options: options) { stream in
        var out: [String] = []
        for try await event in stream.messages {
          let line = describe(event.kind)
          if line == "status" { continue }  // bridge/hc 连接状态（07）与列表口径无关
          out.append(line)
          if line.hasPrefix("snapshot") { gate.open() }  // 首快照到手 = Watch 已订阅，放结束事件（重复 open 幂等）
          if out.last == "gone:t1" || out.count == 4 { break }
        }
        return out
      }
      #expect(seen == ["snapshot[t1,t2]", "snapshot[t2]", "gone:t1"])

      let after = try await firstSnapshot(agents)
      #expect(after?.agents.map(\.terminal) == ["t2"])
      #expect(after?.spaces.map(spaceLine) == ["MEETING 1/1"])

      // 写路径与会话打开同口径：已结束 = 不再是 agent
      await expectCode(.failedPrecondition) {
        _ = try await chat.send(.with { $0.terminal = "t1"; $0.text = "hi" }, options: options)
      }
      await expectCode(.failedPrecondition) {
        try await chat.openProjected(request: .init(message: .with { $0.terminal = "t1" }), options: options) { stream in
          for try await _ in stream.messages {}
        }
      }
    }
  }

  @Test func unknownStatesAreNotAgentsAndSpaceCountsMatchList() async throws {
    try await withBridge(terminals: [
      term("t1", whereLabel: "A / 1", status: "working"),
      term("t2", whereLabel: "A / 2", status: "pondering"),  // hc 新增的未知状态
      term("t3", whereLabel: "A / 3", state: "zombie"),       // 未知终端生命周期
      term("t4", whereLabel: "A / 4", status: nil),           // 普通终端
    ]) { agents, chat in
      let snap = try await firstSnapshot(agents)
      #expect(snap?.agents.map(\.terminal) == ["t1"])
      // 计数口径：terminals = live 终端；agents = 与列表同一判定
      #expect(snap?.spaces.map(spaceLine) == ["A 3/1"])
      #expect(snap?.spaces.first?.hottest == .working)

      await expectCode(.failedPrecondition) {
        _ = try await chat.send(.with { $0.terminal = "t2"; $0.text = "hi" }, options: options)
      }
      await expectCode(.failedPrecondition) {
        _ = try await chat.interrupt(.with { $0.terminal = "t3" }, options: options)
      }
    }
  }
}
