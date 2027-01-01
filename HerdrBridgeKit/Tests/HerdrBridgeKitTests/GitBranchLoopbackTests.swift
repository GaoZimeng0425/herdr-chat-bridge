import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// session-info 01 主缝测试：fake hc + 临时目录里造的 .git 形态 → 真实 gRPC 客户端收到的 Agent.branch。
/// bridge 不跑 git：从会话 cwd 往上找 .git，目录读 HEAD，文件跟 gitdir: 指向读 HEAD。
@Suite
struct GitBranchLoopbackTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  /// 临时目录里的几种仓库形态。
  struct Repos {
    let root: URL
    var mainRepo: URL { root.appendingPathComponent("main-repo") }
    var deepInMain: URL { mainRepo.appendingPathComponent("src/deep/er") }
    var worktree: URL { root.appendingPathComponent("wt-feature") }
    var submodule: URL { mainRepo.appendingPathComponent("vendor/mod") }
    var detached: URL { root.appendingPathComponent("detached-repo") }
    var plain: URL { root.appendingPathComponent("not-a-repo/inner") }
    /// 主仓库里一层无权限目录下的会话目录：读不了 → 空，不得越过它报外层仓库的分支
    var locked: URL { mainRepo.appendingPathComponent("locked") }
    var insideLocked: URL { locked.appendingPathComponent("inner") }
    var mainHead: URL { mainRepo.appendingPathComponent(".git/HEAD") }
  }

  func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
  }

  func mkdir(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  func makeRepos() throws -> Repos {
    let repos = Repos(root: FileManager.default.temporaryDirectory
      .appendingPathComponent("git-branch-\(UUID().uuidString)"))
    // 主仓库：.git 目录，HEAD 指向 main；会话 cwd 在三层子目录里
    try write("ref: refs/heads/main\n", to: repos.mainHead)
    try mkdir(repos.deepInMain)
    // worktree：.git 是文件，绝对路径 gitdir 指向主仓库 .git/worktrees/<名>
    let wtGitDir = repos.mainRepo.appendingPathComponent(".git/worktrees/wt-feature")
    try write("ref: refs/heads/feature/si-01-git-branch\n", to: wtGitDir.appendingPathComponent("HEAD"))
    try write("gitdir: \(wtGitDir.path)\n", to: repos.worktree.appendingPathComponent(".git"))
    // 子模块：.git 是文件，相对路径 gitdir（相对 .git 文件所在目录）
    try write("ref: refs/heads/dev\n", to: repos.mainRepo.appendingPathComponent(".git/modules/mod/HEAD"))
    try write("gitdir: ../../.git/modules/mod\n", to: repos.submodule.appendingPathComponent(".git"))
    // 分离 HEAD：裸提交号 → 前 7 位
    try write("0123456789abcdef0123456789abcdef01234567\n", to: repos.detached.appendingPathComponent(".git/HEAD"))
    // 非仓库
    try mkdir(repos.plain)
    // 读不了：主仓库里一层 000 目录
    try mkdir(repos.insideLocked)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: repos.locked.path)
    return repos
  }

  func agentTerm(_ address: String, cwd: String) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string("working")]),
      "status_ms": .number(1000), "turn": .number(1), "title": .string("题-\(address)"),
      "labels": .object(["where": .string("BRIDGE / 1")]),
      "parent": .null,
      "foreground": .object(["pid": .number(9_999_000), "name": .string("claude"), "cwd": .string(cwd)]),
    ])
  }

  func plainChild(_ address: String, parent: String, cwd: String) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"), "status": .null, "turn": .number(0),
      "labels": .object(["where": .string("BRIDGE / 1")]),
      "parent": .string(parent), "name": .string("build"),
      "foreground": .object(["name": .string("swift"), "cwd": .string(cwd)]),
    ])
  }

  @Test func snapshotCarriesBranchForEachRepoShapeAndEventsRecompute() async throws {
    let repos = try makeRepos()
    let claudeDir = repos.root.appendingPathComponent("claude")
    try mkdir(claudeDir.appendingPathComponent("sessions"))

    let frames: [HcJSON] = [
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t-main", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ]
    let framesPath = repos.root.appendingPathComponent("frames.ndjson").path
    try (frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n")
      .write(toFile: framesPath, atomically: true, encoding: .utf8)
    let gate = FrameGate()

    let snapshot: HcJSON = [
      "seq": .number(100),
      "terminals": [
        agentTerm("t-main", cwd: repos.deepInMain.path),
        agentTerm("t-wt", cwd: repos.worktree.path),
        agentTerm("t-sub", cwd: repos.submodule.path),
        agentTerm("t-detached", cwd: repos.detached.path),
        agentTerm("t-plain", cwd: repos.plain.path),
        agentTerm("t-gone-dir", cwd: repos.root.appendingPathComponent("missing").path),
        agentTerm("t-locked", cwd: repos.insideLocked.path),
        plainChild("c-build", parent: "t-main", cwd: repos.mainRepo.path),
      ],
    ]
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
        let (snap, updatedMain) = try await watch.watch(.init(), options: options) {
          stream -> (Bridge_V1_AgentSnapshot?, Bridge_V1_Agent?) in
          var snap: Bridge_V1_AgentSnapshot?
          for try await event in stream.messages {
            switch event.kind {
            case .snapshot(let s) where snap == nil:
              snap = s
              // Mac 上切分支 → 下一次该会话有动静（hc 事件）时重算
              try "ref: refs/heads/feature/after-switch\n".write(
                to: repos.mainHead, atomically: true, encoding: .utf8)
              gate.open()
            case .updated(let a) where a.terminal == "t-main":
              return (snap, a)
            default:
              break
            }
          }
          return (snap, nil)
        }

        let branch = { (id: String) in snap?.agents.first { $0.terminal == id }?.branch }
        #expect(branch("t-main") == "main")
        #expect(branch("t-wt") == "feature/si-01-git-branch")
        #expect(branch("t-sub") == "dev")
        #expect(branch("t-detached") == "0123456")
        #expect(branch("t-plain") == "")
        #expect(branch("t-gone-dir") == "")
        #expect(branch("t-locked") == "")
        // 非 agent 子终端不显示第三行，不读分支
        #expect(branch("c-build") == "")
        #expect(updatedMain?.branch == "feature/after-switch")
      }
      server.stop()
      await agents.stop()
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repos.locked.path)
    } catch {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repos.locked.path)
      server.stop()
      await agents.stop()
      throw error
    }
  }

  /// 会话实际所在的目录以 Claude 自己的进程文件为准：终端登记的是它打开时的目录，之后在别的项目里起 Claude 就对不上。
  /// 进程文件没写目录、或写的不是绝对路径时退回终端登记的那个。
  @Test(arguments: [true, false])
  func sessionDirectoryComesFromClaudeProcessFile(recorded: Bool) async throws {
    let repos = try makeRepos()
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: repos.locked.path)
      try? FileManager.default.removeItem(at: repos.root)
    }
    let claudeDir = repos.root.appendingPathComponent("claude")
    let cwd = recorded ? repos.worktree.path : "不是路径"
    try write(
      #"{"pid":9999000,"sessionId":"s1","cwd":"\#(cwd)"}"#,
      to: claudeDir.appendingPathComponent("sessions/9999000.json"))
    let base = HcAgentSourceTests()
    let env = base.snapshotEnv([agentTerm("t1", cwd: repos.mainRepo.path)])
    let agent = try await base.withSource(env: env, claudeDir: claudeDir) { source in
      await source.snapshot().agents.first
    }
    #expect(agent?.cwd == (recorded ? repos.worktree.path : repos.mainRepo.path))
    #expect(agent?.branch == (recorded ? "feature/si-01-git-branch" : "main"))
  }
}
