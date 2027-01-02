import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 一致性性质测试（spec Testing Decisions 2）的骨架，走主缝（OpenProjected 端到端）。
///
/// 性质：同一段会话，「打开时一次性读文件」与「从空开始逐条喂 Mods 事件」最终得到的整串完全相同。
/// 本票（02）只有读文件一侧，这里钉的是读文件一侧自己必须满足、实时一侧赖以成立的那一半：会话文件一行行长出来时，
/// 每次重新打开得到的整串只会「在末尾加条目」或「按编号改已有的条目」——已有条目的编号与先后永不变（实时一侧只有
/// 追加与按编号改这两种历史操作，spec「协议」）。最后一次打开就是整份文件的整串。
/// 03 接上实时一侧（`liveFeedEndsWhereTheFileDoes`）：同一批夹具从空开始逐条喂 Mods 事件，流上应用完追加 / 按编号改
/// 之后的整串与一次性读文件的整串比对（自动压缩的提示行例外，见 spec；时间戳只用于显示，实时一侧取 Mods 的钟，不比）。
@Suite
struct ProjectionConsistencyTests {

  let base = HcChatSourceTests()
  let open = ProjectedOpenTests()

  /// 参与比对的夹具（真实形状、虚构内容）。新夹具加进来即受同一性质约束。
  /// 改写分支的夹具（`session-rewind`）不在这里：实时一侧按到达顺序接行、不做分支切换，被放弃的那支要重开才消失（spec）。
  static let fixtures: [(name: String, lines: [String])] = [
    ("session-projection", ProjectionFixture.lines),
    ("session-live-doors", ProjectionFixture.liveDoors),
    ("session-notices", ProjectionFixture.notices),
    ("session-compaction", ProjectionFixture.compaction),
    ("session-images", ProjectionFixture.images),
    ("session-switch", ProjectionFixture.switches),
  ]

  /// 已知例外（spec Testing Decisions 2）：自动压缩的「已压缩上下文」行 Mods 看不到、实时一侧不出，比对时从读文件那一侧去掉。
  static func autoCompactionNotices(in lines: [String]) -> Set<String> {
    Set(lines.compactMap { line in
      guard let row = HcJSON.parse(Data(line.utf8))?.object, row["subtype"]?.string == "compact_boundary",
        row["compactMetadata"]?["trigger"]?.string == "auto"
      else { return nil }
      return row["uuid"]?.string
    })
  }

  let mods = ModsLiveChannelTests()

  @Test(arguments: fixtures.map(\.name))
  func growingFileOnlyAppendsOrUpdatesById(fixture: String) async throws {
    let lines = try #require(Self.fixtures.first { $0.name == fixture }?.lines)
    try await base.withServer(lines: []) { server, claudeDir, sessionId in
      let jsonl = claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl")
      var previous: [Bridge_V1_ProjectedEntry] = []
      for count in 1...lines.count {
        try (lines.prefix(count).joined(separator: "\n") + "\n").write(to: jsonl, atomically: true, encoding: .utf8)
        let entries = try #require(try await open.openList(server)?.entries)
        #expect(
          entries.count >= previous.count && zip(previous, entries).allSatisfy { $0.id == $1.id },
          "第 \(count) 行之后整串不是在原有条目上追加 / 改：\(previous.map(\.id)) → \(entries.map(\.id))")
        previous = entries
      }
      #expect(previous == (try await open.openList(server)?.entries ?? []))
      #expect(!previous.isEmpty, "夹具应投影出条目")
    }
  }

  @Test(arguments: fixtures.map(\.name))
  func liveFeedEndsWhereTheFileDoes(fixture: String) async throws {
    let lines = try #require(Self.fixtures.first { $0.name == fixture }?.lines)
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest(ModsDoorSimulator.reports(for: lines, world: world))

      try (lines.joined(separator: "\n") + "\n").write(to: world.jsonl, atomically: true, encoding: .utf8)
      let reopened = ProjectedLiveTests.open(world)
      let autoNotices = Self.autoCompactionNotices(in: lines)
      let file = ProjectedLiveTests.applied(await reopened.events(1)).map(Self.withoutTimestamp)
        .filter { !autoNotices.contains($0.id) }
      reopened.close()
      #expect(!file.isEmpty, "夹具应投影出条目")

      // 实时一侧的事件经 gRPC 异步到达：等到对上（最多 5 秒），对不上再断言出差异
      _ = await awaitUntil { ProjectedLiveTests.applied(await stream.box.events).map(Self.withoutTimestamp) == file }
      let live = ProjectedLiveTests.applied(await stream.box.events).map(Self.withoutTimestamp)
      stream.close()
      #expect(live == file)
    }
  }

  static func withoutTimestamp(_ entry: Bridge_V1_ProjectedEntry) -> Bridge_V1_ProjectedEntry {
    var copy = entry
    copy.ts = ""
    return copy
  }
}

