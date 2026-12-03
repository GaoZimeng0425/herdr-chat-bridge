import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 10：权限审批端到端。
/// 走 spec 唯一 seam：fake hc + 临时 claude 目录 + loopback gRPC + hook 本机端点。
/// 只从外部驱动（POST hook 负载、gRPC 请求、写 jsonl、fake hc 推事件、杀 hook 进程），
/// 断言只落在 gRPC 流/响应与 hook 的 HTTP 响应体上。
@Suite
struct PermissionApprovalTests {

  let base = HcChatSourceTests()
  let secret = "0123456789abcdef0123456789abcdef"
  let toolInput: HcJSON = ["command": "touch a1.txt", "description": "建文件"]

  // MARK: - 世界

  struct World: Sendable {
    let server: BridgeServer
    let endpoint: HookEndpoint
    let claudeDir: URL
    let sessionId: String
    var jsonl: URL { claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl") }
  }

  func assistantToolUse(id: String, uuid: String, name: String = "Bash", input: HcJSON) -> String {
    let json: HcJSON = [
      "type": "assistant", "uuid": .string(uuid), "timestamp": "2026-11-20T13:00:05.000Z",
      "isSidechain": false,
      "message": [
        "id": .string("msg_\(uuid)"), "role": "assistant",
        "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": input]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func toolResult(id: String, uuid: String) -> String {
    let json: HcJSON = [
      "type": "user", "uuid": .string(uuid), "timestamp": "2026-11-20T13:00:06.000Z",
      "isSidechain": false,
      "message": [
        "role": "user",
        "content": [["type": "tool_result", "tool_use_id": .string(id), "content": "ok", "is_error": false]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  /// 典型会话：一条已答过的同款调用（toolu_0，带结果）+ 一条正等权限的（toolu_1，无结果）。
  var defaultLines: [String] {
    [
      base.userMsg("建个文件", "0001"),
      assistantToolUse(id: "toolu_0", uuid: "a0", input: toolInput),
      toolResult(id: "toolu_0", uuid: "r0"),
      assistantToolUse(id: "toolu_1", uuid: "a1", input: toolInput),
    ]
  }

  func agentTerm(state: String) -> HcJSON {
    .object([
      "address": "t1", "state": "live",
      "status": .object(["app": "claude-code", "state": .string(state)]),
      "status_ms": 1000, "turn": 1, "title": "题", "labels": .object([:]),
      "foreground": .object(["pid": .number(Double(base.pid)), "name": "claude", "cwd": "/tmp"]),
    ])
  }

  func withWorld<R: Sendable>(
    lines: [String]? = nil,
    terminalState: String = "blocked",
    hcEnv: [String: String] = [:],
    approvalOptions: PendingApprovals.Options = .init(
      timeout: .seconds(60), resultPollInterval: .milliseconds(50), leaveBlockedGrace: .milliseconds(200)
    ),
    _ body: (World) async throws -> R
  ) async throws -> R {
    let (claudeDir, sessionId) = try base.makeWorld(lines: lines ?? defaultLines)
    let snapshot: HcJSON = ["seq": 100, "terminals": .array([agentTerm(state: terminalState)])]
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", HcChatSourceTests.fakeHcPath],
      env: ProcessInfo.processInfo.environment
        .merging(["FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self)]) { _, new in new }
        .merging(hcEnv) { _, new in new },
      heartbeatTimeout: .seconds(10),
      requestTimeout: .seconds(2)
    ))
    let approvals = PendingApprovals(options: approvalOptions)
    let chat = HcChatSource(
      hc: hc,
      options: .init(claudeDir: claudeDir),
      approvals: approvals
    )
    let agents = HcAgentSource(
      hc: hc, claudeDir: claudeDir,
      pendingSince: { await approvals.pendingSince(terminal: $0) }
    )
    await agents.start()
    let dropFollow = await approvals.follow(hc)
    await approvals.setOnPendingChange { await agents.refresh(terminal: $0) }
    let server = try await BridgeServer.start(agents: agents, chat: chat)
    let router = PermissionHookRouter(
      claudeDir: claudeDir,
      terminals: { await hc.terminals() },
      onRequest: { await approvals.wait(for: $0) }
    )
    let configured = secret
    let endpoint = try await HookEndpoint.start(
      socketURL: try PermissionHookEndpointTests().tempSocket(), secret: { configured }, handler: router.handle
    )
    let world = World(server: server, endpoint: endpoint, claudeDir: claudeDir, sessionId: sessionId)
    func teardown() async {
      await endpoint.stop()
      server.stop()
      await dropFollow()
      await agents.stop()
    }
    do {
      let result = try await body(world)
      await teardown()
      return result
    } catch {
      await teardown()
      throw error
    }
  }

  func payload(_ world: World, toolName: String = "Bash", toolInput: HcJSON? = nil) -> Data {
    let json: HcJSON = [
      "session_id": .string(world.sessionId),
      "transcript_path": .string(world.jsonl.path),
      "hook_event_name": "PermissionRequest",
      "tool_name": .string(toolName),
      "tool_input": toolInput ?? self.toolInput,
    ]
    return json.encoded()
  }

  func client<R: Sendable>(
    _ world: World,
    _ body: (Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: world.server.host, port: world.server.port), transportSecurity: .plaintext
      )
    ) { grpc in
      try await body(Bridge_V1_ChatService.Client(wrapping: grpc), Bridge_V1_AgentsService.Client(wrapping: grpc))
    }
  }

  // MARK: - hook 进程（像 Claude 那样起 curl / 脚本，挂着等响应）

  final class HookCall: @unchecked Sendable {
    let process = Process()
    private let output = Pipe()
    private let done: AsyncStream<Void>
    private let doneSink: AsyncStream<Void>.Continuation

    init(executable: String, arguments: [String], stdin: Data) throws {
      (done, doneSink) = AsyncStream.makeStream(of: Void.self)
      process.executableURL = URL(fileURLWithPath: executable)
      process.arguments = arguments
      let input = Pipe()
      process.standardInput = input
      process.standardOutput = output
      process.standardError = FileHandle.nullDevice
      let sink = doneSink
      process.terminationHandler = { _ in sink.yield(); sink.finish() }
      try process.run()
      input.fileHandleForWriting.write(stdin)
      try input.fileHandleForWriting.close()
    }

    /// 等进程退出，返回它的 stdout（curl `-w` 时末行是状态码）。
    func finish() async -> Data {
      await exited()
      return output.fileHandleForReading.readDataToEndOfFile()
    }

    /// 只等进程本身退出（被杀的脚本若漏了子进程，stdout 管道会被孤儿占着，不能去读）。
    func exited() async {
      for await _ in done {}
    }

    /// 只给这一个进程发 SIGTERM（`Process.terminate()` 会连带它的进程组，测不出脚本漏杀 curl）。
    func terminate() { kill(process.processIdentifier, SIGTERM) }
  }

  func postHook(_ world: World, payload body: Data? = nil) throws -> HookCall {
    try HookCall(
      executable: "/usr/bin/curl",
      arguments: [
        "-s", "--unix-socket", world.endpoint.socketURL.path, "--data-binary", "@-",
        "-w", "\n%{http_code}", "-H", "\(HookSecret.header): \(secret)",
        "http://localhost\(HookEndpoint.permissionRequestPath)",
      ],
      stdin: body ?? payload(world)
    )
  }

  /// curl 的 (状态码, 响应体)。
  func reply(of call: HookCall) async -> (status: Int, body: String) {
    let text = String(decoding: await call.finish(), as: UTF8.self)
    guard let split = text.range(of: "\n", options: .backwards) else { return (-1, text) }
    return (Int(text[split.upperBound...]) ?? -1, String(text[..<split.lowerBound]))
  }

  // MARK: - OpenProjected 流记录

  actor StreamLog {
    private(set) var events: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { events.append(event) }

    var prompts: [Bridge_V1_ChatPrompt] {
      events.compactMap { if case .prompt(let p) = $0.kind { return p } else { return nil } }
    }

    var resolved: [Bridge_V1_PromptResolved] {
      events.compactMap { if case .resolved(let r) = $0.kind { return r } else { return nil } }
    }
  }

  /// 后台开一条 OpenProjected 流，事件逐条记进 log；返回的 Task 取消即关流。
  func openStream(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, log: StreamLog
  ) -> Task<Void, Never> {
    Task {
      var options = CallOptions.defaults
      options.timeout = .seconds(20)
      _ = try? await chat.openProjected(
        request: .init(message: .with { $0.terminal = "t1" }), options: options
      ) { stream in
        for try await event in stream.messages { await log.add(event) }
      }
    }
  }

  /// 轮询直到条件成立（满载下的时序余量给足）；超时记一条失败。
  func eventually(
    _ what: String, timeout: Duration = .seconds(10), _ condition: () async -> Bool
  ) async {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if await condition() { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("超时未等到：\(what)")
  }

  func answer(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, requestId: String, allow: Bool?
  ) async throws {
    _ = try await chat.answerPrompt(
      .with {
        $0.terminal = "t1"
        $0.requestID = requestId
        if let allow { $0.permission = .with { $0.allow = allow } }
      },
      options: base.options
    )
  }

  func code(_ body: () async throws -> Void) async -> RPCError.Code? {
    do {
      try await body()
      return nil
    } catch let error as RPCError {
      return error.code
    } catch {
      return nil
    }
  }

  // MARK: - 设备作答

  @Test(arguments: [true, false])
  func deviceAnswerReachesHookAndResolvesEveryStream(allow: Bool) async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let (logA, logB) = (StreamLog(), StreamLog())
        let streams = [openStream(chat, log: logA), openStream(chat, log: logB)]
        defer { streams.forEach { $0.cancel() } }
        await eventually("两条流都拿到整串") {
          let (a, b) = (await logA.events.count, await logB.events.count)
          return a > 0 && b > 0
        }
        let hook = try postHook(world)
        await eventually("两条流都收到 prompt.shown") {
          let (a, b) = (await logA.prompts.count, await logB.prompts.count)
          return a == 1 && b == 1
        }
        let shown = try #require(await logA.prompts.first)
        #expect(await logB.prompts.first == shown)
        #expect(!shown.requestID.isEmpty)
        #expect(shown.createdAt > 0)
        #expect(shown.permission.toolName == "Bash")
        #expect(shown.permission.summary == "touch a1.txt")
        #expect(shown.permission.description_p == "建文件")

        // 缺作答载荷 → INVALID_ARGUMENT，确认仍挂着
        #expect(await code { try await answer(chat, requestId: shown.requestID, allow: nil) } == .invalidArgument)
        try await answer(chat, requestId: shown.requestID, allow: allow)

        let (status, body) = await reply(of: hook)
        #expect(status == 200)
        let decision = HcJSON.parse(Data(body.utf8))?["hookSpecificOutput"]
        #expect(decision?["hookEventName"]?.string == "PermissionRequest")
        #expect(decision?["decision"]?["behavior"]?.string == (allow ? "allow" : "deny"))
        if !allow {
          #expect(decision?["decision"]?["message"]?.string?.isEmpty == false)
        }
        await eventually("两条流都收到 prompt.resolved") {
          let (a, b) = (await logA.resolved.count, await logB.resolved.count)
          return a == 1 && b == 1
        }
        for log in [logA, logB] {
          let resolved = await log.resolved.first
          #expect(resolved?.requestID == shown.requestID)
          #expect(resolved?.outcome == .answered)
        }
        // 第二次作答：已被处理，无副作用
        #expect(await code { try await answer(chat, requestId: shown.requestID, allow: true) } == .aborted)
        #expect(await code { try await answer(chat, requestId: "nope", allow: true) } == .aborted)
        try await Task.sleep(for: .milliseconds(100))
        #expect(await logA.resolved.count == 1)
      }
    }
  }

  // MARK: - 结束信号

  @Test func hookConnectionClosedResolvesCancelled() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        hook.terminate()  // 打断：Claude 给 hook 发 SIGTERM，连接随之关闭
        await hook.exited()
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .cancelled)
        let id = try #require(await log.prompts.first?.requestID)
        #expect(await code { try await answer(chat, requestId: id, allow: true) } == .aborted)
      }
    }
  }

  @Test func toolResultInTranscriptResolvesAnsweredElsewhere() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        // 先来一条别的工具结果（不相干）：不该触发
        try base.append(toolResult(id: "toolu_other", uuid: "rx") + "\n", to: world.jsonl)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await log.resolved.isEmpty)
        // 电脑上作答：jsonl 写入 toolu_1 的 tool_result
        try base.append(toolResult(id: "toolu_1", uuid: "r1") + "\n", to: world.jsonl)
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .answeredElsewhere)
        let (status, body) = await reply(of: hook)
        #expect(status == 200)
        #expect(body.isEmpty)  // 不给 decision，hook 退出
      }
    }
  }

  @Test func hcLeavingBlockedResolvesAnsweredElsewhere() async throws {
    let trigger = FileManager.default.temporaryDirectory.appendingPathComponent("blk-\(UUID().uuidString)")
    let frames = FileManager.default.temporaryDirectory.appendingPathComponent("blk-\(UUID().uuidString).ndjson")
    let frame: HcJSON = [
      "jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "working"], "reported": true],
      ],
    ]
    try (String(decoding: frame.encoded(), as: UTF8.self) + "\n").write(to: frames, atomically: true, encoding: .utf8)
    // 会话里没有可关联的 tool_use：只能靠 hc 状态
    let lines = [base.userMsg("建个文件", "0001")]
    let env = ["FAKE_FRAMES": frames.path, "FAKE_FRAMES_WAIT_FILE": trigger.path]
    try await withWorld(lines: lines, hcEnv: env) { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        FileManager.default.createFile(atPath: trigger.path, contents: nil)  // hc：blocked → working
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .answeredElsewhere)
        #expect(await reply(of: hook).body.isEmpty)
      }
    }
  }

  @Test func pendingTimesOutAndHandsBackToTerminal() async throws {
    let options = PendingApprovals.Options(
      timeout: .milliseconds(400), resultPollInterval: .milliseconds(50), leaveBlockedGrace: .milliseconds(200)
    )
    try await withWorld(approvalOptions: options) { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        let hook = try postHook(world)
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.prompts.count == 1)
        #expect(await log.resolved.first?.outcome == .timedOut)
        #expect(await reply(of: hook).body.isEmpty)
      }
    }
  }

  // MARK: - 补推与计时

  @Test func newStreamReplaysPendingPromptRightAfterTheList() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let first = StreamLog()
        let stream = openStream(chat, log: first)
        defer { stream.cancel() }
        await eventually("整串") { await first.events.count > 0 }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await first.prompts.count == 1 }
        let shown = try #require(await first.prompts.first)

        let late = StreamLog()
        let lateStream = openStream(chat, log: late)
        defer { lateStream.cancel() }
        await eventually("新流补推") { await late.events.count >= 2 }
        let events = await late.events
        guard case .list = events.first?.kind else {
          Issue.record("首条应为整串：\(events)")
          return
        }
        #expect(events[1].prompt == shown)

        try await answer(chat, requestId: shown.requestID, allow: true)
        _ = await reply(of: hook)
        await eventually("新流也撤卡") { await late.resolved.count == 1 }
      }
    }
  }

  @Test func blockedStateSinceIsPendingCreatedAt() async throws {
    try await withWorld { world in
      try await client(world) { chat, agents in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        // 已开着的 Watch：挂起一出现就收到该终端的 updated（hc 不再变也要推）
        // 09 票：首快照到手 = 服务端已订阅（AgentsService 先 subscribe 再写快照），
        // 以它为就绪信号再 POST hook，替代固定睡 200ms
        let (readyStream, ready) = AsyncStream.makeStream(of: Void.self)
        let watched: Task<Int64, Error> = Task {
          defer { ready.finish() }  // 流提前结束/抛错时放开下面的等待，不挂死
          return try await agents.watch(request: .init(message: .init()), options: base.options) { stream in
            for try await event in stream.messages {
              if case .snapshot = event.kind { ready.yield() }
              if case .updated(let agent) = event.kind, agent.terminal == "t1" { return agent.stateSince }
            }
            return -1
          }
        }
        for await _ in readyStream { break }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        #expect(try await watched.value == shown.createdAt)
        let since: Int64 = try await agents.watch(request: .init(message: .init()), options: base.options) { stream in
          for try await event in stream.messages {
            if case .snapshot(let snap) = event.kind {
              return snap.agents.first { $0.terminal == "t1" }?.stateSince ?? -1
            }
          }
          return -1
        }
        #expect(since == shown.createdAt)
        try await answer(chat, requestId: shown.requestID, allow: true)
        _ = await reply(of: hook)
      }
    }
  }

  // MARK: - 真 hook 脚本

  /// Claude 打断时只给 hook 进程（sh）发 SIGTERM：脚本得带走 curl，连接关闭 → cancelled。
  @Test func killingHookScriptClosesConnection() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let secretFile = dir.appendingPathComponent("hook-secret")
        try Data("\(HookSecret.header): \(secret)\n".utf8).write(to: secretFile)
        let script = dir.appendingPathComponent("hook.sh")
        try PermissionHookScript.render(socketPath: world.endpoint.socketURL.path, secretPath: secretFile.path)
          .write(to: script, atomically: true, encoding: .utf8)
        let hook = try HookCall(executable: "/bin/sh", arguments: [script.path], stdin: payload(world))
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        hook.terminate()
        await hook.exited()
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .cancelled)
      }
    }
  }

  /// 读屏兜底已移除（2026-12-02）：hc 默认 blocked 但没有 hook 挂起时，不再读屏也不推任何卡片。
  @Test func blockedWithoutHookNeverPushesPrompt() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let log = StreamLog()
        let stream = openStream(chat, log: log)
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await log.prompts.isEmpty)
      }
    }
  }
}
