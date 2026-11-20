import Foundation
import HerdrBridgeKit
import Testing

/// 增量读取器——逐条移植 bridge/test/transcript/reader.test.ts（bun 版为规格）。
@Suite
struct TranscriptReaderTests {

  static let fixturePath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("bridge/test/transcript/fixtures/session-sample.jsonl")

  func tempFile(content: String? = nil) throws -> String {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tr-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let path = dir.appendingPathComponent("session.jsonl").path
    let text = try content ?? String(contentsOf: Self.fixturePath, encoding: .utf8)
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    return path
  }

  func append(_ text: String, to path: String) throws {
    let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data(text.utf8))
  }

  func userLine(_ text: String, _ n: String) -> String {
    let json: HcJSON = [
      "type": .string("user"), "uuid": .string("u00\(n)-0000-0000-0000-0000000000\(n)"),
      "timestamp": .string("2026-11-20T11:00:00.000Z"), "isSidechain": false,
      "message": ["role": .string("user"), "content": .string(text)],
    ]
    return String(decoding: json.encoded(), as: UTF8.self) + "\n"
  }

  func assistantTextLine(_ msgId: String, _ text: String, _ n: String) -> String {
    let json: HcJSON = [
      "type": .string("assistant"), "uuid": .string("a00\(n)-0000-0000-0000-0000000000\(n)"),
      "timestamp": .string("2026-11-20T11:00:01.000Z"), "isSidechain": false,
      "message": ["id": .string(msgId), "role": .string("assistant"), "content": [["type": .string("text"), "text": .string(text)]]],
    ]
    return String(decoding: json.encoded(), as: UTF8.self) + "\n"
  }

  func toolResultLine(_ toolUseId: String, _ preview: String) -> String {
    let json: HcJSON = [
      "type": .string("user"), "uuid": .string("ur-\(toolUseId)"), "timestamp": .string("2026-11-20T11:00:02.000Z"),
      "isSidechain": false,
      "message": [
        "role": .string("user"),
        "content": [["type": .string("tool_result"), "tool_use_id": .string(toolUseId), "content": .string(preview)]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self) + "\n"
  }

  private func textOf(_ part: ChatPart) -> String {
    if case .text(let t) = part { return t }
    return ""
  }

  @Test func readAllLoadsEverythingThenPollIsEmpty() throws {
    let reader = TranscriptReader(filePath: try tempFile(), terminal: "t16y")
    #expect(reader.readAll().count == 4)
    #expect(reader.poll() == TranscriptDelta(appended: [], updated: [], reset: false))
  }

  @Test func appendedFullLinesComeBackAsAppended() throws {
    let path = try tempFile()
    let reader = TranscriptReader(filePath: path, terminal: "t16y")
    _ = reader.readAll()
    try append(userLine("第二个问题", "21") + assistantTextLine("msg_demo_C", "回答", "22"), to: path)
    let delta = reader.poll()
    #expect(!delta.reset)
    #expect(delta.appended.map { $0.parts } == [[.text("第二个问题")], [.text("回答")]])
    #expect(delta.updated.isEmpty)
  }

  @Test func lateToolResultAttachesBackAsUpdated() throws {
    let path = try tempFile()
    let reader = TranscriptReader(filePath: path, terminal: "t16y")
    _ = reader.readAll()
    try append(toolResultLine("toolu_demo_01", "迟到的结果"), to: path)
    let delta = reader.poll()
    #expect(delta.appended.isEmpty)
    #expect(delta.updated.map(\.id) == ["a0002-0000-0000-0000-000000000002"])
    var preview: String?
    for part in delta.updated[0].parts {
      if case .tool(let call) = part { preview = call.result?.preview }
    }
    #expect(preview == "迟到的结果")
  }

  @Test func halfLineHeldUntilNewlineArrives() throws {
    let path = try tempFile()
    let reader = TranscriptReader(filePath: path, terminal: "t16y")
    _ = reader.readAll()
    let full = userLine("完整的一句", "31")
    let half = full.utf8.count / 2  // 前半不含换行
    try append(String(full.prefix(half)), to: path)
    #expect(reader.poll().appended.isEmpty)
    try append(String(full.dropFirst(half)), to: path)  // 后半以换行收尾
    let delta = reader.poll()
    #expect(delta.appended.count == 1)
    #expect(delta.appended[0].parts.map(textOf) == ["完整的一句"])
  }

  @Test func truncatedFileMeansRewrite() throws {
    let path = try tempFile()
    let reader = TranscriptReader(filePath: path, terminal: "t16y")
    _ = reader.readAll()
    try "x".write(toFile: path, atomically: true, encoding: .utf8)  // 先清空写短内容
    try userLine("重写后的唯一一句", "41").write(toFile: path, atomically: true, encoding: .utf8)
    let delta = reader.poll()
    #expect(delta.reset)
    #expect(delta.appended.count == 1)
    #expect(delta.appended[0].parts.map(textOf) == ["重写后的唯一一句"])
    #expect(!reader.poll().reset)  // 重置后回到正常增量
  }

  @Test func sameMessageIdNewBlockComesBackAsUpdated() throws {
    let path = try tempFile()
    let reader = TranscriptReader(filePath: path, terminal: "t16y")
    _ = reader.readAll()
    try append(assistantTextLine("msg_demo_A", "补充一句", "51"), to: path)
    let delta = reader.poll()
    #expect(delta.appended.isEmpty)
    #expect(delta.updated.map(\.id) == ["a0002-0000-0000-0000-000000000002"])
    #expect(delta.updated[0].parts.compactMap(textOf).contains("补充一句"))
  }
}
