import Foundation
import GRPCCore
import HerdrBridgeKit
import HerdrBridgeKitProto
import RemoteLinkCore
import Testing
@testable import HerdrChatClient

/// BridgeClientService 的恢复纪律验收（07 票核心项：channel 状态机驱动流重启
/// 的 iOS 等价实现）。场景 = 06 票真机踩坑：菜单「停止→启动 bridge」——服务端
/// 优雅停机（GOAWAY 不杀在流）+ 同端口重启；断言租约重发后 agent 列表与会话
/// 流都在有界时间内恢复，无需任何用户操作。
@Suite struct RecoveryDisciplineTests {

  /// 测试节奏：租约 2s / 首事件闸门 2s——恢复上界 ≈ 租约 + 新连接握手。
  var serviceConfig: BridgeClientService.Config {
    var c = BridgeClientService.Config()
    c.watchLease = .seconds(2)
    c.chatLease = .seconds(2)
    c.openFirstEventTimeout = .seconds(2)
    c.unaryTimeout = .seconds(2)
    return c
  }

  func userEntry(_ id: String, text: String) -> Bridge_V1_ProjectedEntry {
    .with {
      $0.id = id
      $0.ts = "2026-11-21T10:00:00.000Z"
      $0.user = .with { $0.text = text }
    }
  }

  func assistantEntry(_ id: String, text: String) -> Bridge_V1_ProjectedEntry {
    .with {
      $0.id = id
      $0.ts = "2026-11-21T10:00:00.000Z"
      $0.assistant = .with { $0.parts = [.with { $0.text = text }] }
    }
  }

  static func isList(_ e: BridgeEvent) -> Bool {
    if case .projectedList = e { return true }
    return false
  }

  static let testToken = "test-token"

  func makeServer(port: Int) async throws -> (BridgeServer, InMemoryAgentSource, InMemoryChatSource) {
    let agents = InMemoryAgentSource(agents: [
      Bridge_V1_Agent.with { $0.terminal = "t1"; $0.title = "题"; $0.state = .idle }
    ])
    let chat = InMemoryChatSource()
    await chat.seed(terminal: "t1", entries: [userEntry("m1", text: "第一句")])
    // 鉴权常开（live 对拍曾抓到 unary 裸奔不带 metadata 的真 P1——loopback 不许再裸奔）
    let server = try await BridgeServer.start(
      agents: agents, chat: chat,
      config: .init(port: port, auth: .init(gate: Gate(token: Self.testToken, policy: LoopbackNetwork()))))
    return (server, agents, chat)
  }

  /// 收集服务回调的事件（terminal 分拣在 ChatStore 层测过，这里全量收）。
  actor Recorder {
    var events: [BridgeEvent] = []
    var states: [BridgeState] = []
    var readyCount = 0
    func add(_ e: BridgeEvent) { events.append(e) }
    func addState(_ s: BridgeState) { states.append(s) }
    func bumpReady() { readyCount += 1 }
    func snapshotAgents() -> [Agent]? {
      guard case .agentsSnapshot(let a, _)? = events.last(where: {
        if case .agentsSnapshot = $0 { return true }
        return false
      }) else { return nil }
      return a
    }
  }

  @Test func stopStartServerRecoversAgentsAndChat() async throws {
    try await stopStartRecovers(gap: .zero)
  }

  @Test func chatStreamRetriesAcrossStopStartGap() async throws {
    // 09 票回归锁（纪律 ③）：停→启之间留空窗，让会话流的租约重发落进空窗
    // （unavailable）。服务层须自己退避重开，不靠 onReady→VM 重开——watch 的
    // 重发可能恰好避开空窗而不触发 onReady，会话就永远死着（满载下间歇红的根因）。
    // 本 Recorder 不实现 VM 的 onReady 重开，故只有服务层自愈才能变绿。
    try await stopStartRecovers(gap: .milliseconds(2500))
  }

  /// 菜单「停止→启动」场景：gap = 停与启之间的空窗。
  func stopStartRecovers(gap: Duration) async throws {
    let (server1, _, chat1) = try await makeServer(port: 0)
    let port = server1.port
    let rec = Recorder()

    let service = BridgeClientService(
      config: serviceConfig,
      onEvent: { e in await rec.add(e) },
      onState: { s in await rec.addState(s) },
      onReady: { await rec.bumpReady() }
    )
    await service.connect(host: "127.0.0.1", port: port, token: Self.testToken)
    defer { Task { await service.disconnect() } }

    // 基线：agent 快照 + 会话打开
    await waitUntil("首条 agents 快照") { await rec.snapshotAgents() != nil }
    let openTask = Task {
      try await service.openSession(terminal: "t1")
    }
    defer { openTask.cancel() }
    await waitUntil("会话整串") {
      await rec.events.contains(where: Self.isList)
    }

    // 菜单「停止→启动」等价物
    server1.stop()
    try await Task.sleep(for: gap)
    let (server2, _, chat2) = try await makeServer(port: port)
    defer { server2.stop() }

    // ① agent 列表在租约内有界恢复（新快照来自新服务端进程——chat2 的驱动
    //    事件只有经新连接的流才可能到达）
    await waitUntil("停启后 agents 恢复", timeout: 8) {
      await rec.events.count(where: { if case .agentsSnapshot = $0 { return true } else { return false } }) >= 2
    }

    // ② 会话流恢复：新服务端上的「历史追加一条」在 chat 租约内到达。
    //    09 票：会话流与 agents 流各自重连——先等会话流在新服务端重开（第二条
    //    整串；open 先登记订阅再回整串），再 append。否则满载下 append
    //    抢在重开之前，条目进了新整串而非 appended 事件，下面的等待只能超时。
    await waitUntil("停启后会话流重开", timeout: 8) {
      await rec.events.count(where: Self.isList) >= 2
    }
    await chat2.append(terminal: "t1", entry: assistantEntry("after-restart", text: "重启后的话"))
    await waitUntil("停启后会话流恢复", timeout: 8) {
      await rec.events.contains {
        if case .projectedAppended(let t, let m) = $0, t == "t1", m.id == "after-restart" {
          return m.parts == [.text("重启后的话")]
        }
        return false
      }
    }

    // ③ 状态机沿途确实到过 ready（恢复前后各至少一次）
    let states = await rec.states
    #expect(states.contains(.ready))
    _ = chat1
  }

