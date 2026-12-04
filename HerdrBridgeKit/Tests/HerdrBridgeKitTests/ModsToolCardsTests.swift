import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 06：工具一开始执行就出卡片（名称 + 一句话说明）。用户环境里模型调的是 REPL / Poll 外壳，
/// 真正的工具由引擎补写成「合成行」——外壳不出卡（用户 2026-12-01 定，历史同一口径），卡片上是真正的工具名。
/// 实测形状见 `.scratch/mods-live-channel/evidence/06-tool-calls.md`。进行中工具卡在新路上的显示与取代见
/// `ProjectedInProgressTests`；这里留上报格式与历史一侧的口径。
extension ModsLiveChannelTests {

  /// 工具上报缺调用号或工具名就整条认不出（跳过并记形状，不出半张卡）；入参缺省按空对象算。
  @Test func toolReportsNeedAnIdAndAName() {
    func parse(_ tool: HcJSON) -> ModsReport? {
      ModsReport.parse(["v": 1, "ev": "tool", "sid": "s", "t": 1, "tool": tool])
    }
    #expect(parse(["name": "Bash", "input": [:]]) == nil)
    #expect(parse(["id": "", "name": "Bash"]) == nil)
    #expect(parse(["id": "repl_1", "input": [:]]) == nil)
    #expect(parse(["id": "repl_1", "name": ""]) == nil)
    #expect(parse(["id": "repl_1", "name": "Bash"])?.event == .tool(id: "repl_1", name: "Bash", summary: "Bash"))
    // 工具卡不经正文片段开：delta 报工具种类认不出
    let delta: HcJSON = [
      "v": 1, "ev": "delta", "sid": "s", "t": 1, "step": ["turn": "t", "index": 0], "block": 1, "kind": "tool",
      "text": "x",
    ]
    #expect(ModsReport.parse(delta) == nil)
  }
}

extension ModsLiveChannelTests.World {

  /// Mods 的 tool 上报（tool.call 到达时：调用号、真正的工具名、截断过的入参）。
  func tool(
    _ id: String, _ name: String, _ input: HcJSON = [:], term: String? = "t1", agentId: String? = nil
  ) -> ModsReport {
    report([
      "v": 1, "ev": "tool", "sid": .string(sessionId), "term": str(term), "agentId": str(agentId), "t": 1,
      "tool": ["id": .string(id), "name": .string(name), "input": input],
    ])
  }
}

/// 历史这一侧的同一口径（06 票，用户 2026-12-01 定）：REPL / Poll 外壳不出卡，它们的结果也挂不上任何卡；
/// 引擎补写的合成行（真正的工具）自成一条消息，结果照常回填。实测形状（p06，Claude Code 2.1.332）。
@Suite
struct ReplShellHistoryTests {

  static func line(_ json: HcJSON) -> String { String(decoding: json.encoded(), as: UTF8.self) }

  static let lines: [String] = [
    line(["type": "assistant", "uuid": "a-think", "message": [
      "id": "msg_1", "model": "claude-opus-5-5", "content": [["type": "thinking", "thinking": "", "signature": "x"]]]]),
    line(["type": "assistant", "uuid": "a-repl", "message": [
      "id": "msg_1", "model": "claude-opus-5-5",
      "content": [["type": "tool_use", "id": "toolu_r", "name": "REPL", "input": ["code": "await tools.Bash({command: 'ls'})"]]]]]),
    line(["type": "assistant", "uuid": "a-poll", "message": [
      "id": "msg_1", "model": "claude-opus-5-5",
      "content": [["type": "tool_use", "id": "toolu_p", "name": "Poll", "input": [:]]]]]),
    line(["type": "user", "uuid": "r-repl", "message": [
      "role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu_r", "content": "(dispatched #1)"]]]]),
    line(["type": "user", "uuid": "r-poll", "message": [
      "role": "user", "content": [["type": "tool_result", "tool_use_id": "toolu_p", "content": "<system>…</system>"]]]]),
    line(["type": "assistant", "uuid": "s-bash", "message": [
      "id": "6da0dcdf-3017-4f38-b000-000000000001", "model": "<synthetic>",
      "content": [["type": "tool_use", "id": "repl_1", "name": "Bash", "input": ["command": "ls /nope"]]]]]),
    line(["type": "user", "uuid": "r-bash", "message": [
      "role": "user",
      "content": [["type": "tool_result", "tool_use_id": "repl_1", "content": "Exit code 1", "is_error": true]]]]),
  ]

  @Test func onlyTheRealToolShows() {
    let entries = TranscriptProjection.project(ClaudeRowDictionary().rows(from: Self.lines.compactMap { HcJSON.parse(Data($0.utf8))?.object }))
    let tools = entries.flatMap { entry -> [String] in
      guard case .assistant(let parts) = entry.kind else { return [] }
      return parts.compactMap { part -> String? in
        guard case .tool(let call) = part else { return nil }
        return "\(entry.id):\(call.name):\(call.result.map { $0.ok ? "ok" : "error:\($0.preview)" } ?? "-")"
      }
    }
    #expect(tools == ["s-bash:Bash:error:Exit code 1"])
    // 外壳与空思考不出任何条目：整串只有合成行那一条
    #expect(entries.map(\.id) == ["s-bash"])
  }
}
