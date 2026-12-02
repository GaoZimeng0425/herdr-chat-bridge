import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 02：确认卡在新消息模型的流上照样出现与撤下（试验开关打开时手机只开这一条流）。
extension PermissionApprovalTests {

  actor ProjectedLog {
    private(set) var events: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { events.append(event) }

    var prompts: [Bridge_V1_ChatPrompt] {
      events.compactMap { if case .prompt(let p) = $0.kind { return p } else { return nil } }
    }

    var resolved: [Bridge_V1_PromptResolved] {
      events.compactMap { if case .resolved(let r) = $0.kind { return r } else { return nil } }
    }
  }

  @Test func projectedStreamCarriesPromptCards() async throws {
    try await withWorld { world in
      try await client(world) { chat, _ in
        let log = ProjectedLog()
        let stream = Task {
          var options = CallOptions.defaults
          options.timeout = .seconds(20)
          _ = try? await chat.openProjected(
            request: .init(message: .with { $0.terminal = "t1" }), options: options
          ) { stream in
            for try await event in stream.messages { await log.add(event) }
          }
        }
        defer { stream.cancel() }
        await eventually("整串") { await log.events.count > 0 }
        guard case .list? = await log.events.first?.kind else {
          Issue.record("首条应为整串，实际：\(String(describing: await log.events.first))")
          return
        }
        let hook = try postHook(world)
        await eventually("prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        #expect(shown.permission.toolName == "Bash")
        try await answer(chat, requestId: shown.requestID, allow: true)
        await eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .answered)
        _ = await reply(of: hook)
      }
    }
  }
}
