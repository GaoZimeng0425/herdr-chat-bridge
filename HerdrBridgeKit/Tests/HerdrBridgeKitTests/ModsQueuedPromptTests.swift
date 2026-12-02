import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 排队的话（GLOSSARY「排队」：回复进行中说的，这一轮结束后才落盘）：用户输入块的 started 带 queued，
/// 重放（重新打开会话）也带——手机按它决定光标不跟这句走、气泡挂排队小标（2026-12-02 用户报：光标跑到这句下面）。
extension ModsLiveChannelTests {

  /// 流上各条用户输入块 started 的 queued 标记（按出现先后）。
  private func userInputQueuedFlags(_ events: [Bridge_V1_ChatEvent]) -> [Bool] {
    events.compactMap { event -> Bool? in
      guard case .live(let live) = event.kind, case .started(let s) = live.kind, s.kind == .userInput else { return nil }
      return s.queued
    }
  }

  @Test func promptDuringReplyIsQueuedAndReplayKeepsIt() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("正在说", block: 0), w.prompt("p1", "插一句")])
      expectEqual(userInputQueuedFlags(await stream.events(5)), [true])
      // 这一轮的正文落盘了、排队那句还没落：重新打开，重放里它仍是排队的
      await w.ingest([w.row("a1", [w.text("正在说")])])
      let reopened = w.open()
      expectEqual(userInputQueuedFlags(await reopened.events(3)), [true])
      stream.close()
      reopened.close()
    }
  }

  @Test func promptWhileIdleIsNotQueued() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.prompt("p1", "新问题")])
      expectEqual(userInputQueuedFlags(await stream.events(3)), [false])
      stream.close()
    }
  }
}
