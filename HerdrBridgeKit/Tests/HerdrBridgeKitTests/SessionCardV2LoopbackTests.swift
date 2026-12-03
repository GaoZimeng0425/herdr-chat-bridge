import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// session-card-v2 主缝测试（缝 1）：fake hc + 会话文件 → 真实 gRPC 客户端。
/// 覆盖：tools（records 条数）、model / effort / context_used / context_window、
/// 有 parent 的非 agent 子终端入表与命名兜底、无 parent 非 agent 不入表、hc 增量更新、
/// ReadScreen 对非 agent 放开、Open 对非 agent 仍拒绝。
@Suite
struct SessionCardV2LoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  /// 临时 claude 目录，支持写多个 pid 对应的会话 jsonl。
  func makeClaudeDir(sessions: [(pid: Int32, lines: [String])]) throws -> (dir: URL, jsonlPaths: [Int32: URL]) {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("session-card-v2-\(UUID().uuidString)")
    let fm = FileManager.default
    try fm.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: dir.appendingPathComponent("projects/-Users-demo"), withIntermediateDirectories: true)
    var paths: [Int32: URL] = [:]
    for (pid, lines) in sessions {
      let sid = "sess-\(pid)-\(UUID().uuidString.prefix(6))"
      try #"{"pid":\#(pid),"sessionId":"\#(sid)"}"#.write(
        to: dir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8)
      let jsonl = dir.appendingPathComponent("projects/-Users-demo/\(sid).jsonl")
      try (lines.joined(separator: "\n") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
      paths[pid] = jsonl
    }
    return (dir, paths)
  }

  func assistantLine(
    model: String,
    effort: String?,
    input: Int,
    cacheCreate: Int,
    cacheRead: Int,
    output: Int,
    ts: String = "2026-12-01T10:00:00.000Z",
    isSidechain: Bool = false
  ) -> String {
    let effortField = effort.map { #""effort":"\#($0)""# } ?? #""effort":null"#
    return #"{"type":"assistant","timestamp":"\#(ts)","isSidechain":\#(isSidechain ? "true" : "false"),\#(effortField),"message":{"id":"m-\#(UUID().uuidString.prefix(6))","role":"assistant","model":"\#(model)","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":\#(input),"cache_creation_input_tokens":\#(cacheCreate),"cache_read_input_tokens":\#(cacheRead),"output_tokens":\#(output)}}}"#
  }

  func agentTerm(_ address: String, pid: Int32, parent: String? = nil) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string("working")]),
      "status_ms": .number(1000), "turn": .number(2), "title": .string("题-\(address)"),
      "labels": .object(["where": .string("BRIDGE / 1")]),
      "parent": parent.map { .string($0) } ?? .null,
      "foreground": .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  func plainTerm(
    _ address: String,
    parent: String?,
    name: String? = nil,
    title: String? = nil,
    fgName: String? = nil
  ) -> HcJSON {
    var obj: [String: HcJSON] = [
      "address": .string(address),
      "state": .string("live"),
      "status": .null,
      "turn": .number(0),
      "labels": .object(["where": .string("BRIDGE / 1")]),
      "parent": parent.map { .string($0) } ?? .null,
    ]
    if let name { obj["name"] = .string(name) }
    if let title { obj["title"] = .string(title) }
    if let fgName { obj["foreground"] = .object(["name": .string(fgName), "cwd": .string("/tmp")]) }
    return .object(obj)
  }

  @Test func snapshotFieldsNonAgentChildrenNamingAndScreenAccess() async throws {
    let (claudeDir, _) = try makeClaudeDir(sessions: [
      (
        pid: 201,
        lines: [
          assistantLine(model: "claude-opus-5-5", effort: "high", input: 100, cacheCreate: 2_000, cacheRead: 670_000, output: 999),
          // 末尾合成行与 sidechain 行不得覆盖真实模型、effort、用量
          assistantLine(model: "<synthetic>", effort: nil, input: 0, cacheCreate: 0, cacheRead: 0, output: 0),
          assistantLine(model: "claude-haiku-4-5", effort: "low", input: 10, cacheCreate: 0, cacheRead: 50, output: 5, isSidechain: true),
        ]
      ),
      (
        pid: 202,
        lines: [
          assistantLine(model: "custom-future-9", effort: nil, input: 500, cacheCreate: 0, cacheRead: 1000, output: 50),
        ]
      ),
      (
        pid: 203,
        lines: [
          #"{"type":"assistant","timestamp":"2026-12-01T10:00:00.000Z","isSidechain":false,"effort":"medium","message":{"id":"m-nousage","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"ok"}]}}"#,
        ]
      ),
    ])
    let screenFile = FileManager.default.temporaryDirectory
      .appendingPathComponent("screen-\(UUID().uuidString).txt")
    try "Compiling HerdrBridgeKit...\nBuild complete!\n".write(to: screenFile, atomically: true, encoding: .utf8)

    let snapshot: HcJSON = [
      "seq": .number(100),
      "terminals": [
        agentTerm("t1", pid: 201),
        agentTerm("t2", pid: 202),
        agentTerm("t3", pid: 299),  // 无会话文件
        agentTerm("t4", pid: 203),  // 有已知模型但缺 usage
        plainTerm("c1", parent: "t1", name: "build", title: "swift build", fgName: "swift"),
        plainTerm("c2", parent: "t1", name: nil, title: "vite dev", fgName: "node"),
        plainTerm("c3", parent: "t1", name: "", title: "", fgName: "python3"),
        plainTerm("top-shell", parent: nil, name: "zsh", title: "zsh", fgName: "zsh"),
      ],
    ]
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: ProcessInfo.processInfo.environment.merging([
        "FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self),
        "FAKE_SCREEN_FILE": screenFile.path,
      ]) { _, new in new },
      heartbeatTimeout: .seconds(10),
      requestTimeout: .seconds(2)
    ))
    let agents = HcAgentSource(hc: hc, claudeDir: claudeDir)
    let chat = HcChatSource(hc: hc, options: .init(claudeDir: claudeDir))
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    do {
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(address: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { client in
        let watch = Bridge_V1_AgentsService.Client(wrapping: client)
        let first = try await watch.watch(.init(), options: options) { stream -> Bridge_V1_AgentEvent? in
          for try await event in stream.messages { return event }
          return nil
        }
        guard case .snapshot(let snap) = first?.kind else {
          Issue.record("Watch 首条应为快照，实际：\(String(describing: first))")
          return
        }

        // 无 parent 的非 agent 不入表；有 parent 的非 agent 入表
        let ids = snap.agents.map(\.terminal)
        #expect(ids == ["t1", "t2", "t3", "t4", "c1", "c2", "c3"])

        // 空间统计里 agents 仍只算真正的 agent（4），不含非 agent 子终端
        let bridgeSpace = snap.spaces.first { $0.name == "BRIDGE" }
        #expect(bridgeSpace?.agents == 4)
        #expect(bridgeSpace?.terminals == 8)

        // t1：完整模型、effort、上下文已用（不含 output）与 1M 窗口
        let t1 = snap.agents.first { $0.terminal == "t1" }
        #expect(t1?.isAgent == true)
        #expect(t1?.model == "opus-5-5")
        #expect(t1?.effort == "high")
        #expect(t1?.contextUsedTokens == 672_100)
        #expect(t1?.contextWindowTokens == 1_000_000)

        // t2：未知模型窗口为 0、无 effort 为空
        let t2 = snap.agents.first { $0.terminal == "t2" }
        #expect(t2?.model == "custom-future-9")
        #expect(t2?.effort == "")
        #expect(t2?.contextUsedTokens == 1_500)
        #expect(t2?.contextWindowTokens == 0)

        // t3：无会话文件全部空/0
        let t3 = snap.agents.first { $0.terminal == "t3" }
        #expect(t3?.model == "")
        #expect(t3?.effort == "")
        #expect(t3?.contextUsedTokens == 0)
        #expect(t3?.contextWindowTokens == 0)

        // t4：有模型名但缺 usage → 取不到用量，窗口也归 0（不给客户端画全空进度条）
        let t4 = snap.agents.first { $0.terminal == "t4" }
        #expect(t4?.model == "opus-5-5")
        #expect(t4?.effort == "medium")
        #expect(t4?.contextUsedTokens == 0)
        #expect(t4?.contextWindowTokens == 0)

        // 非 agent 子终端命名兜底：hc 终端名 → 标题 → 前台程序名；isAgent = false，状态未指定
        let c1 = snap.agents.first { $0.terminal == "c1" }
        let c2 = snap.agents.first { $0.terminal == "c2" }
        let c3 = snap.agents.first { $0.terminal == "c3" }
        #expect(c1?.isAgent == false)
        #expect(c1?.state == .unspecified)
        #expect(c1?.parent == "t1")
        #expect(c1?.title == "build")
        #expect(c2?.title == "vite dev")
        #expect(c3?.title == "python3")

        // ReadScreen 对非 agent 子终端放开；OpenProjected 对非 agent 仍拒绝（FAILED_PRECONDITION）
        let chatClient = Bridge_V1_ChatService.Client(wrapping: client)
        let screenReply = try await chatClient.readScreen(.with { $0.terminal = "c1"; $0.lines = 50 }, options: options)
        #expect(screenReply.screen.contains("Build complete!"))

        var openCode: RPCError.Code?
        do {
          _ = try await chatClient.openProjected(.with { $0.terminal = "c1" }, options: options) { stream in
            for try await _ in stream.messages {}
          }
        } catch let error as RPCError {
          openCode = error.code
        }
        #expect(openCode == .failedPrecondition)
      }
      server.stop()
      await agents.stop()
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
  }

  @Test func hcEventsUpdateToolsContextEffortAndNonAgentLifecycle() async throws {
    let (claudeDir, jsonlPaths) = try makeClaudeDir(sessions: [
      (
        pid: 301,
        lines: [
          assistantLine(model: "claude-sonnet-4-6", effort: "medium", input: 10, cacheCreate: 0, cacheRead: 40_000, output: 100),
        ]
      ),
    ])
    let frames: [HcJSON] = [
      // 1. t1 收到 status（带 2 条 records）→ 触发重算 tail（我们提前追加新 jsonl 行）
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": [
          "status": ["app": "claude-code", "state": "working"],
          "records": [
            "r1": ["app": "claude-code", "state": "working"],
            "r2": ["app": "claude-code", "state": "working"],
          ],
        ],
      ]],
      // 2. 非 agent 子终端 created → updated
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 102, "terminal": "c9", "type": "created",
        "data": plainTerm("c9", parent: "t1", name: "cargo-test", fgName: "cargo"),
      ]],
      // 3. 非 agent 子终端 finished → gone
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 103, "terminal": "c9", "type": "finished",
        "data": ["exit_code": 0],
      ]],
    ]
    let framesPath = FileManager.default.temporaryDirectory
      .appendingPathComponent("scv2-frames-\(UUID().uuidString).ndjson").path
    let framesText = frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n"
    try framesText.write(toFile: framesPath, atomically: true, encoding: .utf8)

    let gate = FrameGate()
    let snapshot: HcJSON = ["seq": .number(100), "terminals": [agentTerm("t1", pid: 301)]]
    let env = ProcessInfo.processInfo.environment
      .merging(["FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self)]) { _, new in new }
      .merging(gate.env(frames: framesPath)) { _, new in new }

    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: env,
      heartbeatTimeout: .seconds(10),
      requestTimeout: .seconds(2)
    ))
    let agents = HcAgentSource(hc: hc, claudeDir: claudeDir)
    let chat = HcChatSource(hc: hc, options: .init(claudeDir: claudeDir))
    await agents.start()
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    do {
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(address: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { client in
        let watch = Bridge_V1_AgentsService.Client(wrapping: client)
        let t1Jsonl = jsonlPaths[301]!
        let nextLine = assistantLine(model: "claude-sonnet-4-6", effort: "low", input: 20, cacheCreate: 500, cacheRead: 160_000, output: 300)

        let (sawUpdatedT1, sawChildCreated, sawChildGone) = try await watch.watch(.init(), options: options) {
          stream -> (Bridge_V1_Agent?, Bridge_V1_Agent?, Bool) in
          var updatedT1: Bridge_V1_Agent?
          var childCreated: Bridge_V1_Agent?
          var childGone = false
          var openedGate = false
          for try await event in stream.messages {
            switch event.kind {
            case .snapshot(let snap):
              if !openedGate, let t1 = snap.agents.first(where: { $0.terminal == "t1" }) {
                #expect(t1.contextWindowTokens == 200_000)
                #expect(t1.contextUsedTokens == 40_010)
                #expect(t1.effort == "medium")
                let handle = try FileHandle(forWritingTo: t1Jsonl)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data((nextLine + "\n").utf8))
                try handle.close()
                gate.open()
                openedGate = true
              }
            case .updated(let a):
              if a.terminal == "t1" && a.tools == 2 {
                updatedT1 = a
              } else if a.terminal == "c9" {
                childCreated = a
              }
            case .gone(let id):
              if id == "c9" { childGone = true }
            default:
              break
            }
            if updatedT1 != nil && childCreated != nil && childGone { break }
          }
          return (updatedT1, childCreated, childGone)
        }

        #expect(sawUpdatedT1?.tools == 2)
        #expect(sawUpdatedT1?.effort == "low")
        #expect(sawUpdatedT1?.contextUsedTokens == 160_520)
        #expect(sawUpdatedT1?.contextWindowTokens == 200_000)
        #expect(sawChildCreated?.isAgent == false)
        #expect(sawChildCreated?.title == "cargo-test")
        #expect(sawChildGone)
      }
      server.stop()
      await agents.stop()
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
  }
}
