import Testing
@testable import HerdrChatClient

/// 配对码 golden 串：三端（mac 编码 / Android+iOS 解码）测试各持同一份字面量，
/// 改格式 = 三端测试同一个 commit 里一起红。
@Suite struct PairPayloadTests {

  static let golden = """
    {"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}
    """

  @Test func parsesGoldenJson() {
    let outcome = parsePairPayload(Self.golden)
    guard case .ok(let payload) = outcome else {
      Issue.record("应解析成功，实际 \(outcome)")
      return
    }
    #expect(payload.host == "100.119.43.15")
    #expect(payload.port == 7790)
    #expect(payload.token == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
    #expect(payload.name == "测试的 Mac")
  }

  @Test func rejectsNewerVersion() {
    let newer = """
    {"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":2}
    """
    #expect(parsePairPayload(newer) == .newerVersion)
  }

  @Test func rejectsGarbage() {
    #expect(parsePairPayload("hello") == .notPairCode)
    #expect(parsePairPayload("") == .notPairCode)
    // 是 JSON 但缺字段：不是配对码
    #expect(parsePairPayload(#"{"v":1,"host":"100.119.43.15"}"#) == .notPairCode)
  }
}
