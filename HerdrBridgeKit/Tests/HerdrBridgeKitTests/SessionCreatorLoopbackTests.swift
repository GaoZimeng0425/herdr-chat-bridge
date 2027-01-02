import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// CreateSession 的回环测试（new-space-and-session 01）：真 server + 假的 ``SessionCreator``。
/// 断言下游收到的 NewSession、客户端拿到的回复或状态码与 message 前缀、~ 展开与长度上限、
/// 一次请求只调一次下游（不重复起进程）、每次新建一行日志。
@Suite
struct SessionCreatorLoopbackTests {

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  /// 假下游：记下收到的 NewSession，按脚本回成功或抛错。
  final class FakeCreator: SessionCreator, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [NewSession] = []
    var script: @Sendable (NewSession) -> Result<CreatedSession, SessionCreatorError> = { _ in
      .success(CreatedSession(terminal: "t9new", space: "sp-new", tab: "tb-new"))
    }

    func create(_ session: NewSession) async throws -> CreatedSession {
      note(session)
      switch script(session) {
      case .success(let created): return created
      case .failure(let error): throw error
      }
    }

    /// async 上下文里 NSLock.lock() 不可用：记账走这两个同步方法（StubAdapter 同款）。
    private func note(_ session: NewSession) {
      lock.lock()
      received.append(session)
      lock.unlock()
    }

