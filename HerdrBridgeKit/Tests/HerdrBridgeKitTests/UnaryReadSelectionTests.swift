import Foundation
import Testing

@testable import HerdrBridgeKit

/// 一元查询（HistoryProjected / ImageProjected / ToolDetailProjected）不能再按字典顺序
/// 取「第一个答得上的流」：多设备并存或换会话后，那可能是另一台设备/另一条会话的投影。
@Suite
struct UnaryReadSelectionTests {

  private struct Sub: Sendable {
    let name: String
    let answer: String?
  }

  private func session(
    _ id: String, _ subs: [(seq: UInt64, sub: Sub)]
  ) -> UnaryReadSelection.Session<Sub> {
    UnaryReadSelection.Session(
      sessionId: id,
      subscribers: subs.map { UnaryReadSelection.Candidate(seq: $0.seq, subscriber: $0.sub) })
  }

  @Test func 当前会话优先于旧会话_哪怕旧会话的流排在前面() {
    let old = Sub(name: "旧会话的流", answer: "old")
    let current = Sub(name: "当前会话的流", answer: "new")
    let hit = UnaryReadSelection.answer(
      currentSession: "s2",
      sessions: [
        session("s1", [(1, old)]),
        session("s2", [(2, current)]),
      ],
      ask: { $0.answer })
    #expect(hit == "new")
  }

  @Test func 同一会话取最近打开的那条流() {
    let first = Sub(name: "先开的", answer: "old")
    let second = Sub(name: "后开的", answer: "new")
    let hit = UnaryReadSelection.answer(
      currentSession: "s1",
      sessions: [session("s1", [(1, first), (2, second)])],
      ask: { $0.answer })
    #expect(hit == "new")
  }

  @Test func 还没对上会话时取最近打开的会话() {
    let old = Sub(name: "旧会话", answer: "old")
    let recent = Sub(name: "新会话", answer: "new")
    let hit = UnaryReadSelection.answer(
      currentSession: nil,
      sessions: [
        session("s1", [(1, old)]),
        session("s2", [(2, recent)]),
      ],
      ask: { $0.answer })
    #expect(hit == "new")
  }

  @Test func 第一条流答不上时继续问下一条() {
    let empty = Sub(name: "答不上", answer: nil)
    let answering = Sub(name: "答得上", answer: "hit")
    let hit = UnaryReadSelection.answer(
      currentSession: "s1",
      sessions: [session("s1", [(1, empty), (2, answering)])],
      ask: { $0.answer })
    #expect(hit == "hit")
  }

  @Test func 没有开着的流时返回nil() {
    let hit = UnaryReadSelection.answer(
      currentSession: "s1", sessions: [], ask: { (_: Sub) in "unused" })
    #expect(hit == nil)
  }

  @Test func 对号簿也按最近打开的流优先() {
    var book = CheckInBook<String>()
    book.hold("t1", id: UUID(), bound: true, end: {}, stream: "old")
    book.hold("t1", id: UUID(), bound: true, end: {}, stream: "new")
    #expect(book.opened(on: "t1") == ["new", "old"])
  }
}
