import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 07：先监听再连 hc + 真实版本回传。
/// seam = 真 hc 子进程（fake 或必死命令）+ 真 loopback gRPC 服务端；断言只落在 Watch 流上。
@Suite
struct ListenFirstTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py")
    .path

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  /// launch()（不等 hc）→ 起服务端 → body。hcCommand 决定 hc 起不起得来。
  func withBridge<R: Sendable>(
    hcCommand: [String],
    env: [String: String] = [:],
    bridgeVersion: String = "9.9.9",
    _ body: (BridgeServer) async throws -> R
  ) async throws -> R {
    let hc = HcClient(options: .init(
      command: hcCommand,
      env: ProcessInfo.processInfo.environment.merging(env) { _, new in new },
      heartbeatTimeout: .seconds(10),
      backoffBase: .milliseconds(60),
      backoffMax: .milliseconds(200),
      requestTimeout: .seconds(1)
    ))
    let agents = HcAgentSource(hc: hc, bridgeVersion: bridgeVersion)
    await agents.launch()  // 必须立刻返回：hc 起不来也不能挡住监听
    let server = try await BridgeServer.start(
      agents: agents, chat: InMemoryChatSource()
    )
    do {
      let result = try await body(server)
      server.stop()
      await agents.stop()
      return result
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
  }

  /// 收 Watch 事件直到 stop 判定为真（含触发那条）。
  func watch(
    _ server: BridgeServer,
    until stop: @escaping @Sendable ([Bridge_V1_AgentEvent]) -> Bool
  ) async throws -> [Bridge_V1_AgentEvent] {
    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      return try await agents.watch(.init(), options: options) { stream in
        var collected: [Bridge_V1_AgentEvent] = []
        for try await event in stream.messages {
          collected.append(event)
          if stop(collected) { break }
        }
        return collected
      }
    }
  }

  func statuses(_ events: [Bridge_V1_AgentEvent]) -> [Bridge_V1_BridgeStatus] {
    events.compactMap {
      if case .status(let s) = $0.kind { return s }
      return nil
    }
  }

  @Test func hcUnavailableStillServesWatchWithHcDisconnectedStatus() async throws {
    try await withBridge(hcCommand: ["/usr/bin/false"]) { server in
      let events = try await watch(server) { $0.count >= 2 }
      guard case .snapshot(let snap) = events.first?.kind else {
        Issue.record("首条必须是快照：\(events)")
        return
      }
      #expect(snap.agents.isEmpty)
      guard case .status(let status) = events.last?.kind else {
        Issue.record("第二条必须是 status：\(events)")
        return
      }
      #expect(status.hcConnected == false)
      #expect(status.bridgeVersion == "9.9.9")
      #expect(status.hcVersion == "")
    }
  }

  @Test func hcConnectedStatusCarriesHelloVersion() async throws {
    try await withBridge(hcCommand: ["/usr/bin/python3", Self.fakeHcPath]) { server in
      let events = try await watch(server) { events in
        events.contains { if case .status(let s) = $0.kind { return s.hcConnected } else { return false } }
      }
      let connected = statuses(events).last
      #expect(connected?.hcConnected == true)
      #expect(connected?.hcVersion == "0.1.21-fake")
      #expect(connected?.bridgeVersion == "9.9.9")
    }
  }

  @Test func hcDropPushesDisconnectedStatusOnOpenWatch() async throws {
    // 写完快照立刻退出 = hc 连上又断：已开的 Watch 流上要看到 up 之后的 down
    try await withBridge(
      hcCommand: ["/usr/bin/python3", Self.fakeHcPath],
      env: ["FAKE_DIE_AFTER_SUBSCRIBE": "1"]
    ) { server in
      let events = try await watch(server) { events in
        let flags = events.compactMap { e -> Bool? in
          if case .status(let s) = e.kind { return s.hcConnected }
          return nil
        }
        guard let up = flags.firstIndex(of: true) else { return false }
        return flags[(up + 1)...].contains(false)
      }
      let flags = statuses(events).map(\.hcConnected)
      #expect(flags.contains(true))
      #expect(flags.last == false)
    }
  }
}
