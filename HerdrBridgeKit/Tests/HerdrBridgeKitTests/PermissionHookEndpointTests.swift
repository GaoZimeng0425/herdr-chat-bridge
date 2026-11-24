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
      onRequest: { await recorder.add($0); return nil }
    )
    let endpoint = try await HookEndpoint.start(socketURL: tempSocket(), secret: { configured }, handler: router.handle)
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

  /// Unix 套接字路径上限 104 字节：目录名取短。
  func tempSocket() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("hs-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("hook.sock")
  }

  /// 像 hook 脚本那样经 curl --unix-socket 发请求（URLSession 不支持 Unix 套接字）。
  func post(
    _ endpoint: HookEndpoint, body: Data, secret: String?, path: String = HookEndpoint.permissionRequestPath
  ) async throws -> (status: Int, body: Data) {
    var args = ["-s", "--unix-socket", endpoint.socketURL.path, "--data-binary", "@-", "-w", "\n%{http_code}"]
    if let secret { args += ["-H", "\(HookSecret.header): \(secret)"] }
    args.append("http://localhost\(path)")
    let out = try runProcess("/usr/bin/curl", args, stdin: body).stdout
    let text = String(decoding: out, as: UTF8.self)
    guard let split = text.range(of: "\n", options: .backwards) else { return (-1, out) }
    return (Int(text[split.upperBound...]) ?? -1, Data(text[..<split.lowerBound].utf8))
  }

  func runProcess(_ exe: String, _ args: [String], stdin: Data) throws -> (stdout: Data, status: Int32, seconds: Double) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: exe)
    process.arguments = args
    let input = Pipe()
    let output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    let started = Date()
    // 子进程可以不读 stdin 就退出（快速失败路径）：写端按 fd 关掉 SIGPIPE（不依赖
    // 进程级处置——HcConnection 的全局忽略只在它启动后才生效），EPIPE 改走抛错并吞掉
    let writer = input.fileHandleForWriting
    precondition(fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1, "F_SETNOSIGPIPE 失败")
    try process.run()
    do {
      try writer.write(contentsOf: stdin)
    } catch let error as NSError where Self.isBrokenPipe(error) {
      // 子进程没读完就退出——正常路径，退出码与 stdout 照常收
    }
    try writer.close()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (out, process.terminationStatus, Date().timeIntervalSince(started))
  }

  /// Foundation 把 EPIPE 包成 NSCocoaErrorDomain 512，真因在 NSUnderlyingError。
  static func isBrokenPipe(_ error: NSError) -> Bool {
    let posix = (error.domain == NSPOSIXErrorDomain) ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
    return posix?.domain == NSPOSIXErrorDomain && posix?.code == Int(EPIPE)
  }

  func herdrTerminal(pid: Int32 = 4242, state: HcTerminalState = .live) -> HcTerminal {
    HcTerminal(
      address: "t1b1", state: state, status: HcStatus(app: "claude", state: .blocked),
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

  @Test func socketLivesInOwnerOnlyDirectory() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [], secret: secret) { (endpoint: HookEndpoint) async throws in
      let dir = endpoint.socketURL.deletingLastPathComponent().path
      let perms = try FileManager.default.attributesOfItem(atPath: dir)[.posixPermissions] as? Int
      #expect(perms == 0o700)
    }
  }

  // MARK: - 映射

  @Test func mappedRequestReachesTerminalAndPassesThrough() async throws {
    let world = try makeWorld()
    try await withEndpoint(world: world, terminals: [herdrTerminal()], secret: secret) { (endpoint: HookEndpoint) async throws in
      let reply = try await post(endpoint, body: payload(), secret: secret)
      #expect(reply.status == 200)
      #expect(reply.body.isEmpty)  // onRequest 不给 decision → 空响应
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
    try await withEndpoint(world: world, terminals: [herdrTerminal(state: .finished)], secret: secret) { (endpoint: HookEndpoint) async throws in
      #expect(try await post(endpoint, body: payload(), secret: secret).body.isEmpty)
    }
    #expect(await world.recorder.requests.isEmpty)
  }

  @Test func terminalWithoutReportedStatusIsNotATarget() async throws {
    // 与 HcTerminal.isAgent 同口径：live 但从没上报过 agent 状态的终端不当审批目标
    let world = try makeWorld()
    let bare = HcTerminal(address: "t1b1", state: .live, foreground: HcForeground(name: "claude", pid: 4242))
    try await withEndpoint(world: world, terminals: [bare], secret: secret) { (endpoint: HookEndpoint) async throws in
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

  func runScript(socket: URL, secretFile: URL, stdin: Data) throws -> (stdout: Data, status: Int32, seconds: Double) {
    let script = secretFile.deletingLastPathComponent().appendingPathComponent("hook.sh")
    try PermissionHookScript.render(socketPath: socket.path, secretPath: secretFile.path).write(
      to: script, atomically: true, encoding: .utf8
    )
    return try runProcess("/bin/sh", [script.path], stdin: stdin)
  }

  func tempSecretFile(_ value: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hook-script-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("hook-secret")
    try Data("\(HookSecret.header): \(value)\n".utf8).write(to: url)
    return url
  }

  @Test(arguments: [false, true])
  func scriptExitsFastWithoutDecisionWhenBridgeIsDown(staleSocketFile: Bool) async throws {
    // 起过再停：套接字文件被删（正常退出）；或残留一个没人听的文件（崩溃退出）
    let endpoint = try await HookEndpoint.start(socketURL: tempSocket(), secret: { nil }, handler: { _ in .passThrough })
    let socket = endpoint.socketURL
    await endpoint.stop()
    if staleSocketFile { try Data().write(to: socket) }
    let result = try runScript(socket: socket, secretFile: try tempSecretFile(secret), stdin: payload())
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty)
    // 连接被拒是毫秒级（01 spike 实测 26ms）；阈值留给满载下 /bin/sh+curl 的 spawn 开销，
    // 仍远小于 --connect-timeout 之外的 1800s 挂死
    #expect(result.seconds < 5)
  }

  @Test func scriptRelaysResponseBodyAndAuthenticatesViaSecretFile() async throws {
    let decision = Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#.utf8)
    let expected = secret
    let endpoint = try await HookEndpoint.start(socketURL: tempSocket(), secret: { expected }, handler: { body in
      HcJSON.parse(body)?["session_id"] == nil ? .init(status: 400) : .init(status: 200, body: decision)
    })
    let good = try runScript(socket: endpoint.socketURL, secretFile: try tempSecretFile(secret), stdin: payload())
    let bad = try runScript(socket: endpoint.socketURL, secretFile: try tempSecretFile("wrong"), stdin: payload())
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
    let result = try runScript(socket: missing.deletingLastPathComponent().appendingPathComponent("none.sock"),
                               secretFile: missing, stdin: payload())
    #expect(result.status == 0)
    #expect(result.stdout.isEmpty)
  }

  @Test func runProcessSurvivesChildThatExitsWithoutReadingStdin() throws {
    // 09 票回归锁（signal 6/13 崩溃族）：脚本快速失败时不读 stdin 就退出，
    // 写端撞 EPIPE。超管道缓冲（64KB）的输入让写必然撞上已退出的子进程，
    // 不靠调度时序——旧实现（不抛错的 write(_:) 抛 ObjC 异常）在此确定性崩。
    let result = try runProcess("/bin/sh", ["-c", "exit 3"], stdin: Data(count: 1 << 20))
    #expect(result.status == 3)
  }
}
