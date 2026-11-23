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

  @Test func lastRecordTsReadsFinalCompleteLineTimestamp() throws {
    // 01 票「已工作」计时兜底锚：jsonl 末行 timestamp（epoch ms）。
    // 期望值取 epoch 锚定日期（1 天 = 86_400_000 ms + 1.25 s）可手算核对。
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "ts000000-0000-0000-0000-000000000001")
    let jsonl = [
      "{\"type\":\"user\",\"timestamp\":\"1970-01-01T00:00:00.500Z\"}",
      "{\"type\":\"assistant\",\"timestamp\":\"1970-01-02T00:00:01.250Z\"}",
      // 末尾半行（claude 正在写）：解析要跳过它取上一条完整记录
      "{\"type\":\"user\",\"timestamp\":\"1970-01-03T00:0",
    ].joined(separator: "\n")
    try jsonl.write(
      to: dir.appendingPathComponent("projects/-Users-demo-project/ts000000-0000-0000-0000-000000000001.jsonl"),
      atomically: true, encoding: .utf8
    )
    #expect(lastRecordTs(pid: pid, claudeDir: dir) == 86_401_250)
  }

  @Test func lastRecordTsNilWithoutTranscriptOrTimestamp() throws {
    let dir = try tempClaude()
    try makeSession(claudeDir: dir, sessionId: "ts000000-0000-0000-0000-000000000002", withTranscript: false)
    #expect(lastRecordTs(pid: pid, claudeDir: dir) == nil)
    // 有 jsonl 但没有一行带 timestamp → nil（易碎模块纪律：不抛错）
    try makeSession(claudeDir: dir, sessionId: "ts000000-0000-0000-0000-000000000003")
    try "{\"type\":\"user\"}\n{\"type\":\"assistant\"}".write(
      to: dir.appendingPathComponent("projects/-Users-demo-project/ts000000-0000-0000-0000-000000000003.jsonl"),
      atomically: true, encoding: .utf8
    )
    #expect(lastRecordTs(pid: pid, claudeDir: dir) == nil)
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
    try await Task.sleep(for: .milliseconds(100))  // 初值已回调
    try FileManager.default.removeItem(at: dir.appendingPathComponent("sessions/\(pid).json"))
    try await Task.sleep(for: .milliseconds(300))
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
    try await Task.sleep(for: .milliseconds(100))  // watcher 就位，初值已回调
    try makeSession(claudeDir: dir, sessionId: "new-session-0002")
    try await Task.sleep(for: .milliseconds(300))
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
