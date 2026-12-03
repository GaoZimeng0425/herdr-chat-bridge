import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 09：Mods 0.11.0 起不做语义过滤——子代理的片段 / 工具 / 输入、以 `/` 开头的输入也照报（带 `agentId`），
/// 显不显示归投影层。主缝：Mods 上报（经真正的解析器）→ 实时会话台 → 进程内 bridge → OpenProjected 流。
@Suite
struct ProjectedSubagentTests {

  let mods = ModsLiveChannelTests()
  let base = HcChatSourceTests()

  typealias View = ProjectedInProgressTests.ClientView

  static func live(_ view: View) -> [String] {
    view.liveBlocks.map(ProjectedInProgressTests.liveShape)
  }

  /// hello 里的一张工具块；`agentId` 不给就不带这个键（0.10.0 的形状）。
  static func toolBlock(_ id: String, _ name: String, agentId: String? = nil) -> HcJSON {
    var fields: [String: HcJSON] = ["kind": "tool", "tool": ["id": .string(id), "name": .string(name), "input": [:]]]
    if let agentId { fields["agentId"] = .string(agentId) }
    return .object(fields)
  }

  /// 子代理的思考 / 正文片段、工具调用、输入、hello 里它的进行中块都报上来了：进行中区域（流上的与实时会话台留着补发的）
  /// 一样都不出，主会话的块与占位照常。
  @Test func subagentChunksToolsAndPromptsNeverReachTheLiveArea() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let sub = ModsStep(turn: "sub-turn", index: 0)
      await world.ingest([
        world.delta("子代理在想", step: sub, block: 0, kind: .thinking, agentId: "agent-1"),
        world.delta("子代理的话", step: sub, block: 1, agentId: "agent-1"),
        world.tool("toolu_sub", "Grep", ["pattern": "x"], agentId: "agent-1"),
        ProjectedPlaceholderTests.prompt(world, "去查一下日志", queued: true, agentId: "agent-1"),
        world.hello(blocks: [
          world.liveBlock("主会话说到这", block: 1),
          world.liveBlock("子代理的话", step: sub, block: 1, agentId: "agent-1"),
          Self.toolBlock("toolu_sub", "Grep", agentId: "agent-1"),
        ]),
        ProjectedPlaceholderTests.prompt(world, "主会话插一句", queued: true),
      ])
      let view = await ProjectedPlaceholderTests.view(stream) { $0.liveBlocks.count >= 2 }
      #expect(Self.live(view) == ["b1:text(主会话说到这)", "b2:user(主会话插一句,waiting)"])
      #expect(await world.live.inProgress(sessionId: world.sessionId).blocks == 2)
      stream.close()
    }
  }

  /// 以 `/` 开头的输入（命令）Mods 0.11.0 起也报：不落成一句话，不出「等待中」占位；随后一句真话照常出。
  @Test func slashInputMakesNoPlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("跑一下测试", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        ProjectedPlaceholderTests.turnStep(world, "好的，我先跑"),
        ProjectedPlaceholderTests.prompt(world, "/compact", queued: true),
        ProjectedPlaceholderTests.prompt(world, "  /model opus", queued: true),
        ProjectedPlaceholderTests.prompt(world, "留下", queued: true),
      ])
      let waiting = await ProjectedPlaceholderTests.view(stream) { !ProjectedPlaceholderTests.placeholders($0).isEmpty }
      #expect(ProjectedPlaceholderTests.placeholders(waiting) == ["等待中:留下"])
      stream.close()
    }
  }

  /// 0.10.0 的 Mods（没 reload 的会话）上报里没有 `agentId` 键：片段、工具、输入、hello 的块照旧当主会话。
  @Test func reportsWithoutAgentIdAreTheMainSession() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      let step: HcJSON = ["turn": "turn-1", "index": 0]
      func old(_ fields: [String: HcJSON]) -> ModsReport {
        var all: [String: HcJSON] = ["v": 1, "sid": .string(world.sessionId), "term": "t1", "t": 1]
        all.merge(fields) { _, new in new }
        return world.report(.object(all))
      }
      await world.ingest([old(["ev": "hello", "plugin": ["name": "herdr-chat-bridge", "version": "0.10.0"]])])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        old(["ev": "delta", "step": step, "block": 1, "kind": "text", "text": "旧版说的"]),
        old(["ev": "tool", "tool": ["id": "toolu_1", "name": "Grep", "input": [:]]]),
        old(["ev": "prompt", "text": "旧版插一句", "queued": true]),
      ])
      let view = await ProjectedPlaceholderTests.view(stream) { $0.liveBlocks.count >= 3 }
      #expect(Self.live(view) == ["b1:text(旧版说的)", "b2:tool(Grep,Grep)", "b3:user(旧版插一句,waiting)"])

      // 心跳的 hello 带着块（块里没有 agentId 键）：照旧对齐
      await world.ingest([
        old(["ev": "hello", "blocks": [world.liveBlock("旧版说的，接着说", block: 1), Self.toolBlock("toolu_1", "Grep")]])
      ])
      let aligned = await ProjectedPlaceholderTests.view(stream) { Self.live($0).first == "b1:text(旧版说的，接着说)" }
      #expect(Self.live(aligned) == ["b1:text(旧版说的，接着说)", "b2:tool(Grep,Grep)", "b3:user(旧版插一句,waiting)"])
      stream.close()
    }
  }
}
