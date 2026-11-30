import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing
@testable import HerdrChatClient

/// mods-live-channel 01：实时内容（live）过线之后，iOS 共用的客户端库把它跳过——
/// 不抛错、不变成别的事件，流还在，后面的事件照常到达（历史与翻页不受影响）。
@Suite struct LiveEventsOnTheWireTests {

  static let testToken = "test-token"

  func protoMsg(_ id: String, role: Bridge_V1_Role, text: String) -> Bridge_V1_ChatMessage {
    .with {
      $0.id = id
      $0.terminal = "t1"
      $0.role = role
      $0.ts = "2026-11-21T10:00:00.000Z"
      $0.parts = [.with { $0.text = text }]
    }
  }

  let lives: [Bridge_V1_ChatLive] = [
    .with { $0.terminal = "t1"; $0.started = .with { $0.blockID = "b1"; $0.kind = .text } },
    .with { $0.terminal = "t1"; $0.delta = .with { $0.blockID = "b1"; $0.text = "你好" } },
    .with {
      $0.terminal = "t1"
      $0.commit = .with {
        $0.dropBlockIds = ["b1"]
        $0.append = .with { $0.id = "m2"; $0.role = .assistant; $0.parts = [.with { $0.text = "你好" }] }
      }
    },
    .with { $0.terminal = "t1"; $0.drop = .with { $0.blockIds = ["b2"] } },
    .with { $0.terminal = "t1"; $0.turnDone = .init() },
    .with { $0.terminal = "t1"; $0.modsState = .with { $0.connected = true } },
  ]

  func makeServer(port: Int) async throws -> (BridgeServer, InMemoryChatSource) {
    let agents = InMemoryAgentSource(agents: [
      Bridge_V1_Agent.with { $0.terminal = "t1"; $0.title = "题"; $0.state = .idle }
    ])
    let chat = InMemoryChatSource()
    await chat.seed(
      terminal: "t1", messages: [protoMsg("m1", role: .user, text: "问")], modsConnected: true)
    let server = try await BridgeServer.start(
      agents: agents, chat: chat,
      config: .init(port: port, auth: .init(token: Self.testToken)))
    return (server, chat)
  }

  actor Recorder {
    var events: [BridgeEvent] = []
    func add(_ e: BridgeEvent) { events.append(e) }
  }

  @Test func liveEventsAreSkippedAndTheStreamKeepsDelivering() async throws {
    let (server, chat) = try await makeServer(port: 0)
    defer { server.stop() }
    let rec = Recorder()

    let service = BridgeClientService(
      config: BridgeClientService.Config(),
      onEvent: { e in await rec.add(e) },
      onState: { _ in },
      onReady: {}
    )
    await service.connect(host: "127.0.0.1", port: server.port, token: Self.testToken)
    defer { Task { await service.disconnect() } }

    let openTask = Task { try await service.openSession(terminal: "t1") }
    defer { openTask.cancel() }
    await waitUntil("会话快照") {
      await rec.events.contains { if case .chatSnapshot = $0 { return true } else { return false } }
    }

    // 六种实时事件，紧跟一条正常的新消息：后者必须照常到达
    for live in lives { await chat.live(terminal: "t1", live) }
    await chat.append(terminal: "t1", message: protoMsg("m3", role: .assistant, text: "答"))

    await waitUntil("实时事件之后的新消息") {
      await rec.events.contains {
        if case .chatAppended(_, let m) = $0 { return m.id == "m3" } else { return false }
      }
    }
    let events = await rec.events
    // 只看会话流的：应当只有快照和那条新消息，六种实时事件一个都没漏进来
    // （回调里还有会话列表那条流的事件，另算）
    let chatEvents = events.filter { event in
      switch event {
      case .agentsSnapshot, .agentUpdated, .agentGone, .bridgeStatus: false
      default: true
      }
    }
    #expect(chatEvents.count == 2)
    guard case .chatAppended(_, let appended) = chatEvents.last else {
      Issue.record("最后一条应是新消息，实际：\(chatEvents)")
      return
    }
    #expect(appended.id == "m3")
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
