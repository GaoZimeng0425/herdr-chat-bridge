import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 10 / message-model 09：会话切换（`/clear`、`/resume`）靠 Mods 的上报或 hc 表的变化发现——同一主缝
/// （上报 → 实时会话台 → 进程内 bridge → 真实 gRPC 客户端那条 OpenProjected 流），夹具沿用 ``ModsLiveChannelTests``。
/// 切换时开着的流以 UNAVAILABLE（`session_switched`）结束，手机重开 = 重发新会话的整串（Mods 报来的切换见
/// `ProjectedLiveTests.sessionSwitchEndsTheStream`）。
extension ModsLiveChannelTests {

  /// 新会话的会话文件（/clear 之后 Claude 写的那一份）。
  func writeTranscript(_ w: World, sid: String, lines: [String]) throws {
    try (lines.joined(separator: "\n") + "\n").write(
      to: w.claudeDir.appendingPathComponent("projects/-Users-demo/\(sid).jsonl"), atomically: true, encoding: .utf8)
  }

  /// Mods 带着新会话号报到 → 旧流结束；重开拿到新会话的整串，之后只收新会话的增量——被离开的那个会话迟到的上报
  /// 对不上这个终端（进程文件已是新会话号），进不来。
  @Test func afterASwitchTheReopenedStreamSeesOnlyTheNewSession() async throws {
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      await w.ingest([w.hello(sid: newSid)])
      expectTrue(await awaitUntil { stream.ended.value != nil }, "切换后旧流应结束")
      expectEqual(stream.ended.value?.code, .unavailable)
      expectTrue(stream.ended.value?.message.hasPrefix("session_switched") == true, "\(String(describing: stream.ended.value))")

      let reopened = w.open()
      expectEqual(entries(await reopened.events(1)), ["user u000 新会话的话"])
      await w.ingest([w.delta("旧会话迟到的", sid: w.sessionId), w.delta("新的回答", sid: newSid)])
      expectEqual(await liveBlocks(reopened) { !$0.isEmpty }, ["b1:text(新的回答)"])
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(liveBlocks(await reopened.box.events), ["b1:text(新的回答)"])
      // 迟到的那段对不上终端，暂存着（过期后丢）
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 1))
      expectTrue(reopened.ended.value == nil, "重开的流不该被迟到的旧上报结束")
      reopened.close()
    }
  }

  /// hc 表先变了（/clear 前后状态在动），这时进程文件已是新会话号：Mods 还没为新会话报到，开着的流照样结束，
  /// 让手机重开。
  @Test func sessionSwitchSeenOnAnHcChangeEndsTheStream() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ])
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      gate.open()
      expectTrue(await awaitUntil { stream.ended.value != nil }, "hc 表变化看到切换后旧流应结束")
      expectEqual(stream.ended.value?.code, .unavailable)
      expectTrue(stream.ended.value?.message.hasPrefix("session_switched") == true, "\(String(describing: stream.ended.value))")
      // 旧会话的条目整条清掉
      expectTrue(await awaitUntil { await w.live.subscriberCount == 0 }, "旧会话的订阅应清掉")
      let reopened = w.open()
      expectEqual(entries(await reopened.events(1)), ["user u000 新会话的话"])
      reopened.close()
    }
  }

  /// 打开时终端还对不上会话（Claude 刚起、进程文件还没写出来）：整串是空的，流按终端挂着等；这个终端第一次对上会话号
  /// （Mods 报到）时以 `session_switched` 结束，手机重开拿到那条会话的整串——不至于对着一条永远没有事件的流干等。
  @Test func streamOpenedBeforeTheSessionIsKnownEndsOnceItIs() async throws {
    try await withWorld(lines: [base.userMsg("已经落盘的话", "0001")]) { w in
      try FileManager.default.removeItem(at: w.claudeDir.appendingPathComponent("sessions/\(w.base.pid).json"))
      let stream = w.open()
      expectEqual(entries(await stream.events(1)), [])
      expectEqual(await w.live.subscriberCount, 1)
      try w.makePidFile(pid: w.base.pid, sid: w.sessionId)
      await w.ingest([w.hello()])
      expectTrue(await awaitUntil { stream.ended.value != nil }, "对上会话后流应结束")
      expectEqual(stream.ended.value?.code, .unavailable)
      expectTrue(stream.ended.value?.message.hasPrefix("session_switched") == true, "\(String(describing: stream.ended.value))")
      let reopened = w.open()
      expectEqual(entries(await reopened.events(1)), ["user u000 已经落盘的话"])
      reopened.close()
      stream.close()
    }
  }

  /// 打开时对不上会话、之后终端结束了：挂着等的流收到「终端没了」，订阅清掉。
  @Test func streamWaitingForASessionHearsTheTerminalGo() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "removed", "data": [:],
      ]],
    ])
    try await withWorld(lines: [], hcEnv: gate.env(frames: framesPath)) { w in
      try FileManager.default.removeItem(at: w.claudeDir.appendingPathComponent("sessions/\(w.base.pid).json"))
      let stream = w.open()
      _ = await stream.events(1)
      expectEqual(await w.live.subscriberCount, 1)
      gate.open()
      expectTrue(await awaitUntil { await w.live.subscriberCount == 0 }, "终端没了，挂着等的订阅应清掉")
      stream.close()
    }
  }

  /// 会话台记着的会话号过时了（终端里重开了 Claude、还没有任何上报或 hc 变化）：打开照常登记在读到的会话上，
  /// 流开着不被结束——不拿过时的记录去比。
  @Test func staleTerminalRecordDoesNotEndAFreshOpen() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      try w.makePidFile(pid: w.base.pid, sid: "sess-restarted-\(UUID().uuidString.prefix(6))")
      let stream = w.open()
      expectEqual(entries(await stream.events(1)), [])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 1)
      expectTrue(stream.ended.value == nil, "流不该被结束：\(String(describing: stream.ended.value))")
      expectEqual(await w.live.subscriberCount, 1)
      stream.close()
    }
  }
}
