import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 手机新建完会话立刻打开它：终端刚建出来，Claude Code 要几秒才报状态（12-26 那次是 6 秒），这期间它还不是
/// agent（或者 hc 表里还没有它）。bridge 要等它就绪，而不是当场回「不是 agent」。
@Suite
struct FreshSessionLoopbackTests {

  struct Creator: SessionCreator {
    func create(_ session: NewSession) async throws -> CreatedSession {
      CreatedSession(terminal: "t9new", space: "sp9", tab: "tb9")
    }
  }

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  func booting(_ address: String) -> HcJSON {
    ["address": .string(address), "state": "live", "status": nil, "turn": 0, "title": ""]
  }

  func statusFrame(_ address: String) -> HcJSON {
    [
      "jsonrpc": "2.0", "method": "event",
      "params": [
        "seq": 101, "terminal": .string(address), "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"], "reported": true],
      ],
    ]
  }

  func createdFrame(_ address: String) -> HcJSON {
    [
      "jsonrpc": "2.0", "method": "event",
      "params": ["seq": 100, "terminal": .string(address), "type": "created", "data": booting(address)],
    ]
  }

  /// 起全套：fake hc（`frames` 在放行后才吐）+ 真 HcChatSource + 假的新建下游。`release` 放行 frames。
  func withWorld<R: Sendable>(
    terminals: [HcJSON], frames: [HcJSON] = [], screen: String? = nil,
    wait: FreshSessionWait = FreshSessionWait(),
    _ body: (BridgeServer, _ release: @escaping @Sendable () -> Void) async throws -> R
  ) async throws -> R {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fresh-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let gate = dir.appendingPathComponent("go")
    let framesFile = dir.appendingPathComponent("frames.ndjson")
    try frames.map { String(decoding: $0.encoded(), as: UTF8.self) + "\n" }.joined()
      .write(to: framesFile, atomically: true, encoding: .utf8)
    let snapshot: HcJSON = ["seq": 99, "terminals": .array(terminals)]
    var env = [
      "FAKE_SNAPSHOT": String(decoding: snapshot.encoded(), as: UTF8.self),
      "FAKE_FRAMES": framesFile.path,
      "FAKE_FRAMES_WAIT_FILE": gate.path,
    ]
    if let screen {
      let screenFile = dir.appendingPathComponent("screen.txt")
      try screen.write(to: screenFile, atomically: true, encoding: .utf8)
      env["FAKE_SCREEN_FILE"] = screenFile.path
    }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", HcChatSourceTests.fakeHcPath],
      env: ProcessInfo.processInfo.environment.merging(env) { _, new in new },
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let agents = HcAgentSource(hc: hc)
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    let server = try await BridgeServer.start(
      agents: agents, chat: HcChatSource(hc: hc, options: .init(claudeDir: dir)),
      sessionCreator: Creator(), freshSessionWait: wait)
    do {
      let result = try await body(server) { FileManager.default.createFile(atPath: gate.path, contents: nil) }
      server.stop()
      await agents.stop()
      return result
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
  }

  /// 照手机的走法：先 CreateSession，拿回终端立刻 OpenProjected；`opened` 在开流请求发出后过一会儿执行。
  /// 返回首条是不是整串。
  func createThenOpen(
    _ server: BridgeServer, afterOpening: @escaping @Sendable () -> Void = {}
  ) async throws -> Bool {
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { grpc in
      let reply = try await Bridge_V1_AgentsService.Client(wrapping: grpc)
        .createSession(.with { $0.space = "sp9" }, options: options)
      let later = Task {
        try? await Task.sleep(for: .milliseconds(300))
        afterOpening()
      }
      defer { later.cancel() }
      return try await Bridge_V1_ChatService.Client(wrapping: grpc).openProjected(
        request: .init(message: .with { $0.terminal = reply.terminal }), options: options
      ) { stream in
        for try await event in stream.messages {
          if case .list = event.kind { return true }
          return false
        }
        return false
      }
    }
  }

  func openError(_ server: BridgeServer) async throws -> RPCError? {
    do {
      _ = try await createThenOpen(server)
      Issue.record("应返回错误")
      return nil
    } catch let error as RPCError {
      return error
    }
  }

  /// 终端在表里、还没报状态：等它报了状态就给整串。
  @Test func openingAJustCreatedSessionWaitsUntilClaudeReports() async throws {
    try await withWorld(terminals: [booting("t9new")], frames: [statusFrame("t9new")]) { server, release in
      let opened = try await createThenOpen(server, afterOpening: release)
      #expect(opened)
    }
  }

  /// hc 表里还没有这个终端：同样等。
  @Test func openingBeforeHcKnowsTheTerminalWaitsToo() async throws {
    try await withWorld(terminals: [], frames: [createdFrame("t9new"), statusFrame("t9new")]) { server, release in
      let opened = try await createThenOpen(server, afterOpening: release)
      #expect(opened)
    }
  }

  /// 一直没就绪：到点给一句人话，带上终端最后几行（claude 启动即退时，原因就在那儿）。
  @Test func neverReadyFailsWithTheLastScreenLines() async throws {
    let wait = FreshSessionWait(limit: .milliseconds(600), poll: .milliseconds(50))
    try await withWorld(
      terminals: [booting("t9new")], screen: "$ claude\nzsh: command not found: claude\n\n$ \n", wait: wait
    ) { server, _ in
      let error = try await openError(server)
      #expect(error?.code == .failedPrecondition)
      #expect(error?.message.hasPrefix("session_not_ready: ") == true, "\(error?.message ?? "")")
      #expect(error?.message.contains("command not found: claude") == true, "\(error?.message ?? "")")
    }
  }

  /// 停在信任目录的确认框：不用等到点，直接说。
  @Test func trustDialogFailsFastAndSaysWhatToDo() async throws {
    let wait = FreshSessionWait(limit: .seconds(12), poll: .milliseconds(50))
    let screen = " Accessing workspace:\n /tmp/demo\n Is this a project you created or one you trust?\n ❯ 1. Yes, I trust this folder\n"
    try await withWorld(terminals: [booting("t9new")], screen: screen, wait: wait) { server, _ in
      let began = ContinuousClock.now
      let error = try await openError(server)
      #expect(error?.message.contains("信任") == true, "\(error?.message ?? "")")
      #expect(ContinuousClock.now - began < .seconds(6))
    }
  }

  /// hc 表里始终没有它：到点说找不到。
  @Test func terminalThatNeverShowsUpSaysSo() async throws {
    let wait = FreshSessionWait(limit: .milliseconds(300), poll: .milliseconds(50))
    try await withWorld(terminals: [], wait: wait) { server, _ in
      let error = try await openError(server)
      #expect(error?.message.hasPrefix("session_not_ready: ") == true, "\(error?.message ?? "")")
      #expect(error?.message.contains("找不到") == true, "\(error?.message ?? "")")
    }
  }

  func frame(_ type: String, _ data: HcJSON) -> HcJSON {
    [
      "jsonrpc": "2.0", "method": "event",
      "params": ["seq": 101, "terminal": "t9new", "type": .string(type), "data": data],
    ]
  }

  /// claude 启动后就退出了（终端还在表里、标成结束；或干脆从表里拿掉了）：不等到点，带上最后一屏。
  @Test(arguments: ["finished", "removed"])
  func programThatExitsRightAwayFailsFast(_ how: String) async throws {
    let wait = FreshSessionWait(limit: .seconds(12), poll: .milliseconds(50))
    try await withWorld(
      terminals: [booting("t9new")], frames: [frame(how, ["exit_code": 1])],
      screen: "编的出错原因：配置读不了\n", wait: wait
    ) { server, release in
      let began = ContinuousClock.now
      do {
        _ = try await createThenOpen(server, afterOpening: release)
        Issue.record("应返回错误")
      } catch let error as RPCError {
        #expect(error.message.hasPrefix("session_not_ready: Claude Code 启动后就退出了"), "\(error.message)")
        #expect(error.message.contains("配置读不了"), "\(error.message)")
      }
      #expect(ContinuousClock.now - began < .seconds(6))
    }
  }

  /// 手机退出会话页（RPC 取消）：等待跟着停，不留一个等到点的循环。
  @Test func cancelledOpenStopsWaiting() async throws {
    let fresh = FreshSessions(wait: FreshSessionWait(limit: .seconds(12), poll: .milliseconds(20)))
    await fresh.note("t9new")
    let began = ContinuousClock.now
    await #expect(throws: RPCError.self) {
      _ = try await fresh.open(terminal: "t9new", limit: 1, source: InMemoryChatSource()) {
        ContinuousClock.now - began > .milliseconds(200)
      }
    }
    #expect(ContinuousClock.now - began < .seconds(6))
  }
}
