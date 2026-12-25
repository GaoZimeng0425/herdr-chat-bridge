import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import RemoteLinkCore
import Testing
@testable import HerdrChatClient

/// 进行中区域（接字 / 整段重设）过线之后，iOS 共用的客户端库把它跳过——不抛错、不变成别的事件，
/// 流还在，后面的事件（历史追加 / 改一条 / 确认卡）照常按序到达。
@Suite struct LiveEventsOnTheWireTests {

  static let testToken = "test-token"

  func makeServer(port: Int) async throws -> (BridgeServer, InMemoryChatSource) {
    let agents = InMemoryAgentSource(agents: [
      Bridge_V1_Agent.with { $0.terminal = "t1"; $0.title = "题"; $0.state = .idle }
    ])
    let chat = InMemoryChatSource()
    await chat.seed(
      terminal: "t1",
      entries: [.with { $0.id = "m1"; $0.ts = "2026-11-21T10:00:00.000Z"; $0.user = .with { $0.text = "问" } }])
    let server = try await BridgeServer.start(
      agents: agents, chat: chat,
      config: .init(port: port, auth: .init(gate: Gate(token: Self.testToken, policy: LoopbackNetwork()))))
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
    await waitUntil("会话整串") {
      await rec.events.contains { if case .projectedList = $0 { return true } else { return false } }
    }

    // 进行中区域的几种形态（出现、接字、发送中占位、一轮结束），紧跟历史追加 / 改一条 / 确认卡：后者必须照常到达
    await chat.liveReset(terminal: "t1", .with {
      $0.blocks = [.with { $0.id = "b1"; $0.text = "" }]
      $0.cursor = .with { $0.replying = true; $0.liveBlockID = "b1" }
    })
    await chat.liveDelta(terminal: "t1", .with { $0.id = "b1"; $0.text = "你好" })
    await chat.liveReset(terminal: "t1", .with {
      $0.blocks = [.with { $0.id = "b1"; $0.text = "你好" }, .with { $0.id = "u1"; $0.user = .with { $0.text = "再问" } }]
      $0.cursor = .with { $0.replying = true; $0.liveBlockID = "b1" }
    })
    await chat.append(
      terminal: "t1",
      entry: .with { $0.id = "m2"; $0.assistant = .with { $0.parts = [.with { $0.text = "你好" }] } })
    await chat.liveReset(terminal: "t1", .with { $0.cursor = .with { $0.replying = false } })
    await chat.update(
      terminal: "t1",
      entry: .with { $0.id = "m2"; $0.assistant = .with { $0.parts = [.with { $0.text = "你好呀" }] } })
    await chat.prompt(terminal: "t1", .with {
      $0.requestID = "r1"
      $0.permission = .with { $0.toolName = "Bash"; $0.summary = "ls" }
    })

    await waitUntil("进行中事件之后的确认卡") {
      await rec.events.contains { if case .promptShown = $0 { return true } else { return false } }
    }
    let events = await rec.events
    // 只看会话流的：应当只有整串、追加、改一条与确认卡，进行中的事件一个都没漏进来
    // （回调里还有会话列表那条流的事件，另算）
    let chatEvents = events.filter { event in
      switch event {
      case .agentsSnapshot, .agentUpdated, .agentGone, .bridgeStatus: false
      default: true
      }
    }
    #expect(chatEvents == [
      .projectedList(
        terminal: "t1",
        entries: [ChatMessage(id: "m1", terminal: "t1", role: .user, ts: "2026-11-21T10:00:00.000Z", parts: [.text("问")])],
        more: false),
      .projectedAppended(terminal: "t1", entry: ChatMessage(id: "m2", terminal: "t1", role: .assistant, parts: [.text("你好")])),
      .projectedUpdated(terminal: "t1", entry: ChatMessage(id: "m2", terminal: "t1", role: .assistant, parts: [.text("你好呀")])),
      .promptShown(prompt: Prompt(
        terminal: "t1", requestId: "r1", content: .permission(toolName: "Bash", summary: "ls", description: ""))),
    ])
  }

  @discardableResult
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
