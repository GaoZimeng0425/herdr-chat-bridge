import Foundation
import HerdrBridgeKit
import Testing

/// ChatHub——逐条移植 bridge/test/ws/chatHub.test.ts（bun 版为规格）。
@Suite
struct ChatHubTests {

  let pid: Int32 = 60_001

  func tempClaude() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("hub-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func jsonlPath(_ claudeDir: URL, sessionId: String) -> URL {
    claudeDir.appendingPathComponent("projects/-Users-demo-app/\(sessionId).jsonl")
  }

  func makeSession(claudeDir: URL, sessionId: String, lines: [String]) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: claudeDir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: claudeDir.appendingPathComponent("projects/-Users-demo-app"), withIntermediateDirectories: true
    )
    let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sessionId)]
    try String(decoding: pidJson.encoded(), as: UTF8.self).write(
      to: claudeDir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
    )
    try (lines.joined(separator: "\n") + "\n").write(
      to: jsonlPath(claudeDir, sessionId: sessionId), atomically: true, encoding: .utf8
    )
  }

  func userMsg(_ text: String, _ n: String) -> String {
    let json: HcJSON = [
      "type": .string("user"), "uuid": .string("u\(n)"),
      "timestamp": .string("2026-11-20T12:00:0\(n.suffix(1)).000Z"), "isSidechain": false,
      "message": ["role": .string("user"), "content": .string(text)],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func lines5() -> [String] {
    (1...5).map { userMsg("第\($0)句", String(format: "000%d", $0)) }
  }

  func makeHub(_ claudeDir: URL) -> ChatHub {
    ChatHub(options: .init(
      claudeDir: claudeDir,
      pollInterval: .milliseconds(40),
      watchInterval: .milliseconds(60)
    ))
  }

  func append(_ text: String, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
  }

  private func textOf(_ m: ChatMsg) -> String {
    if case .text(let t) = m.parts.first { return t }
    return ""
  }

  private func kindOf(_ e: HubEvent) -> String {
    switch e {
    case .append: "append"
    case .update: "update"
    case .reset(let fresh): "reset(\(fresh.count)条)"
    }
  }

  @Test func openReturnsLastLimitAndHasMore() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    let page = await hub.open(terminal: "t1", pid: pid, limit: 3)
    #expect(page?.messages.map(textOf) == ["第3句", "第4句", "第5句"])
    #expect(page?.hasMore == true)
    let full = await hub.open(terminal: "t1", pid: pid, limit: 50)
    #expect(full?.messages.count == 5)
    #expect(full?.hasMore == false)
  }

  @Test func historyPagesBackward() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    let page = await hub.open(terminal: "t1", pid: pid, limit: 3)  // 3,4,5
    let older = await hub.history(terminal: "t1", before: page!.messages[0].id, limit: 2)  // 1,2
    #expect(older?.messages.map(textOf) == ["第1句", "第2句"])
    #expect(older?.hasMore == false)
  }

  @Test func appendedLinesPushAppendThenSameIdBlockPushesUpdate() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    _ = await hub.open(terminal: "t1", pid: pid, limit: 50)
    let events = HubEventLog()
    _ = await hub.subscribe(terminal: "t1") { event in
      await events.append(event)
    }
    let assistant: (String, String) -> String = { text, uuid in
      let json: HcJSON = [
        "type": .string("assistant"), "uuid": .string(uuid),
        "timestamp": .string("2026-11-20T12:00:07.000Z"), "isSidechain": false,
        "message": ["id": .string("msg_x"), "role": .string("assistant"), "content": [["type": .string("text"), "text": .string(text)]]],
      ]
      return String(decoding: json.encoded(), as: UTF8.self) + "\n"
    }
    try append(userMsg("第6句", "0006") + "\n" + assistant("回复前半", "a0006") + "\n", to: jsonlPath(dir, sessionId: "sess-a"))
    try await Task.sleep(for: .milliseconds(300))
    try append(assistant("补充", "a0007") + "\n", to: jsonlPath(dir, sessionId: "sess-a"))  // 同 message.id 追加 block
    try await Task.sleep(for: .milliseconds(300))
    let all = await events.all
    #expect(all.map(kindOf) == ["append", "append", "update"])
    if case .update(let m) = all.last ?? .reset(fresh: []) {
      #expect(m.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } } == ["回复前半", "补充"])
    }
  }

  @Test func truncatedFilePushesReset() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    _ = await hub.open(terminal: "t1", pid: pid, limit: 50)
    let events = HubEventLog()
    _ = await hub.subscribe(terminal: "t1") { event in
      await events.append(event)
    }
    try (userMsg("重写", "0009") + "\n").write(to: jsonlPath(dir, sessionId: "sess-a"), atomically: true, encoding: .utf8)
    try await Task.sleep(for: .milliseconds(300))
    let all = await events.all
    #expect(all.contains { if case .reset = $0 { return true } else { return false } })
  }

  @Test func sessionSwitchPushesReset() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    _ = await hub.open(terminal: "t1", pid: pid, limit: 50)
    let events = HubEventLog()
    _ = await hub.subscribe(terminal: "t1") { event in
      await events.append(event)
    }
    try makeSession(claudeDir: dir, sessionId: "sess-b", lines: [userMsg("新会话第一句", "0010")])
    try await Task.sleep(for: .milliseconds(600))
    let all = await events.all
    #expect(all.contains { if case .reset = $0 { return true } else { return false } })
    let current = await hub.currentMessages(terminal: "t1")
    #expect(current?.map(textOf) == ["新会话第一句"])  // reader 已切到新会话
  }

  @Test func noSessionReturnsNil() async throws {
    let dir = try tempClaude()
    let hub = makeHub(dir)
    defer { Task { await hub.stop() } }
    let missing = await hub.open(terminal: "t1", pid: 99_999, limit: 50)
    #expect(missing == nil)
    let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string("no-file")]
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try String(decoding: pidJson.encoded(), as: UTF8.self).write(
      to: dir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
    )
    let noJsonl = await hub.open(terminal: "t1", pid: pid, limit: 50)
    #expect(noJsonl == nil)
  }

  @Test func lastSubscriberLeavingTearsDownEntry() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "sess-a", lines: lines5())
    let hub = makeHub(dir)
    _ = await hub.open(terminal: "t1", pid: pid, limit: 50)
    let drop = await hub.subscribe(terminal: "t1") { _ in }
    let before = await hub.openEntryCount
    #expect(before == 1)
    await drop()
    let after = await hub.openEntryCount
    #expect(after == 0)
    await hub.stop()
  }
}

actor HubEventLog {
  private(set) var all: [HubEvent] = []
  func append(_ e: HubEvent) {
    all.append(e)
  }
}
