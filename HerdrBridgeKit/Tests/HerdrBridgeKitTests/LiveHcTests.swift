import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 真 hc live 集成（工单 02 验收项）——默认跳过，`HC_LIVE=1 swift test --filter LiveHcTests`
/// 才跑：对真 hc 起服务端，验证 Watch 流反映真实终端的增减与状态变化、
/// 子进程被杀后自动重连恢复。跑完在工单 comments 记录证据。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HC_LIVE"] == "1"))
struct LiveHcTests {

  static let hcBin = NSHomeDirectory() + "/.local/bin/hc"
  static let repoRoot = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/")

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(60)
    return options
  }

  /// 跑 hc CLI 拿 stdout（live 编排用）。
  func hc(_ args: String...) async throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: Self.hcBin)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return String(data: data, encoding: .utf8) ?? ""
  }

  func withLiveServer(
    _ body: (_ server: BridgeServer, _ hcClient: HcClient, _ source: HcAgentSource) async throws -> Void
  ) async throws {
    let hcClient = HcClient(
      options: .init(
        command: [Self.hcBin, "connect"],
        heartbeatTimeout: .seconds(20),
        backoffBase: .milliseconds(500),
        backoffMax: .seconds(2)
      )
    )
    let source = HcAgentSource(hc: hcClient)
    await source.start()
    let server = try await BridgeServer.start(agents: source, chat: InMemoryChatSource())
    do {
      try await body(server, hcClient, source)
    } catch {
      server.stop()
      await source.stop()
      throw error
    }
    server.stop()
    await source.stop()
  }

  /// 不断收集 Watch snapshot 事件的空间名快照（时间驱动的轮询断言用）。
  actor SpaceHistory {
    private(set) var spacesList: [[String]] = []
    func append(_ names: [String]) {
      spacesList.append(names)
    }
    var latest: [String]? {
      spacesList.last
    }
  }

  /// 收集 Watch updated 事件的 terminal → state。
  actor AgentStates {
    private(set) var states: [String: Herdr_Chat_V1_AgentState] = [:]
    func update(_ terminal: String, _ state: Herdr_Chat_V1_AgentState) {
      states[terminal] = state
    }
    func state(_ terminal: String) -> Herdr_Chat_V1_AgentState? {
      states[terminal]
    }
  }

  actor HcStateLog {
    private(set) var states: [HcState] = []
    func append(_ s: HcState) {
      states.append(s)
    }
    var all: [HcState] { states }
  }

  func watchTask(
    _ client: GRPCClient<HTTP2ClientTransport.Posix>,
    spaces: SpaceHistory? = nil,
    agentStates: AgentStates? = nil
  ) -> Task<Void, Error> {
    let agents = Herdr_Chat_V1_AgentsService.Client(wrapping: client)
    return Task {
      try await agents.watch(request: .init(message: Herdr_Chat_V1_WatchRequest()), options: options) { stream in
        for try await event in stream.messages {
          switch event.kind {
          case .snapshot(let snap):
            await spaces?.append(snap.spaces.map(\.name))
          case .updated(let agent):
            await agentStates?.update(agent.terminal, agent.state)
          case .gone:
            break
          case nil:
            break
          }
        }
      }
    }
  }

  /// 轮询直到条件成立或超时（秒）。
  func waitUntil(
    _ timeout: Duration = .seconds(30),
    _ condition: () async -> Bool
  ) async throws -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if await condition() { return true }
      try await Task.sleep(for: .milliseconds(300))
    }
    return await condition()
  }

  /// 轮询 hc ls 直到名字出现或超时。
  func waitForAddress(named name: String, timeout: Duration = .seconds(30)) async throws -> String? {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if let address = try await address(named: name) { return address }
      try await Task.sleep(for: .milliseconds(300))
    }
    return try await address(named: name)
  }

  /// hc ls --json 里按 name 找终端地址。
  func address(named name: String) async throws -> String? {
    let out = try await hc("ls", "--json")
    guard let data = out.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let terminals = json["terminals"] as? [[String: Any]]
    else { return nil }
    for terminal in terminals {
      if terminal["name"] as? String == name {
        return terminal["address"] as? String
      }
    }
    return nil
  }

  // MARK: - 验收 1：Watch 反映真实终端的增减

  @Test func watchReflectsRealTerminalLifecycle() async throws {
    try await withLiveServer { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let spaces = SpaceHistory()
        let watching = watchTask(grpc, spaces: spaces)
        defer { watching.cancel() }

        // 首条快照必到
        #expect(try await waitUntil { await spaces.latest != nil })

        // 起一个带独立 where 的探针终端 → 空间 SWIFT02 出现在快照里
        _ = try await hc("run", "--bg", "--name", "swift02probe", "--cwd", "/tmp", "sleep", "120")
        let probe = try await waitForAddress(named: "swift02probe")
        #expect(probe != nil)
        try await hc("label", probe!, "where=SWIFT02 / 1")
        #expect(try await waitUntil { await spaces.latest?.contains("SWIFT02") ?? false })

        // 杀掉 → 空间从快照里消失
        try await hc("kill", probe!)
        #expect(try await waitUntil { !(await spaces.latest?.contains("SWIFT02") ?? true) })
      }
    }
  }

  // MARK: - 验收 2：Watch 反映真实 agent 状态变化

  @Test func watchReflectsRealAgentStatusChanges() async throws {
    try await withLiveServer { server, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let states = AgentStates()
        let watching = watchTask(grpc, agentStates: states)
        defer { watching.cancel() }

        // 真 claude（交互模式才上报 OSC 状态；本仓库目录已信任）
        _ = try await hc(
          "run", "--bg", "--name", "swift02claude", "--cwd", Self.repoRoot,
          NSHomeDirectory() + "/.bun/bin/claude"
        )
        let claude = try await waitForAddress(named: "swift02claude", timeout: .seconds(20))
        #expect(claude != nil)
        defer { Task { try? await self.hc("kill", claude ?? "") } }

        // claude 就绪后上报 idle（期间可能路过 working/初始化，等出已知状态即可）
        let gotState = try await waitUntil(.seconds(90)) {
          let state = await states.state(claude ?? "")
          return state != nil && state != .unspecified
        }
        let state = await states.state(claude ?? "")
        #expect(gotState)
        #expect(state == .idle || state == .working || state == .done || state == .blocked || state == .error)
      }
    }
  }

  // MARK: - 验收 3：子进程被杀后自动重连、流恢复

  @Test func killedChildrenReconnectAndStreamRecovers() async throws {
    try await withLiveServer { server, hcClient, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { grpc in
        let spaces = SpaceHistory()
        let watching = watchTask(grpc, spaces: spaces)
        defer { watching.cancel() }
        #expect(try await waitUntil { await spaces.latest != nil })
        let snapshotsBefore = await spaces.spacesList.count

        let stateLog = HcStateLog()
        await hcClient.onHcState { state in
          Task { await stateLog.append(state) }
        }

        // 杀掉两条 hc connect 子进程（只杀自己的，-9 模拟暴毙）
        let pids = await hcClient.childPIDs()
        #expect(pids.count == 2)
        for pid in pids {
          let kill = Process()
          kill.executableURL = URL(fileURLWithPath: "/bin/kill")
          kill.arguments = ["-9", String(pid)]
          try kill.run()
        }

        // 监督循环：down → 退避 → 重连 → up，重订阅后 Watch 流重推快照
        #expect(try await waitUntil(.seconds(30)) {
          let all = await stateLog.all
          guard let firstDown = all.firstIndex(of: .down), let lastUp = all.lastIndex(of: .up) else {
            return false
          }
          return lastUp > firstDown
        })
        let terminals = await hcClient.terminals()
        #expect(!terminals.isEmpty)  // 表已恢复
        #expect(try await waitUntil { await spaces.spacesList.count > snapshotsBefore })
      }
    }
  }
}
