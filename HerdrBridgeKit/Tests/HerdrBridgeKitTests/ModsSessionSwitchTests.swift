import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 10：会话切换（`/clear`、`/resume`）靠 Mods 发现——同一主缝（上报 → 实时会话台 → 进程内
/// bridge → 真实 gRPC 客户端那条 Open 流），夹具与断言形状沿用 ``ModsLiveChannelTests``。
extension ModsLiveChannelTests {

  /// 新会话的会话文件（/clear 之后 Claude 写的那一份）。
  func writeTranscript(_ w: World, sid: String, lines: [String]) throws {
    try (lines.joined(separator: "\n") + "\n").write(
      to: w.claudeDir.appendingPathComponent("projects/-Users-demo/\(sid).jsonl"), atomically: true, encoding: .utf8)
  }

  /// /clear、/resume 之后：Mods 带着新会话号报到，对到了这个终端、却与流开着的会话不同 → 这条流收到
  /// reset、新会话的快照、重放，之后是新会话的增量；被离开的那个会话迟到的上报进不来。
  @Test func sessionSwitchReportedByModsResetsTheStream() async throws {
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(mods, ids=[u0001])"])
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      await w.ingest([w.hello(sid: newSid), w.delta("新的回答", sid: newSid)])
      expectEqual(
        trace(await stream.events(5)),
        ["snapshot(mods, ids=[u0001])", "reset", "snapshot(mods, ids=[u0002])", "started(b1,text)", "delta(b1,新的回答)"])
      // 之后是新会话的增量；旧会话迟到的一段对不上终端（进程文件已是新会话号），不进这条流
      await w.ingest([w.delta("旧会话迟到的", sid: w.sessionId), w.delta("。", sid: newSid)])
      expectEqual(trace(await stream.events(6)).dropFirst(5), ["delta(b1,。)"])
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(await stream.box.count, 6)
      stream.close()
    }
  }

  /// 打开时进程文件还没写出来（会话号未知）：Mods 第一次为这个终端报到就算切换——reset 加新快照。
  @Test func streamOpenedBeforeTheSessionIsKnownSwitchesOnFirstReport() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let pidFile = w.claudeDir.appendingPathComponent("sessions/\(w.base.pid).json")
      try FileManager.default.removeItem(at: pidFile)
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(no-mods, ids=[])"])
      try w.makePidFile(pid: w.base.pid, sid: w.sessionId)
      await w.ingest([w.hello()])
      expectEqual(trace(await stream.events(3)), ["snapshot(no-mods, ids=[])", "reset", "snapshot(mods, ids=[u0001])"])
      stream.close()
    }
  }

  /// hc 表先变了（/clear 前后状态在动），这时进程文件已是新会话号：开着的流不丢，同样 reset 到新会话；
  /// Mods 随后为新会话报到，流上只多一声「Mods 在了」，不再 reset 第二次。
  @Test func sessionSwitchSeenOnAnHcChangeKeepsTheStream() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ])
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(mods, ids=[u0001])"])
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      gate.open()
      expectEqual(
        trace(await stream.events(3)), ["snapshot(mods, ids=[u0001])", "reset", "snapshot(no-mods, ids=[u0002])"])
      await w.ingest([w.hello(sid: newSid)])
      expectEqual(trace(await stream.events(4)).dropFirst(3), ["mods_state(true)"])
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(await stream.box.count, 4)
      stream.close()
    }
  }

  /// 切换的那一刻手机关了流：流已结束（退订早于重新订阅、什么也没退掉）时，重新订阅不把它挂回去。
  @Test func streamClosedDuringASwitchIsNotResubscribed() async throws {
    // 只动实时会话台本身：订阅不碰 hc，hc 客户端不启动
    let live = LiveSessions(hc: HcClient(options: .init(command: ["/usr/bin/false"])))
    let (_, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    continuation.finish()
    await live.subscribe(
      sessionId: "sess-a", terminal: "t1", knownIds: [], snapshot: .init(), seenSwitch: 0, id: UUID(),
      continuation: continuation, reopen: {})
    expectEqual(await live.subscriberCount, 0)
    // 正向对照：开着的流照常登记
    let (openStream, open) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    await live.subscribe(
      sessionId: "sess-a", terminal: "t1", knownIds: [], snapshot: .init(), seenSwitch: 0, id: UUID(),
      continuation: open, reopen: {})
    expectEqual(await live.subscriberCount, 1)
    withExtendedLifetime(openStream) { open.finish() }
  }

  /// 二次切换（A→B→C）：重开读文件的期间终端又换了会话，读到的已不是眼下这个 → 不登记，再推 reset、
  /// 交回去重读；读之前看到的序号没变（或读到的正是眼下的会话）就照常登记。
  @Test func reopenThatReadAStaleSessionResetsAgain() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let seen = await w.live.lastSwitch(terminal: "t1")
      // 读文件的期间：终端换到了新会话，Mods 为它报到
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      await w.ingest([w.hello(sid: newSid)])
      _ = await stream.events(3)
      // 带着读之前的序号、读到的旧会话号订回来
      let reopened = LogBox()
      let (events, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
      let before = await w.live.subscriberCount
      await w.live.subscribe(
        sessionId: w.sessionId, terminal: "t1", knownIds: [], snapshot: .init(), seenSwitch: seen, id: UUID(),
        continuation: continuation, reopen: { reopened.record("reopen") })
      continuation.finish()
      var kinds: [String] = []
      for await event in events {
        if case .reset = event { kinds.append("reset") } else { kinds.append("other") }
      }
      expectEqual(kinds, ["reset"])
      expectEqual(reopened.lines, ["reopen"])
      expectEqual(await w.live.subscriberCount, before)
      // 正向对照：读的是眼下的会话 → 照常登记（快照排在最前）
      let (fresh, open) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
      await w.live.subscribe(
        sessionId: newSid, terminal: "t1", knownIds: [], snapshot: .init(), seenSwitch: seen, id: UUID(),
        continuation: open, reopen: { reopened.record("reopen") })
      expectEqual(await w.live.subscriberCount, before + 1)
      withExtendedLifetime(fresh) { open.finish() }
      stream.close()
    }
  }

  /// 会话台记着的会话号过时了（终端里重开了 Claude、还没有任何上报或 hc 变化）：读文件期间没有切换过，
  /// 打开照常登记在读到的会话上——不拿过时的记录去比，否则会一直 reset 下去。
  @Test func staleTerminalRecordDoesNotResetAFreshOpen() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      try w.makePidFile(pid: w.base.pid, sid: "sess-restarted-\(UUID().uuidString.prefix(6))")
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(no-mods, ids=[])"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 1)
      expectEqual(await w.live.subscriberCount, 1)
      stream.close()
    }
  }

  /// 终端结束了：它的会话记录（会话号与换会话的序号）一并清掉，不随终端来去越攒越多。
  @Test func terminalRecordIsDroppedWhenTheTerminalIsGone() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "finished", "data": ["exit_code": 0, "reason": "exit"],
      ]],
    ])
    try await withWorld(lines: [], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      expectEqual(await w.live.lastSwitch(terminal: "t1"), 1)
      gate.open()  // t1 结束
      let dropped = await awaitUntil { await w.live.lastSwitch(terminal: "t1") == 0 }
      expectTrue(dropped, "终端没了，它的会话记录应清掉")
    }
  }

  /// 只靠 hc 发现的连续两次切换：第一次之后这个终端上没有任何条目（流在重开、旧条目已清），只剩会话记录——
  /// 第二次 hc 变化照样看得见、序号前进，正在读文件的重开订回来时才拦得下。
  @Test func secondSwitchSeenOnlyByHcStillAdvancesTheRecord() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "working"]],
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 102, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ])
    let env = gate.env(frames: framesPath).merging(["FAKE_FRAME_GAP_MS": "1500"]) { _, new in new }
    try await withWorld(lines: [], hcEnv: env) { w in
      await w.ingest([w.hello()])
      try w.makePidFile(pid: w.base.pid, sid: "sess-b")
      gate.open()
      let first = await awaitUntil { await w.hc.get("t1")?.status?.state == .working }
      expectTrue(first, "第一帧没到")
      let switchedToB = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(switchedToB, "第一次切换应清掉旧会话的条目")
      let afterB = await w.live.lastSwitch(terminal: "t1")
      try w.makePidFile(pid: w.base.pid, sid: "sess-c")
      let second = await awaitUntil { await w.hc.get("t1")?.status?.state == .idle }
      expectTrue(second, "第二帧没到")
      let advanced = await awaitUntil { await w.live.lastSwitch(terminal: "t1") > afterB }
      expectTrue(advanced, "第二次切换只有记录可看，序号也该前进")
    }
  }

  /// 切换后读不了新会话的文件：不给半截快照，流以 UNAVAILABLE（read_transcript_failed）收尾，手机自己重开。
  @Test func unreadableTranscriptAfterASwitchFailsTheStream() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let failed = Task { () -> RPCError? in
        do {
          try await w.chat.open(request: .init(message: .with { $0.terminal = "t1" })) { stream in
            for try await _ in stream.messages {}
          }
          return nil
        } catch let error as RPCError {
          return error
        } catch {
          return nil
        }
      }
      _ = await awaitUntil { await w.live.subscriberCount == 1 }
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [])
      let jsonl = w.claudeDir.appendingPathComponent("projects/-Users-demo/\(newSid).jsonl")
      try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: jsonl.path)
      await w.ingest([w.hello(sid: newSid)])
      let error = await failed.value
      expectEqual(error?.code, .unavailable)
      expectTrue(error?.message.hasPrefix("read_transcript_failed") == true, "实际：\(String(describing: error))")
    }
  }
}
