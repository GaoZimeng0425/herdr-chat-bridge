import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// Mods 命令清单主缝：Mods `commands` 上报 → `ModsReport.parse` → `LiveSessions` → `CommandsService.List`。
@Suite
struct ModsCommandsTests {

  let liveBase = ModsLiveChannelTests()

  // MARK: - 解析

  @Test func parseValidCommandsReportPreservesOrderAndSources() throws {
    let json: HcJSON = .object([
      "v": .number(1),
      "ev": .string("commands"),
      "sid": .string("sid-1"),
      "term": .string("t1"),
      "t": .number(1_764_498_300_000),
      "commands": .array([
        .object(["name": .string("archify"), "description": .string("画架构图"), "source": .string("user")]),
        .object(["name": .string("compact"), "description": .string("压缩上下文"), "source": .string("builtin")]),
        .object(["name": .string("slack:standup"), "description": .string("站会"), "source": .string("plugin")]),
        .object(["name": .string("docs:search"), "source": .string("mcp")]),
        .object(["name": .string("plain"), "description": .string("无来源"), "source": .string("")]),
      ]),
    ])
    let report = try #require(ModsReport.parse(json))
    #expect(report.sessionId == "sid-1")
    #expect(report.terminal == "t1")
    let expected = [
      CatalogCommand(name: "archify", description: "画架构图", scope: "user"),
      CatalogCommand(name: "compact", description: "压缩上下文", scope: "builtin"),
      CatalogCommand(name: "slack:standup", description: "站会", scope: "plugin"),
      CatalogCommand(name: "docs:search", description: "", scope: "mcp"),
      CatalogCommand(name: "plain", description: "无来源", scope: nil),
    ]
    #expect(report.event == .commands(expected))
  }

  @Test func parseRejectsMalformedCommandsReport() {
    let notArray: HcJSON = .object([
      "v": .number(1), "ev": .string("commands"), "sid": .string("s"), "commands": .string("oops"),
    ])
    #expect(ModsReport.parse(notArray) == nil)

    let missingName: HcJSON = .object([
      "v": .number(1), "ev": .string("commands"), "sid": .string("s"),
      "commands": .array([.object(["description": .string("缺名字"), "source": .string("builtin")])]),
    ])
    #expect(ModsReport.parse(missingName) == nil)

    let emptyName: HcJSON = .object([
      "v": .number(1), "ev": .string("commands"), "sid": .string("s"),
      "commands": .array([.object(["name": .string(""), "source": .string("builtin")])]),
    ])
    #expect(ModsReport.parse(emptyName) == nil)
  }

  // MARK: - LiveSessions 存储、覆盖、换会话与 gRPC 端到端

  @Test func liveSessionsStoresUpdatesAndIsolatesCommandsAcrossSessions() async throws {
    try await liveBase.withWorld(lines: [], extraTerminals: [liveBase.hcTerm("t2", pid: 42_101)]) { world in
      let before = await world.live.commands(for: "t1")
      #expect(before.isEmpty)

      let first = [
        CatalogCommand(name: "zebra", description: "用户技能", scope: "user"),
        CatalogCommand(name: "compact", description: "压缩", scope: "builtin"),
      ]
      await world.ingest([
        world.hello(sid: world.sessionId, term: "t1"),
        ModsReport(sessionId: world.sessionId, terminal: "t1", event: .commands(first)),
      ])
      let gotFirst = await world.live.commands(for: "t1")
      #expect(gotFirst == first)
      let otherTerm = await world.live.commands(for: "t2")
      #expect(otherTerm.isEmpty)

      // /reload-plugins 后上报新清单：覆盖旧清单
      let updated = [
        CatalogCommand(name: "compact", description: "压缩", scope: "builtin"),
        CatalogCommand(name: "slack:standup", description: "站会", scope: "plugin"),
      ]
      await world.ingest([
        ModsReport(sessionId: world.sessionId, terminal: "t1", event: .commands(updated)),
      ])
      let gotUpdated = await world.live.commands(for: "t1")
      #expect(gotUpdated == updated)

      // 端到端挂进 CommandsService：保留原生序
      let agents = InMemoryAgentSource(agents: [.with { $0.terminal = "t1"; $0.cwd = "/tmp" }])
      let server = try await BridgeServer.start(
        agents: agents, chat: InMemoryChatSource(), commands: world.live)
      defer { server.stop() }
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(address: server.host, port: server.port), transportSecurity: .plaintext)
      ) { client in
        let rpc = Bridge_V1_CommandsService.Client(wrapping: client)
        var opts = CallOptions.defaults
        opts.timeout = .seconds(10)
        let reply = try await rpc.list(.with { $0.terminal = "t1" }, options: opts)
        #expect(reply.commands.map(\.name) == ["compact", "slack:standup"])
        #expect(reply.commands.map(\.scope) == ["builtin", "plugin"])
      }

      // /clear 换会话：新会话未报 commands 前不应残留旧清单
      let pid = try #require(await world.hc.get("t1")?.foreground?.pid)
      try writePidSession(dir: world.claudeDir, pid: pid, sessionId: "sid-b")
      await world.ingest([world.hello(sid: "sid-b", term: "t1")])
      let afterSwitch = await world.live.commands(for: "t1")
      #expect(afterSwitch.isEmpty)
    }
  }

  private func writePidSession(dir: URL, pid: Int32, sessionId: String) throws {
    let sessionsDir = dir.appendingPathComponent("sessions", isDirectory: true)
    try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
    let file = sessionsDir.appendingPathComponent("\(pid).json")
    try "{\"sessionId\":\"\(sessionId)\"}".write(to: file, atomically: true, encoding: .utf8)
  }
}
