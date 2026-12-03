import Foundation
import Testing
@testable import HerdrChatClient

/// 07 票 live 对拍：手机端将走的 **BridgeClientService 全链路**对已部署的
/// mac app（/Applications 单进程版，监听 Tailscale 地址）验证——鉴权 token、
/// Watch 快照、真 agent 会话 Open 快照、History unary。默认跳过；
/// `APP_LIVE=1 swift test --filter LiveClientTests` 才跑（与 LiveAppTests 同门）。
/// 写路径（send/interrupt）的服务端真 hc 链路已由 LiveChatTests（04 票）钉住，
/// 客户端侧 send/流式回声的组合在 RecoveryDisciplineTests 的 loopback 全链路
/// 钉住；此处不重放（不动用户真实会话）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["APP_LIVE"] == "1"))
struct LiveClientTests {

  /// 部署机的连接参数（与 LiveAppTests 同源：缺省 Tailscale IP + 7790）。
  static var target: String {
    ProcessInfo.processInfo.environment["APP_TARGET"] ?? "100.119.43.15:7790"
  }

  static var token: String {
    let path = NSString(string: "~/.config/herdr-chat-bridge/token").expandingTildeInPath
    return (try? String(contentsOfFile: path, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  actor Recorder {
    var agents: [Agent] = []
    var spaces: [Space] = []
    var states: [BridgeState] = []
    var chatSnapshots: [(terminal: String, count: Int, more: Bool)] = []
    func apply(_ e: BridgeEvent) {
      switch e {
      case .agentsSnapshot(let a, let s): agents = a; spaces = s
      case .chatSnapshot(let t, let m, let more, _): chatSnapshots.append((t, m.count, more))
      default: break
      }
    }
    func addState(_ s: BridgeState) { states.append(s) }
  }

  @Test func fullChainWatchOpenHistory() async throws {
    let parsed = try #require(parseTarget(Self.target))
    #expect(!Self.token.isEmpty, "读不到 token（~/.config/herdr-chat-bridge/token）")

    let rec = Recorder()
    let service = BridgeClientService(
      onEvent: { e in await rec.apply(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: parsed.host, port: parsed.port, token: Self.token)
    defer { Task { await service.disconnect() } }

    // ① Watch：鉴权过 + 全量快照到达 + 状态到 ready
    try await until("Watch 快照") {
      await !rec.agents.isEmpty
    }
    let states = await rec.states
    #expect(states.contains(.ready))

    // ② 真会话 Open：挑一个有 transcript 的 agent 打开（只读）
    let terminal = await rec.agents.first(where: { $0.state != nil })?.terminal
    if let terminal {
      let openTask = Task { try await service.openSession(terminal: terminal) }
      defer { openTask.cancel() }
      try await until("会话快照") {
        await rec.chatSnapshots.contains { $0.terminal == terminal }
      }
      // ③ History unary（真 deadline）——只在快照非空的会话上跑
      //（无 transcript 的终端服务端按「会话未打开」拒，是业务档不是故障）
      if await rec.chatSnapshots.contains(where: { $0.terminal == terminal && $0.count > 0 }) {
        let page = try await service.history(terminal: terminal, before: "")
        guard case .historyPage = page else {
          Issue.record("history 应返回 HistoryPage")
          return
        }
      } else {
        print("LIVE-CLIENT 会话无消息，History 段跳过（Open 快照已到）")
      }
    } else {
      print("LIVE-CLIENT 当前无带 transcript 的 agent，Open/History 段跳过（Watch 段已过）")
    }

    // ④ keepalive 无 GOAWAY：挂 120s（覆盖 8 轮客户端 15s keepalive + 4 轮
    //    服务端 30s ping，与 06 票同窗），首个 ready 之后状态不得回落（churn 的宏观症状）
    try await Task.sleep(for: .seconds(120))
    let allStates = await rec.states
    let afterReady = allStates.drop(while: { $0 != .ready }).dropFirst()
    #expect(afterReady.allSatisfy { $0 == .ready }, "120s 观察窗内不应有断连/重连：\(allStates)")
    let agents = await rec.agents
    print("LIVE-CLIENT 120s 稳定窗：\(agents.count) agents / \(allStates.count) 次状态迁移")
  }

  /// parity-1-discover 00：部署后的 bridge 在线上带出父会话与模型名。旧 bridge 配新客户端时这条会红——
  /// 正是要抓的「bridge 没重部署」。依赖本机当下有带助手消息的会话（live 测试本就只在本机验）。
  @Test func snapshotCarriesModelAndParent() async throws {
    let parsed = try #require(parseTarget(Self.target))
    let rec = Recorder()
    let service = BridgeClientService(
      onEvent: { e in await rec.apply(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: parsed.host, port: parsed.port, token: Self.token)
    defer { Task { await service.disconnect() } }
    try await until("Watch 快照") { await !rec.agents.isEmpty }
    let agents = await rec.agents
    for agent in agents {
      print(
        "LIVE-CLIENT \(agent.terminal) model='\(agent.model)' branch='\(agent.branch)' cwd='\(agent.cwd)' "
          + "parent='\(agent.parent)' "
          + "state=\(agent.state?.label ?? "无") turn=\(agent.turn) seen=\(agent.seen)"
      )
    }
    #expect(
      agents.contains { !$0.model.isEmpty },
      "部署的 bridge 应带出模型名：\(agents.map { "\($0.terminal)='\($0.model)'" })")
    // session-info 01：会话开在 git 仓库里时带出当前分支
    #expect(
      agents.contains { !$0.branch.isEmpty },
      "部署的 bridge 应带出分支：\(agents.map { "\($0.terminal)='\($0.branch)'" })")
  }

  @Test func wrongTokenStaysUnauthenticated() async throws {
    let parsed = try #require(parseTarget(Self.target))
    let rec = Recorder()
    let service = BridgeClientService(
      onEvent: { e in await rec.apply(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: parsed.host, port: parsed.port, token: "not-the-token")
    defer { Task { await service.disconnect() } }

    // 错 token：Watch 退避重试但永远到不了 ready / 收不到快照（3s 足够第一轮失败）
    try await Task.sleep(for: .seconds(3))
    let states = await rec.states
    let agents = await rec.agents
    #expect(!states.contains(.ready))
    #expect(agents.isEmpty)
  }

  private func until(
    _ what: String, timeout: TimeInterval = 10, _ cond: @Sendable () async -> Bool
  ) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await cond() { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    Issue.record("等待超时：\(what)")
  }
}
