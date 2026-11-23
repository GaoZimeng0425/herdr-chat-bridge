import Foundation
import HerdrBridgeKit
import Testing

/// 09 票：hook 端点（鉴权 + session→终端映射）与 hook 脚本的快速失败。
/// 只从外部驱动：向端点 POST、跑生成出来的脚本；断言落在 HTTP 响应与脚本输出上。
@Suite
struct PermissionHookEndpointTests {

  actor Recorder {
    var requests: [PermissionHookRequest] = []
    func add(_ r: PermissionHookRequest) { requests.append(r) }
  }

  struct World {
    let claudeDir: URL
    let recorder = Recorder()
  }

  let secret = "0123456789abcdef0123456789abcdef"
  let sessionId = "5a1e0000-0000-0000-0000-000000000009"

  func makeWorld(pid: Int32 = 4242) throws -> World {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("claude-hook-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sessionId)]
    try pidJson.encoded().write(to: dir.appendingPathComponent("sessions/\(pid).json"))
    // 别的会话的 pid 文件：不该被误认
    let other: HcJSON = ["pid": 7, "sessionId": "other-session"]
    try other.encoded().write(to: dir.appendingPathComponent("sessions/7.json"))
    return World(claudeDir: dir)
  }

  func withEndpoint(
    world: World,
    terminals: [HcTerminal],
    secret configured: String?,
    _ body: (HookEndpoint) async throws -> Void
  ) async throws {
    let recorder = world.recorder
    let router = PermissionHookRouter(
      claudeDir: world.claudeDir,
      terminals: { terminals },
      onRequest: { await recorder.add($0) }
    )
    let endpoint = try await HookEndpoint.start(port: 0, secret: { configured }, handler: router.handle)
    do {
      try await body(endpoint)
    } catch {
      await endpoint.stop()
      throw error
    }
    await endpoint.stop()
  }

  func payload(session: String? = nil) -> Data {
    let json: HcJSON = [
      "session_id": .string(session ?? sessionId),
      "transcript_path": "/tmp/x.jsonl",
      "hook_event_name": "PermissionRequest",
      "tool_name": "Bash",
      "tool_input": ["command": "touch a1.txt", "description": "建文件"],
    ]
    return json.encoded()
  }

  func post(
    _ endpoint: HookEndpoint, body: Data, secret: String?, path: String = HookEndpoint.permissionRequestPath
  ) async throws -> (status: Int, body: Data) {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:\(endpoint.port)\(path)")!)
    request.httpMethod = "POST"
    request.httpBody = body
    if let secret { request.setValue(secret, forHTTPHeaderField: HookSecret.header) }
    let (data, response) = try await URLSession.shared.data(for: request)
    return ((response as? HTTPURLResponse)?.statusCode ?? -1, data)
  }

  func herdrTerminal(pid: Int32 = 4242, state: String = "live") -> HcTerminal {
    HcTerminal(
      address: "t1b1", state: state, status: HcStatus(app: "claude", state: "blocked"),
      foreground: HcForeground(name: "claude", pid: pid)
    )
  }

  // MARK: - 鉴权

  @Test func wrongOrMissingSecretIsRejected() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal()], secret: secret) { (endpoint: HookEndpoint) async throws in
      #expect(try await post(endpoint, body: payload(), secret: "deadbeef").status == 401)
      #expect(try await post(endpoint, body: payload(), secret: secret + "0").status == 401)
      #expect(try await post(endpoint, body: payload(), secret: nil).status == 401)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  @Test func endpointWithoutInstalledSecretRejectsEverything() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal()], secret: nil) { (endpoint: HookEndpoint) async throws in
      #expect(try await post(endpoint, body: payload(), secret: secret).status == 401)
      #expect(try await post(endpoint, body: payload(), secret: "").status == 401)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  @Test func unknownPathIs404() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [], secret: secret) { (endpoint: HookEndpoint) async throws in
      #expect(try await post(endpoint, body: payload(), secret: secret, path: "/other").status == 404)
    }
  }

  // MARK: - 映射

  @Test func mappedRequestReachesTerminalAndPassesThrough() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal()], secret: secret) { (endpoint: HookEndpoint) async throws in
      let reply = try await post(endpoint, body: payload(), secret: secret)
      #expect(reply.status == 200)
      #expect(reply.body.isEmpty)  // 本票阶段不给 decision
    }
    let requests = await world.recorder.requests
    #expect(requests.count == 1)
    #expect(requests.first?.terminal == "t1b1")
    #expect(requests.first?.pid == 4242)
    #expect(requests.first?.toolName == "Bash")
    #expect(requests.first?.toolInput["command"]?.string == "touch a1.txt")
  }

  @Test func sessionOutsideHerdrPassesThroughWithoutReporting() async throws {
    let world = try makeWorld()
    // 会话文件在，但 hc 终端表里没有这个 pid（不在 Herdr 里跑的 Claude）
    try await withEndpoint(world: world, terminals: [herdrTerminal(pid: 9999)], secret: secret) { (endpoint: HookEndpoint) async throws in
      let reply = try await post(endpoint, body: payload(), secret: secret)
      #expect(reply.status == 200)
      #expect(reply.body.isEmpty)
      // 根本没有 pid 文件的会话
      let unknown = try await post(endpoint, body: payload(session: "nobody"), secret: secret)
      #expect(unknown.status == 200)
      #expect(unknown.body.isEmpty)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  @Test func finishedTerminalIsNotATarget() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal(state: "finished")], secret: secret) { (endpoint: HookEndpoint) async throws in
      #expect(try await post(endpoint, body: payload(), secret: secret).body.isEmpty)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  @Test func malformedPayloadIsRejectedWithoutDecision() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal()], secret: secret) { (endpoint: HookEndpoint) async throws in
      let reply = try await post(endpoint, body: Data("not json".utf8), secret: secret)
      #expect(reply.status == 400)
      #expect(reply.body.isEmpty)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  // MARK: - hook 脚本（真跑 /bin/sh + curl）

  func runScript(port: Int, secretFile: URL, stdin: Data) throws -> (stdout: Data, status: Int32, seconds: Double) {
    let dir = secretFile.deletingLastPathComponent()
    let script = dir.appendingPathComponent("hook.sh")
    try PermissionHookScript.render(port: port, secretPath: secretFile.path).write(
      to: script, atomically: true, encoding: .utf8
    )
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [script.path]
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let started = Date()
    try process.run()
    input.fileHandleForWriting.write(stdin)
    try input.fileHandleForWriting.close()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (out, process.terminationStatus, Date().timeIntervalSince(started))
  }

  func tempSecretFile(_ value: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hook-script-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("hook-secret")
    try Data("\(HookSecret.header): \(value)\n".utf8).write(to: url)
    return url
  }

  @Test func scriptExitsFastWithoutDecisionWhenBridgeIsDown() async throws {
    // 先占一个端口再关掉，保证没人在听
    let endpoint = try await HookEndpoint.start(port: 0, secret: { nil }, handler: { _ in .passThrough })
    let port = endpoint.port
    await endpoint.stop()
    let result = try runScript(port: port, secretFile: try tempSecretFile(secret), stdin: payload())
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty)
    // 连接被拒是毫秒级（01 spike 实测 26ms）；阈值留给满载下 /bin/sh+curl 的 spawn 开销，
    // 仍远小于 --connect-timeout 之外的 1800s 挂死
    #expect(result.seconds < 5)
  }

  @Test func scriptRelaysResponseBodyAndAuthenticatesViaSecretFile() async throws {
    let decision = Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#.utf8)
    let endpoint = try await HookEndpoint.start(port: 0, secret: { secret }, handler: { body in
      HcJSON.parse(body)?["session_id"] == nil ? .init(status: 400) : .init(status: 200, body: decision)
    })
    let good = try runScript(port: endpoint.port, secretFile: try tempSecretFile(secret), stdin: payload())
    let bad = try runScript(port: endpoint.port, secretFile: try tempSecretFile("wrong"), stdin: payload())
    await endpoint.stop()
    #expect(good.status == 0)
    #expect(good.stdout == decision)
    #expect(bad.status == 0)
    #expect(bad.stdout.isEmpty)  // 401 → 不给 decision
  }

  @Test func scriptWithoutSecretFileExitsQuietly() throws {
    let missing = FileManager.default.temporaryDirectory
      .appendingPathComponent("hook-script-\(UUID().uuidString)/hook-secret")
    try FileManager.default.createDirectory(at: missing.deletingLastPathComponent(), withIntermediateDirectories: true)
    let result = try runScript(port: 1, secretFile: missing, stdin: payload())
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty)
  }
}
