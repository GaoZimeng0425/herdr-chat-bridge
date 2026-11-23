import Foundation
import Testing

@testable import HerdrBridgeKit

/// 10 票：权限请求 ↔ tool_use 关联（易碎逻辑模块，纯文件输入 → 关联结果）。
@Suite
struct ToolUseCorrelationTests {

  let input: HcJSON = ["command": "ls -la"]

  func toolUse(_ id: String, name: String = "Bash", input: HcJSON? = nil) -> String {
    let json: HcJSON = [
      "type": "assistant",
      "message": ["role": "assistant", "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": input ?? self.input]]],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func toolResult(_ id: String) -> String {
    let json: HcJSON = [
      "type": "user",
      "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": .string(id), "content": "ok"]]],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }

  func file(_ lines: [String], trailing: String = "\n") throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("corr-\(UUID().uuidString).jsonl")
    try (lines.joined(separator: "\n") + trailing).write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  func offset(ofLine index: Int, in lines: [String]) -> Int {
    lines.prefix(index).reduce(0) { $0 + $1.utf8.count + 1 }
  }

  @Test func picksLastUnansweredMatchingToolUse() throws {
    let lines = [
      toolUse("old"), toolResult("old"),
      toolUse("mine"),
      toolUse("other", input: ["command": "pwd"]),
      toolUse("edit", name: "Edit"),
      "坏行 {",
    ]
    let found = findPendingToolUse(path: try file(lines), name: "Bash", input: input)
    #expect(found?.id == "mine")
    #expect(found?.offset == offset(ofLine: 2, in: lines))
  }

  @Test func skipsIdsClaimedByOtherPending() throws {
    let lines = [toolUse("a"), toolUse("b")]
    let path = try file(lines)
    #expect(findPendingToolUse(path: path, name: "Bash", input: input)?.id == "b")
    #expect(findPendingToolUse(path: path, name: "Bash", input: input, excluding: ["b"])?.id == "a")
    #expect(findPendingToolUse(path: path, name: "Bash", input: input, excluding: ["a", "b"]) == nil)
  }

  @Test func readsAcrossSmallChunksAndAllAnsweredMeansNone() throws {
    let big = String(repeating: "x", count: 300)
    let lines = [toolUse("mine"), toolUse("pad", input: ["command": .string(big)]), toolResult("pad")]
    let path = try file(lines)
    let found = findPendingToolUse(path: path, name: "Bash", input: input, chunkSize: 16)
    #expect(found?.id == "mine")
    #expect(found?.offset == 0)
    let answered = try file(lines + [toolResult("mine")])
    #expect(findPendingToolUse(path: answered, name: "Bash", input: input, chunkSize: 16) == nil)
  }

  @Test func scannerOnlyReportsCompleteResultLinesForItsId() throws {
    let path = try file([toolUse("mine")])
    var scanner = ToolResultScanner(path: path, offset: 0, toolUseId: "mine")
    do { let saw = scanner.sawResult(); #expect(!saw) }
    let handle = try FileHandle(forWritingTo: path)
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: Data((toolResult("someone-else") + "\n").utf8))
    do { let saw = scanner.sawResult(); #expect(!saw) }
    let line = toolResult("mine")
    let half = line.utf8.count / 2
    try handle.write(contentsOf: Data(line.utf8.prefix(half)))
    do { let saw = scanner.sawResult(); #expect(!saw) }  // 半行不算
    try handle.write(contentsOf: Data(line.utf8.dropFirst(half)) + Data("\n".utf8))
    try handle.close()
    let saw = scanner.sawResult()
    #expect(saw)
  }
}
