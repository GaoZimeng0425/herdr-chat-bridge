import Foundation
@testable import HerdrBridgeKit
import Testing

/// 别的会话 / 队友发来的消息：Claude Code 以 user 身份写进会话，有的连 isMeta 都不带。它们不是你说的话。
/// 数据全是编的，只照抄开头那段固定结构。
@Suite
struct PeerMessageTests {

  static let teammate = """
    Another Claude session sent a message:
    <teammate-message teammate_id="builder-a" summary="编的摘要">
    活干完了，结果如下。
    </teammate-message>

    This came from another Claude session.
    """

  static let agent = """
    Another Claude session sent a message:
    <agent-message from="builder-b">
    请看一下。
    </agent-message>
    """

  /// 一条里带好几段，收尾是另一种说明。
  static let several = """
    Another Claude session sent a message:
    <agent-message from="builder-c">
    第一段
    </agent-message>

    <agent-message from="builder-d">
    第二段
    </agent-message>

    That "other Claude session" is an agent working inside this same session.
    """

  /// 实时侧（排队附件那种）没有开头那句。
  static let bare = "<agent-message from=\"builder-b\">\n好的\n</agent-message>"

  static let mine = [
    "帮我看下 <teammate-message teammate_id=\"x\"> 这种标签为什么进了气泡</teammate-message>",
    "Another Claude session sent a message: 这句话是什么意思",
    "<teammate-message> 是什么</teammate-message>",
    "<agent-message from=\"x\"> 只贴了半截",
    "<agent-message from=\"x\">\n编的\n</agent-message>\n\n这条 Claude session 发来的为什么进了气泡？",
    "Another Claude session sent a message:\n<teammate-message teammate_id=\"x\">\n编的\n</teammate-message>\n上面这段是哪来的",
  ]

  func userRow(_ text: String, extra: [String: HcJSON] = [:]) -> [String: HcJSON] {
    var row: [String: HcJSON] = [
      "type": "user", "uuid": "u1", "timestamp": "2026-12-01T00:00:00.000Z",
      "message": ["role": "user", "content": .string(text)],
    ]
    row.merge(extra) { _, new in new }
    return row
  }

  @Test(arguments: [
    (teammate, "builder-a"), (agent, "builder-b"), (bare, "builder-b"), (several, "builder-c"),
  ])
  func isNotWhatYouSaid(_ message: String, _ sender: String) {
    #expect(spokenText(message) == nil)
    #expect(userInputText(userRow(message)) == nil)
    #expect(!ClaudeRowDictionary.isSpeech(message))
  }

  /// 带不带 isMeta 都出一行提示，不出气泡。
  @Test(arguments: [(teammate, "builder-a"), (agent, "builder-b")])
  func historyShowsOneNoticeWithTheSender(_ message: String, _ sender: String) {
    for extra: [String: HcJSON] in [[:], ["isMeta": true, "origin": ["kind": "peer"]]] {
      #expect(ClaudeRowDictionary.row(userRow(message, extra: extra))?.kind == .notice(.peerMessage(sender)))
    }
  }

  @Test(arguments: mine)
  func yourOwnWordsQuotingTheTagsStayYours(_ message: String) {
    #expect(spokenText(message) != nil)
    guard case .user = ClaudeRowDictionary.row(userRow(message))?.kind else {
      Issue.record("应是你说的话：\(message)")
      return
    }
  }

  /// 实时：发话门与排队门都不出占位；落盘的行出提示行、不当成你的话。
  @Test func liveDoorsNeitherPlaceholderNorBubble() {
    var dictionary = ClaudeRowDictionary()
    func report(_ event: ModsReport.Event) -> ModsReport {
      ModsReport(sessionId: "s1", terminal: "t1", agentId: nil, time: Date(timeIntervalSince1970: 0), event: event)
    }
    #expect(dictionary.events(from: report(.prompt(text: Self.teammate, queued: false))).isEmpty)
    func row(_ door: String, _ text: String) -> ModsReport {
      report(.row(ModsRow(
        door: door, origin: [:], uuid: "p1", agentId: nil, step: nil,
        message: ["type": "user", "role": "user", "content": [["type": "text", "text": .string(text)]]],
        time: Date(timeIntervalSince1970: 0))))
    }
    #expect(dictionary.events(from: row("queue", Self.bare)).isEmpty)
    guard case .landed(let landed)? = dictionary.events(from: row("prompt", Self.teammate)).first else {
      Issue.record("应有一条落盘")
      return
    }
    #expect(landed.row?.kind == .notice(.peerMessage("builder-a")))
    #expect(landed.effect == .user(spoken: nil, compaction: false))
  }
}
