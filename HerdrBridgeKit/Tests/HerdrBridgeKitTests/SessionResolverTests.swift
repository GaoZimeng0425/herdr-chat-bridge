import Foundation
import HerdrBridgeKit
import Testing

/// 会话解析——逐条移植 bridge/test/session/resolver.test.ts（bun 版为规格）。
@Suite
struct SessionResolverTests {

  let pid: Int32 = 60_554

  func tempClaude() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("claude-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  func makeSession(claudeDir: URL, sessionId: String, withTranscript: Bool = true) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: claudeDir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: claudeDir.appendingPathComponent("projects/-Users-demo-project"), withIntermediateDirectories: true
    )
    let pidJson: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sessionId), "status": .string("idle")]
    try String(decoding: pidJson.encoded(), as: UTF8.self).write(
      to: claudeDir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8
    )
    if withTranscript {
      try "".write(
        to: claudeDir.appendingPathComponent("projects/-Users-demo-project/\(sessionId).jsonl"),
        atomically: true, encoding: .utf8
      )
    }
  }

  @Test func pidToSessionIdGlobFindsJsonl() throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "0bf4a285-0000-0000-0000-000000000001")
    let resolved = resolveSession(pid: pid, claudeDir: dir)
    #expect(resolved?.pid == pid)
    #expect(resolved?.sessionId == "0bf4a285-0000-0000-0000-000000000001")
    #expect(resolved?.transcriptPath ==
      dir.appendingPathComponent("projects/-Users-demo-project/0bf4a285-0000-0000-0000-000000000001.jsonl"))
  }

  @Test func missingPidFileReturnsNil() throws {
    let dir = try tempClaude()
    #expect(resolveSession(pid: 99_999, claudeDir: dir) == nil)
  }

  @Test func jsonlNotYetWrittenKeepsSessionId() throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "0bf4a285-0000-0000-0000-000000000002", withTranscript: false)
    let resolved = resolveSession(pid: pid, claudeDir: dir)
    #expect(resolved?.sessionId == "0bf4a285-0000-0000-0000-000000000002")
    #expect(resolved?.transcriptPath == nil)
  }

  @Test func brokenPidJsonReturnsNil() throws {
    let dir = try tempClaude()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try "{broken".write(to: dir.appendingPathComponent("sessions/123.json"), atomically: true, encoding: .utf8)
    #expect(resolveSession(pid: 123, claudeDir: dir) == nil)
  }

  @Test func trailingResidueAfterObjectStillYieldsSessionId() throws {
    // 13 票：覆写变短留残尾。标题里的 `}` 和转义引号不能被当成对象边界。
    let dir = try tempClaude()
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions"), withIntermediateDirectories: true)
    try #"{"name":"修 {bug} \"x}\"","sessionId":"resid-0001","status":"idle"}}"#.write(
      to: dir.appendingPathComponent("sessions/321.json"), atomically: true, encoding: .utf8
    )
    #expect(resolveSession(pid: 321, claudeDir: dir)?.sessionId == "resid-0001")
  }

  @Test func watchSessionFiresNullWhenPidFileDisappears() async throws {
    // pid 文件消失（claude 退了）→ 回调 null（Open 流的跟随收到后保留已有内容）
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "gone-session-0001")
    let seen = ResolverLog()
    let watcher = watchSession(
      interval: .milliseconds(40), locate: { [pid] in resolveSession(pid: pid, claudeDir: dir) }
    ) { resolved in
      await seen.append(resolved?.sessionId ?? "null")
    }
    defer { watcher.stop() }
    _ = await awaitUntil { await !seen.all.isEmpty }  // 初值已回调（09 票：固定睡改等条件）
    try FileManager.default.removeItem(at: dir.appendingPathComponent("sessions/\(pid).json"))
    _ = await awaitUntil { await seen.all.last == "null" }
    let all = await seen.all
    #expect(all.first == "gone-session-0001")
    #expect(all.last == "null")
  }

  @Test func watchSessionFiresInitialThenOnChange() async throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "old-session-0001")
    let seen = ResolverLog()
    let watcher = watchSession(
      interval: .milliseconds(40), locate: { [pid] in resolveSession(pid: pid, claudeDir: dir) }
    ) { resolved in
      await seen.append(resolved?.sessionId ?? "null")
    }
    defer { watcher.stop() }
    _ = await awaitUntil { await !seen.all.isEmpty }  // watcher 就位，初值已回调（09 票）
    try makeSession(claudeDir: dir, sessionId: "new-session-0002")
    _ = await awaitUntil { await seen.all.last == "new-session-0002" }
    let all = await seen.all
    #expect(all.first == "old-session-0001")
    #expect(all.last == "new-session-0002")
  }
}

actor ResolverLog {
  private(set) var all: [String] = []
  func append(_ s: String) {
    all.append(s)
  }
}
