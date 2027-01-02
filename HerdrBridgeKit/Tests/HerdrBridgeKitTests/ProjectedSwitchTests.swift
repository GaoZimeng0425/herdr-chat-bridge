import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 切换提示行（model-effort-picker 05）：会话夹具进、整串出。
@Suite
struct ProjectedSwitchTests {

  let base = HcChatSourceTests()
  let open = ProjectedOpenTests()

  @Test func switchShowsBeforeTheFirstReplyAfterIt() async throws {
    try await base.withServer(lines: ProjectionFixture.switches) { server, _, _ in
      let list = try await open.openList(server)
      #expect(list?.entries.map(ProjectedOpenTests.shape) == [
        "user s001 你好",
        "ai s002 第一条",
        "user s007 继续",
        "notice s008 apiError API Error: Connection lost",
        "notice s009 模型已换成 Sonnet 5.6",
        "ai s009 换了模型|[Bash 列目录 ok:ok]|没带档位",
        "notice s013 Effort 已换成 medium",
        "ai s013 换了档",
        "notice s015 模型已换成 Opus 5.6，effort 换成 high",
        "ai s015 两项一起换",
        "notice s016 compacted",
        "notice s017 模型已换成 claude-mystery-9000",
        "ai s017 认不出的",
        "user s018 /cost",
      ])
    }
  }

  /// 往上翻页：任何一页从哪条切开，两段拼起来都等于整串（提示行不漏、不重）。
  @Test func pagesJoinBackToTheWholeList() throws {
    let records = ProjectionFixture.switches.compactMap { HcJSON.parse(Data($0.utf8))?.object }
    let entries = TranscriptProjection.project(ClaudeRowDictionary().rows(from: records))
    let whole = entries.map { toProto($0) }
    #expect(Set(entries.map(\.id)).count == entries.count)
    for (index, entry) in entries.enumerated() {
      let page = try #require(projectedPage(entries, before: entry.id, limit: entries.count))
      #expect(page.entries + projectedList(entries, limit: entries.count - index).entries == whole)
    }
  }

  /// 实时一侧的行带的档位来自上报信封的 `effort`。
  @Test func rowReportCarriesEffort() {
    let body = #"{"v":1,"ev":"row","sid":"s","term":"t1","t":1,"door":"response","uuid":"u","effort":"high","message":{}}"#
    guard case .row(let row)? = HcJSON.parse(Data(body.utf8)).flatMap(ModsReport.parse)?.event else {
      Issue.record("认不出这条上报")
      return
    }
    #expect(row.effort == "high")
  }
}
