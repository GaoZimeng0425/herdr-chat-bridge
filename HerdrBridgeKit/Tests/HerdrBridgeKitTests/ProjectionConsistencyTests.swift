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
/// 03 接上实时一侧：同一批夹具再从空开始逐条喂 Mods 事件，把流上应用完四种操作后的整串与这里的最终整串比对
/// （自动压缩的提示行例外，见 spec）。
@Suite
struct ProjectionConsistencyTests {

  let base = HcChatSourceTests()
  let open = ProjectedOpenTests()

  /// 参与比对的夹具（真实形状、虚构内容）。新夹具加进来即受同一性质约束。
  static let fixtures: [(name: String, lines: [String])] = [
    ("session-projection", ProjectionFixture.lines),
  ]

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
}