/// 照 01 实测的「门与文件行的对应」，把会话文件的行变成 Mods 那一侧看得到的事件（只含 Mods 看得到的行，按它们到达的先后）：
/// - 普通用户行 → prompt 门（正文成文字块数组；粘贴的图片块 data 省略、标原长度）；工具结果行 → tool-result 门；
///   `<command-name>` 行与命令的 caveat（文件里 isMeta）→ command 门；其余 isMeta 用户行、`<local-command-stdout>` 回显、
///   压缩摘要（isCompactSummary）→ 看不到；压缩边界（系统行）也看不到
/// - 助手行 → response 门（`origin.model`）
/// - 排队附件 → delivery 门，只带包给模型的渲染文本：来源是人的 origin 为 composer，任务通知为 unclassified；
///   poll_events 里 Code Mode 的脚本结果 → tool-result 门（调用号 `script_…`，文件里没有这次调用）；其它附件看不到
/// - 系统行 informational / stop_hook_summary / turn_duration → notice 门
/// - queue-operation：enqueue、popAll（撤回）→ queue 门报原文；吸收后的 remove 也报原文，但排在插入它的 delivery 之后
///   （实测 +20 毫秒）；dequeue 不报
enum ModsDoorSimulator {

  static func reports(for lines: [String], world: ModsLiveChannelTests.World) -> [ModsReport] {
    var reports: [ModsReport] = []
    var pendingTexts: [String] = []   // 入队了、还没被移除的原文（remove 行不带正文，按先后取）
    var deferredRemoves: [String] = []
    for line in lines {
      guard let row = HcJSON.parse(Data(line.utf8))?.object else { continue }
      // 子代理的行 Mods 带着 agentId 报，词典一份事件都不出
      if row["isSidechain"]?.bool == true { continue }
      let uuid = row["uuid"]?.string
      func emit(_ door: String, _ message: HcJSON, origin: HcJSON = [:], effort: HcJSON? = nil) {
        reports.append(ProjectedLiveTests.row(
          world, door: door, uuid: uuid ?? UUID().uuidString, message: message, origin: origin, effort: effort))
      }
      switch row["type"]?.string {
      case "user":
        let isMeta = row["isMeta"]?.bool == true
        switch row["message"]?["content"] {
        case .string(let text)?:
          let blocks: HcJSON = [["type": "text", "text": .string(text)]]
          let message: HcJSON = ["type": "user", "role": "user", "content": blocks]
          if text.hasPrefix("<local-command-caveat>") || text.hasPrefix("<command-name>") {
            emit("command", message, origin: ["kind": "unclassified"])
          } else if !isMeta && !text.hasPrefix("<local-command-stdout>") && row["isCompactSummary"]?.bool != true {
            emit("prompt", message, origin: ["kind": "human"])
          }
        case .array(let blocks)?:
          if blocks.contains(where: { $0["type"]?.string == "tool_result" }) {
            emit("tool-result", ["type": "user", "role": "user", "content": .array(blocks)])
          } else if !isMeta {
            emit("prompt", ["type": "user", "role": "user", "content": .array(blocks.map(omitImageData))], origin: ["kind": "human"])
          }
        default: break
        }
      case "assistant":
        emit("response", ["type": "assistant", "role": "assistant", "content": row["message"]?["content"] ?? []],
          origin: ["model": row["message"]?["model"] ?? .null], effort: row["effort"])
      case "attachment":
        let attachment = row["attachment"]
        switch attachment?["type"]?.string {
        case "queued_command":
          let prompt = attachment?["prompt"]?.string ?? ""
          let human = attachment?["commandMode"]?.string == "prompt" && attachment?["isMeta"]?.bool != true
            && (attachment?["origin"]?["kind"]?.string ?? "human") == "human"
          emit("delivery", [
            "type": "attachment", "name": "queued_command", "role": "user",
            "content": .string(human ? ProjectedLiveTests.steerRendering(prompt) : prompt),
          ], origin: ["kind": human ? "composer" : "unclassified"])
          for text in deferredRemoves { reports.append(ProjectedLiveTests.queue(world, text)) }
          deferredRemoves = []
        case "poll_events":
          let id = "script_\(uuid ?? "")"
          emit("tool-result", ["type": "user", "role": "user", "content": [
            ["type": "tool_result", "tool_use_id": .string(id), "content": "{}", "is_error": false],
          ]])
        default: break
        }
      case "system":
        let subtype = row["subtype"]?.string ?? ""
        if ["informational", "stop_hook_summary", "turn_duration"].contains(subtype) {
          emit("notice", ["type": "system", "subtype": .string(subtype), "content": row["content"] ?? ""])
        }
      case "queue-operation":
        switch row["operation"]?.string {
        case "enqueue":
          let text = row["content"]?.string ?? ""
          pendingTexts.append(text)
          reports.append(ProjectedLiveTests.queue(world, text))
        case "popAll":
          let text = row["content"]?.string ?? pendingTexts.first ?? ""
          pendingTexts.removeAll { $0 == text }
          reports.append(ProjectedLiveTests.queue(world, text))
        case "remove":
          guard !pendingTexts.isEmpty else { break }
          deferredRemoves.append(pendingTexts.removeLast())
        case "dequeue":
          if !pendingTexts.isEmpty { pendingTexts.removeFirst() }
        default: break
        }
      default: break
      }
    }
    return reports
  }

  /// Mods 的机械处理：图片块的 data 省略，留格式与原长度。
  static func omitImageData(_ block: HcJSON) -> HcJSON {
    guard block["type"]?.string == "image", var source = block["source"]?.object,
      let data = source["data"]?.string
    else { return block }
    source["data"] = nil
    source["omitted"] = true
    source["length"] = .number(Double(data.count))
    var copy = block.object ?? [:]
    copy["source"] = .object(source)
    return .object(copy)
  }
}
