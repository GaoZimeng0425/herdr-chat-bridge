import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 关标签页的回环测试：真 server + 真 HerdrAppTabCloser + 假的 herdr-app 脚本（记下每次收到的参数）。
/// 不碰真的 Herdr。
@Suite
struct TabCloserLoopbackTests {

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  static let twoTabs = """
    {"spaces":[{"name":"演示","tabs":[
      {"id":"tbA","name":"1","terminals":[
        {"terminal":"t1","app":"claude-code","status":"working","sub_agents":[{"terminal":"t1s"}]},
        {"terminal":"t2","app":null,"status":null,"sub_agents":[]}]},
      {"id":"tbB","name":"2","terminals":[{"terminal":"t3","app":null,"status":null,"sub_agents":[]}]}]}]}
    """

  /// 假 herdr-app：`ls` 吐 `ls.json`（先跑 `beforeLs`），别的命令先跑 `beforeReply`、再照 `reply`/`code` 回；
  /// 参数逐行记进 `argv.log`。脚本在自己的目录里跑。`socket` 缺省是没人听的路径（=「Herdr 没开」）。
  func withFake<R: Sendable>(
    ls: String = twoTabs, reply: String = "{}", code: Int = 0, beforeLs: String = ":", beforeReply: String = ":",
    socket: String? = nil, timeout: Duration = .seconds(5),
    _ body: (BridgeServer, _ calls: () -> [String], _ setLs: (String) throws -> Void) async throws -> R
  ) async throws -> R {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tab-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let lsFile = dir.appendingPathComponent("ls.json")
    let argv = dir.appendingPathComponent("argv.log")
    try ls.write(to: lsFile, atomically: true, encoding: .utf8)
    let exe = dir.appendingPathComponent("herdr-app")
    try """
      #!/bin/sh
      cd '\(dir.path)'
      echo "$*" >> '\(argv.path)'
      if [ "$1" = ls ]; then \(beforeLs); cat '\(lsFile.path)'; exit 0; fi
      \(beforeReply)
      echo '\(reply)'
      exit \(code)
      """.write(to: exe, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(), chat: InMemoryChatSource(),
      tabCloser: HerdrAppTabCloser(
        executable: exe.path, socketPath: socket ?? dir.appendingPathComponent("no.sock").path, timeout: timeout))
    defer { server.stop() }
    return try await body(
      server,
      { ((try? String(contentsOf: argv, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) },
      { try $0.write(to: lsFile, atomically: true, encoding: .utf8) })
  }

  func withAgents<R: Sendable>(
    _ server: BridgeServer,
    _ body: @Sendable @escaping (Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    try await withGRPCClient(
      transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { try await body(Bridge_V1_AgentsService.Client(wrapping: $0)) }
  }

  func inspect(_ server: BridgeServer, _ terminal: String) async throws -> Bridge_V1_TabInfo {
    try await withAgents(server) { try await $0.inspectTab(.with { $0.terminal = terminal }, options: options) }
  }

  func close(_ server: BridgeServer, _ terminal: String, _ info: Bridge_V1_TabInfo) async throws {
    _ = try await withAgents(server) {
      try await $0.closeTab(
        .with {
          $0.terminal = terminal
          $0.tab = info.tab
          $0.terminals = info.terminals.map(\.terminal)
          $0.closesSpace = info.closesSpace
        }, options: options)
    }
  }

  func failure(_ body: () async throws -> Void) async -> RPCError? {
    do {
      try await body()
      Issue.record("应返回错误")
      return nil
    } catch let error as RPCError {
      return error
    } catch {
      Issue.record("应是 RPCError：\(error)")
      return nil
    }
  }

  @Test func inspectSaysWhatTheTabHolds() async throws {
    try await withFake { server, _, _ in
      let info = try await inspect(server, "t1")
      #expect(info.tab == "tbA")
      #expect(info.spaceName == "演示")
      #expect(info.terminals.map(\.terminal) == ["t1", "t2"])
      #expect(info.terminals.map(\.app) == ["claude-code", ""])
      #expect(info.terminals.first?.status == "working")
      #expect(info.subAgents == 1)
      #expect(!info.closesSpace)
    }
  }

  /// 关的命令带着那个标签页的 id——省了 id，Herdr 会关掉 Mac 上当前那个。
  @Test func closeNamesTheTabExplicitly() async throws {
    try await withFake { server, calls, _ in
      try await close(server, "t3", try await inspect(server, "t3"))
      #expect(calls().last == #"do tab.close {"confirmed":true,"id":"tbB"}"#, "\(calls())")
    }
  }

  @Test func lastTabInTheSpaceIsFlagged() async throws {
    let one = #"{"spaces":[{"name":"独","tabs":[{"id":"tbZ","name":"1","terminals":[{"terminal":"t9","sub_agents":[]}]}]}]}"#
    try await withFake(ls: one) { server, _, _ in
      let info = try await inspect(server, "t9")
      #expect(info.closesSpace)
    }
  }

  @Test func unknownTerminalAndSubAgentHaveNoTabAndNothingIsClosed() async throws {
    try await withFake { server, calls, _ in
      for (terminal, word) in [("nope", "找不到"), ("t1s", "子任务")] {
        let error = await failure { _ = try await inspect(server, terminal) }
        #expect(error?.code == .notFound)
        #expect(error?.message.contains(word) == true, "\(error?.message ?? "")")
      }
      var info = Bridge_V1_TabInfo()
      info.tab = "tbA"
      _ = await failure { try await close(server, "nope", info) }
      #expect(!calls().contains { $0.hasPrefix("do ") })
    }
  }

  @Test func emptyTabIdNeverReachesHerdr() async throws {
    try await withFake { server, calls, _ in
      let error = await failure { try await close(server, "t1", Bridge_V1_TabInfo()) }
      #expect(error?.code == .invalidArgument)
      #expect(calls().isEmpty)
    }
  }

  /// 确认之后标签页变了（多分了一格、成了最后一个）：不关。
  @Test func changedTabIsNotClosed() async throws {
    try await withFake { server, calls, setLs in
      let info = try await inspect(server, "t3")
      try setLs(#"{"spaces":[{"name":"演示","tabs":[{"id":"tbB","name":"2","terminals":[{"terminal":"t3","sub_agents":[]}]}]}]}"#)
      let error = await failure { try await close(server, "t3", info) }
      #expect(error?.message.hasPrefix("tab_changed: ") == true, "\(error?.message ?? "")")
      #expect(!calls().contains { $0.hasPrefix("do ") })
    }
  }

  /// 确认之后换了一个终端、数目没变：里面有你没见过的，不关。
  @Test func swappedTerminalIsNotClosed() async throws {
    try await withFake { server, calls, setLs in
      let info = try await inspect(server, "t1")
      try setLs(Self.twoTabs.replacingOccurrences(of: #""terminal":"t2""#, with: #""terminal":"t7""#))
      let error = await failure { try await close(server, "t1", info) }
      #expect(error?.message.hasPrefix("tab_changed: ") == true, "\(error?.message ?? "")")
      #expect(!calls().contains { $0.hasPrefix("do ") })
    }
  }

  @Test func herdrErrorComesBackWithItsReason() async throws {
    let sockets = HerdrAppSessionCreatorTests()
    let path = sockets.listeningPath()
    let stopListening = try sockets.listeningSocket(at: path)
    defer { stopListening() }
    try await withFake(reply: #"{"error":"编的原因"}"#, code: 1, socket: path) { server, _, _ in
      let info = try await inspect(server, "t3")
      let error = await failure { try await close(server, "t3", info) }
      #expect(error?.code == .failedPrecondition)
      #expect(error?.message == "close_tab_failed: Herdr 没能关掉（编的原因）")
    }
  }

  @Test func herdrNotRunningSaysSo() async throws {
    try await withFake(code: 1) { server, _, _ in
      let info = try await inspect(server, "t3")
      let error = await failure { try await close(server, "t3", info) }
      #expect(error?.message == "close_tab_failed: Mac 上的 Herdr 没开")
    }
  }

  /// 关的命令没等到回复：再查一遍，标签页确实没了就算关成。
  @Test func timedOutCloseCountsWhenTheTabIsGone() async throws {
    let gone = #"echo '{"spaces":[]}' > ls.json; exec sleep 20"#
    try await withFake(beforeReply: gone, timeout: .milliseconds(1500)) { server, _, _ in
      try await close(server, "t3", try await inspect(server, "t3"))
    }
  }

  /// 还在：说不准关没关，不说「没关成」。
  @Test func timedOutCloseThatCannotBeConfirmedSaysSo() async throws {
    try await withFake(beforeReply: "exec sleep 20", timeout: .milliseconds(1500)) { server, _, _ in
      let info = try await inspect(server, "t3")
      let error = await failure { try await close(server, "t3", info) }
      #expect(error?.code == .unavailable)
      #expect(error?.message.hasPrefix("close_tab_unconfirmed: ") == true, "\(error?.message ?? "")")
    }
  }

  /// 查的那一步就超时：还没动手，话要说死。
  @Test func timedOutInspectClosesNothing() async throws {
    try await withFake(beforeLs: "exec sleep 20", timeout: .milliseconds(1500)) { server, calls, _ in
      let info = Bridge_V1_TabInfo.with { $0.tab = "tbB" }
      let error = await failure { try await close(server, "t3", info) }
      #expect(error?.message == "close_tab_failed: Herdr 超过限时没回复，什么都没关")
      #expect(!calls().contains { $0.hasPrefix("do ") })
    }
  }
}