  @Test func openGateTimesOutOnBlackHole() async throws {
    // 无监听的端口：Open 首事件闸门 2s 内出 OpenSessionTimeout（不是无限挂）
    var c = serviceConfig
    c.unaryTimeout = .seconds(1)
    let rec = Recorder()
    let service = BridgeClientService(
      config: c,
      onEvent: { e in await rec.add(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: "127.0.0.1", port: 1, token: "")  // port 1 = 无人监听
    defer { Task { await service.disconnect() } }

    let started = Date()
    do {
      try await service.openSession(terminal: "t1")
      Issue.record("黑洞链路应闸门超时")
    } catch let e as OpenSessionTimeout {
      #expect(e.terminal == "t1")
    }
    #expect(Date().timeIntervalSince(started) < 5, "闸门应在秒级触发")
  }

  @Test func unaryFailsFastWithDeadline() async throws {
    let (server1, _, _) = try await makeServer(port: 0)
    let rec = Recorder()
    var c = serviceConfig
    c.unaryTimeout = .milliseconds(500)
    let service = BridgeClientService(
      config: c,
      onEvent: { e in await rec.add(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: "127.0.0.1", port: server1.port, token: "")
    server1.stop()  // 停服务端：unary 不 waitForReady，deadline 内快败

    let started = Date()
    do {
      try await service.sendText(terminal: "t1", text: "x")
      Issue.record("服务端已停，unary 应失败")
    } catch {}
    #expect(Date().timeIntervalSince(started) < 5, "unary deadline 应秒级快败")
    defer { Task { await service.disconnect() } }
  }

  func waitUntil(
    _ what: String, timeout: TimeInterval = 5, _ cond: @Sendable () async -> Bool
  ) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await cond() { return true }
      try? await Task.sleep(for: .milliseconds(50))
    }
    Issue.record("等待超时：\(what)")
    return false
  }
}

extension RecoveryDisciplineTests {
  /// 长会话大整串（>4MB 默认收向上限）经服务全链路可传——32MiB 配置钉住。
  @Test func oversizedListPassesThrough() async throws {
    let (server, _, chat) = try await makeServer(port: 0)
    // 9MB 文本（3M 个三字节汉字；server→client 方向：服务端不设发送上限，客户端 32MiB 收向）
    let big = String(repeating: "长", count: 3 * 1024 * 1024)  // 9MB UTF-8
    await chat.seed(terminal: "t1", entries: [assistantEntry("big", text: big)])

    let rec = Recorder()
    let service = BridgeClientService(
      config: serviceConfig,
      onEvent: { e in await rec.add(e) },
      onState: { s in await rec.addState(s) }
    )
    await service.connect(host: "127.0.0.1", port: server.port, token: Self.testToken)
    defer { Task { await service.disconnect() } }

    let openTask = Task { try await service.openSession(terminal: "t1") }
    defer { openTask.cancel() }
    let got = await waitUntil("大整串到达", timeout: 15) {
      await rec.events.contains {
        if case .projectedList(_, let msgs, _) = $0, let m = msgs.first, m.id == "big" {
          return m.parts == [.text(big)]
        }
        return false
      }
    }
    #expect(got)
  }
}

extension RecoveryDisciplineTests {
  /// 零事件降级路径（P1 处置②的直接测试）：连无人监听的端口 → waitForReady
  /// 挂住不出错也不出事件 → 租约整轮零事件 → 置 degraded；服务端起来后首轮
  /// 快照触发 onReady（VM 侧即重开会话的联动信号）。
  @Test func zeroEventLeaseCycleDegradesAndRecoversOnReady() async throws {
    // 先探一个空闲端口（起了就停，拿端口号）
    let (probeServer, _, _) = try await makeServer(port: 0)
    let port = probeServer.port
    probeServer.stop()

    let rec = Recorder()
    let service = BridgeClientService(
      config: serviceConfig,
      onEvent: { e in await rec.add(e) },
      onState: { s in await rec.addState(s) },
      onReady: { await rec.bumpReady() }
    )
    await service.connect(host: "127.0.0.1", port: port, token: Self.testToken)
    defer { Task { await service.disconnect() } }

    // 等至少一轮零事件租约（2s）+ 余量：此处不 ready、不 onReady
    try await Task.sleep(for: .seconds(3))
    let readyBefore = await rec.readyCount
    #expect(readyBefore == 0, "无人监听时不应 onReady")

    // 服务端起来：下轮 watch 拿到快照 → degraded → 恢复 → onReady
    let (server, _, _) = try await makeServer(port: port)
    defer { server.stop() }
    let recovered = await waitUntil("零事件后恢复触发 onReady", timeout: 10) {
      await rec.readyCount >= 1
    }
    #expect(recovered)
    let states = await rec.states
    #expect(states.contains(.ready))
  }
}
