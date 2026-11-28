import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// parity-1-discover 00 的回环契约测试（最高缝，先例 LoopbackContractTests）：三个新字段从数据源
/// 一路到达线上——假 hc 快照里的 `parent`、会话记录夹具里的模型名与 TaskCreate / TaskUpdate →
/// 真 bridge（HcAgentSource + HcChatSource）→ 进程内真客户端。断言只落在线上协议的首份快照。
@Suite
struct ParityFieldsLoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  /// 任务工具夹具（真实形状、虚构内容；与 NormalizeTests 同一份）。
  static let tasksFixtureLines: [String] = {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Tests/Fixtures/session-tasks.jsonl")
    // 夹具在仓内随 commit 走：缺失 = 构建破损，大声死优于静默空数组
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      fatalError("fixture 缺失: \(path.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }()

  let pid: Int32 = 109

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  /// 临时 claude 目录：sessions/<pid>.json 指向夹具内容写成的会话记录。
  func makeClaudeDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("parity-fields-\(UUID().uuidString)")
    let sessionId = "sess-\(UUID().uuidString.prefix(8))"
    let fm = FileManager.default
    try fm.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: dir.appendingPathComponent("projects/-Users-demo"), withIntermediateDirectories: true)
    try #"{"pid":\#(pid),"sessionId":"\#(sessionId)"}"#.write(
      to: dir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8)
    try (Self.tasksFixtureLines.joined(separator: "\n") + "\n").write(
      to: dir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl"),
      atomically: true, encoding: .utf8)
    return dir
  }

  /// 假 hc 快照里的 agent 终端（status 上报 + foreground.pid 指向夹具会话）。
  func agentTerm(_ address: String, parent: String?) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string("idle")]),
      "status_ms": .number(1000), "turn": .number(1), "title": .string("题-\(address)"),
      "labels": .object(["where": .string("MEETING / 1")]),
      "parent": parent.map { .string($0) } ?? .null,
      "foreground": .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  @Test func parentModelAndTaskChangesReachTheFirstSnapshots() async throws {
    let claudeDir = try makeClaudeDir()
    // t3 是顶层会话；t9 是它起的子会话（hc 终端的 parent）。两个指向同一份夹具会话记录
    let snapshot: HcJSON = ["seq": .number(100), "terminals": [agentTerm("t3", parent: nil), agentTerm("t9", parent: "t3")]]
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath],
      env: ProcessInfo.processInfo.environment.merging([
        "FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self)
      ]) { _, new in new },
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
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { client in
        // Watch 首份快照：父会话与模型
        let watch = Bridge_V1_AgentsService.Client(wrapping: client)
        let first = try await watch.watch(.init(), options: options) { stream -> Bridge_V1_AgentEvent? in
          for try await event in stream.messages { return event }
          return nil
        }
        guard case .snapshot(let snap) = first?.kind else {
          Issue.record("Watch 首条应为快照，实际：\(String(describing: first))")
          return
        }
        let child = snap.agents.first { $0.terminal == "t9" }
        #expect(child?.parent == "t3")
        #expect(child?.model == "sonnet-5")  // 夹具末条助手消息的模型，去掉 claude- 前缀
        #expect(snap.agents.first { $0.terminal == "t3" }?.parent == "")

        // Open 首份快照：工具调用带任务变更
        let chatClient = Bridge_V1_ChatService.Client(wrapping: client)
        let opened = try await chatClient.open(.with { $0.terminal = "t9" }, options: options) {
          stream -> Bridge_V1_ChatEvent? in
          for try await event in stream.messages { return event }
          return nil
        }
        guard case .snapshot(let messages) = opened?.kind else {
          Issue.record("Open 首条应为快照，实际：\(String(describing: opened))")
          return
        }
        let tools = messages.messages.flatMap(\.parts).compactMap {
          if case .tool(let call)? = $0.kind { return call }
          return nil
        }
        #expect(tools.map(\.task) == [
          .taskCreated(.with { $0.id = 1; $0.title = "加深色变量"; $0.description_p = "在 theme 里补一套深色 token" }),
          .taskCreated(.with { $0.id = 4; $0.title = "换掉硬编码颜色"; $0.description_p = "把页面里的 #fff 换成 token" }),
          .taskStatus(.with { $0.id = 1; $0.status = "in_progress" }),
          .taskStatus(.with { $0.id = 9; $0.status = "completed" }),
          nil,
          nil,
        ])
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