    /// 按调用先后记下的 NewSession。
    var calls: [NewSession] {
      lock.lock()
      defer { lock.unlock() }
      return received
    }
  }

  // MARK: - 夹具

  func describe(_ session: NewSession) -> String {
    switch session {
    case .inSpace(let id): return "inSpace(\(id))"
    case .newSpace(let folder, let name): return "newSpace(\(folder), \(name))"
    }
  }

  func withServer<R: Sendable>(
    creator: (any SessionCreator)?,
    _ body: (BridgeServer, LogBox) async throws -> R
  ) async throws -> R {
    let log = LogBox()
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(), chat: InMemoryChatSource(),
      sessionCreator: creator, sessionLog: { log.record($0) })
    do {
      let result = try await body(server, log)
      server.stop()
      return result
    } catch {
      server.stop()
      throw error
    }
  }

  func createSession(
    _ server: BridgeServer,
    _ build: (inout Bridge_V1_CreateSessionRequest) -> Void
  ) async throws -> Bridge_V1_CreateSessionReply {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
    ) { grpc in
      try await Bridge_V1_AgentsService.Client(wrapping: grpc)
        .createSession(.with(build), options: options)
    }
  }

  /// 打一次请求并交回 RPC 错误（不该成功时用）。
  func createSessionError(
    _ server: BridgeServer,
    _ build: (inout Bridge_V1_CreateSessionRequest) -> Void
  ) async throws -> RPCError {
    do {
      _ = try await createSession(server, build)
      Issue.record("应返回错误")
      throw RPCError(code: .internalError, message: "占位")
    } catch let error as RPCError {
      return error
    }
  }

  // MARK: - 成功

  @Test func existingSpaceReachesTheCreatorAndRepliesWithTheAddress() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      let reply = try await createSession(server) { $0.space = "sp9" }
      #expect(reply.terminal == "t9new")
      #expect(reply.space == "sp-new")
      #expect(reply.tab == "tb-new")
      #expect(fake.calls.map(describe) == ["inSpace(sp9)"])
    }
  }

  /// 新空间：目录以 ~ 开头由 bridge 展开成绝对路径再交给下游。
  @Test func newSpaceExpandsTilde() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      _ = try await createSession(server) {
        $0.newSpace = .with { $0.folder = "~/Documents/新项目"; $0.name = "新项目" }
      }
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      #expect(fake.calls.map(describe) == ["newSpace(\(home)/Documents/新项目, 新项目)"])
    }
  }

  /// 空白先去掉：目录与名字 trim 后交给下游。
  @Test func trimsFolderAndNameBeforeHandingDown() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      _ = try await createSession(server) {
        $0.newSpace = .with { $0.folder = " /tmp/proj "; $0.name = " 名字 " }
      }
      #expect(fake.calls.map(describe) == ["newSpace(/tmp/proj, 名字)"])
    }
  }

  // MARK: - 旧手机

  /// 旧手机还带着已删掉的第一句（3 号字段，现已 reserved）来请求：忽略它，会话照建，超长也不拒、不进下游与日志。
  @Test func retiredFirstMessageFromAnOldPhoneIsIgnored() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, log in
      for sentence in ["旧手机的话", String(repeating: "x", count: 20_001)] {
        let text = Array(sentence.utf8)
        var length = text.count
        var bytes: [UInt8] = [0x0A, 3] + Array("sp9".utf8) + [0x1A]  // 1 号 space，3 号旧字段
        while length >= 0x80 {
          bytes.append(UInt8(length & 0x7F | 0x80))
          length >>= 7
        }
        bytes += [UInt8(length)] + text
        let old = try Bridge_V1_CreateSessionRequest(serializedBytes: bytes)
        let reply = try await createSession(server) { $0 = old }
        #expect(reply.terminal == "t9new")
      }
      #expect(fake.calls.count == 2)
      for seen in fake.calls.map({ String(describing: $0) }) + log.lines {
        #expect(!seen.contains("旧手机的话") && !seen.contains("xxxx"), "旧字段不往下传：\(seen.prefix(80))")
      }
    }
  }

  // MARK: - 没配 Herdr

  @Test func missingCreatorIsFailedPreconditionWithoutCallingAnything() async throws {
    try await withServer(creator: nil) { server, _ in
      let error = try await createSessionError(server) { $0.space = "sp9" }
      #expect(error.code == .failedPrecondition)
      #expect(error.message.hasPrefix("create_session_failed: "), "实际：\(error.message)")
      #expect(error.message.contains("没有配 Herdr"))
    }
  }

  // MARK: - 失败一律 FAILED_PRECONDITION 且前缀一致

  /// SessionCreatorError 的每种都映射 FAILED_PRECONDITION，message = 前缀 + 人话原因。
  @Test func creatorErrorsMapToFailedPreconditionWithThePrefix() async throws {
    let errors: [SessionCreatorError] = [
      .notInstalled,
      .herdrNotRunning(detail: "套接字没人听"),
      .failed(detail: "no such folder"),
      .timedOut,
    ]
    for failure in errors {
      let fake = FakeCreator()
      fake.script = { _ in .failure(failure) }
      try await withServer(creator: fake) { server, _ in
        let error = try await createSessionError(server) { $0.space = "sp9" }
        #expect(error.code == .failedPrecondition, "\(failure) → 实际 \(error.code)")
        #expect(
          error.message == "create_session_failed: \(failure)",
          "\(failure) → 实际 \(error.message)")
        #expect(await fake.calls.count == 1, "一次请求只调一次下游，不重复起进程")
      }
    }
  }

  // MARK: - 参数校验（INVALID_ARGUMENT）

  @Test func noPlaceSelectedIsInvalidArgument() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      let error = try await createSessionError(server) { _ in }
      #expect(error.code == .invalidArgument)
      #expect(await fake.calls.isEmpty, "参数不合法不打到下游")
    }
  }

  /// 选了现有空间但身份是空的（或只有空白）：不合法（空的身份往下传，Herdr 可能当成「当前选中的空间」）。
  @Test func emptySpaceIdIsInvalidArgument() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      for id in ["", "  "] {
        let error = try await createSessionError(server) { $0.space = id }
        #expect(error.code == .invalidArgument, "身份 \(id.debugDescription) → 实际 \(error.code)")
      }
      #expect(await fake.calls.isEmpty, "空的身份不打到下游")
    }
  }

  /// 新空间目录：空、或不以 / 与 ~ 开头都不合法。
  @Test func folderMustBeEmptyOnlyAsAbsolutePathOrTilde() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      for folder in ["", "   ", "relative/path", "C:\\tmp"] {
        let error = try await createSessionError(server) {
          $0.newSpace = .with { $0.folder = folder }
        }
        #expect(error.code == .invalidArgument, "folder=\(folder) → 实际 \(error.code)")
      }
      #expect(await fake.calls.isEmpty)
    }
  }

  @Test func oversizedFieldsAreInvalidArgument() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      // 名字 > 200
      var error = try await createSessionError(server) {
        $0.newSpace = .with { $0.folder = "/tmp"; $0.name = String(repeating: "名", count: 201) }
      }
      #expect(error.code == .invalidArgument)
      // 目录 > 4096
      error = try await createSessionError(server) {
        $0.newSpace = .with { $0.folder = "/" + String(repeating: "d", count: 4096) }
      }
      #expect(error.code == .invalidArgument)
      #expect(await fake.calls.isEmpty)
    }
  }

  /// 上限的边界值放行。
  @Test func limitsAtTheBoundaryAreAccepted() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, _ in
      _ = try await createSession(server) {
        $0.newSpace = .with {
          $0.folder = "/" + String(repeating: "d", count: 4095)
          $0.name = String(repeating: "名", count: 200)
        }
      }
      #expect(await fake.calls.count == 1)
    }
  }

  // MARK: - 日志

  @Test func eachAttemptLogsOneLine() async throws {
    let fake = FakeCreator()
    try await withServer(creator: fake) { server, log in
      _ = try await createSession(server) { $0.space = "sp9" }
      _ = try await createSession(server) {
        $0.newSpace = .with { $0.folder = "/tmp/proj"; $0.name = "新项目" }
      }
      fake.script = { _ in .failure(.timedOut) }
      _ = try await createSessionError(server) { $0.space = "sp9" }
      let lines = log.lines
      #expect(lines.count == 3, "每次新建一行：\(lines)")
      #expect(lines[0].contains("sp9") && lines[0].contains("t9new"), "成功行带位置与结果终端：\(lines[0])")
      #expect(lines[1].contains("/tmp/proj"), "新空间行带目录：\(lines[1])")
      #expect(lines[2].contains("超时") || lines[2].contains("timedOut"), "失败行带原因：\(lines[2])")
    }
  }
}
