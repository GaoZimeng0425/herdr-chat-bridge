import Foundation
@testable import HerdrBridgeKit
import Testing

/// 词典与投影的一致性（agent-adapters 03；ADR 0001）：每种 agent 一份「同一段对话」的录制——你说一句、AI 一段正文、一次工具调用
/// 连它的结果、一条提示行——经各自的词典翻成中立行、再经同一份投影，必须得到逐字相同的中立行与整串。
/// 接缝是 `RowDictionary.rows(from:)`：新接入一种 agent = 往 `recordings` 里加一份它的录制（记录的编号按这段对话里的位置取
/// u1 / a1 / t1 / r1 / n1，时间戳也取同一个），期望值不动。各家用各的只有两处：工具名（Claude 的 Bash、omp 的 bash）——
/// 手机按名字认图标时不分大小写，工具名照 agent 自己的原样；工具结果那一行的编号——结果是独立记录的（Claude、omp）
/// 就用那条记录自己的 r1，结果跟调用同在一条消息里的（opencode）由那条消息的编号派生。
@Suite
struct RowDictionaryConsistencyTests {

  /// 一种 agent 的录制：它的词典 + 自家格式的记录。
  private protocol Conversation {
    var agent: String { get }
    /// 这段对话里那次调用的工具名，这种 agent 自己的叫法。
    var toolName: String { get }
    /// 这段对话里工具结果那一行的编号；结果是独立记录的 agent 用那条记录自己的（r1）。
    var resultsRow: String { get }
    func run() -> (rows: [NeutralRow], entries: [ProjectedEntry])
  }

  private struct Recording<D: RowDictionary>: Conversation {
    let agent: String
    let toolName: String
    var resultsRow = "r1"
    let dictionary: D
    let records: [D.Record]

    func run() -> (rows: [NeutralRow], entries: [ProjectedEntry]) {
      let rows = dictionary.rows(from: records)
      return (rows, TranscriptProjection.project(rows))
    }
  }

  @Test func sameConversationGivesTheSameNeutralRowsAndList() {
    let recordings: [any Conversation] = [
      Recording(agent: "claude-code", toolName: "Bash", dictionary: ClaudeRowDictionary(), records: claudeConversation()),
      Recording(agent: "omp", toolName: "bash", dictionary: OmpRowDictionary(), records: ompConversation()),
      Recording(
        agent: "opencode", toolName: "shell", resultsRow: "a2#r",
        dictionary: OpencodeRowDictionary(), records: opencodeConversation()),
    ]
    for recording in recordings {
      let (rows, entries) = recording.run()
      #expect(
        rows == expectedRows(tool: recording.toolName, results: recording.resultsRow),
        "\(recording.agent) 把这段对话翻成了别的中立行：\(rows)")
      #expect(
        entries == expectedEntries(tool: recording.toolName),
        "\(recording.agent) 这段对话的整串与期望不一样：\(entries)")
    }
  }

  // MARK: - 同一段对话

  private let ts = "2026-12-04T09:00:00.000Z"

  /// 中立行（所有 agent 相同，工具名与工具结果那一行的编号除外）。
  private func expectedRows(tool: String, results: String) -> [NeutralRow] {
    [
      NeutralRow(id: "u1", ts: ts, kind: .user(text: "把圆角改成 12dp", images: [], spokenId: "u1")),
      NeutralRow(id: "a1", ts: ts, kind: .assistant(parts: [.text("好，我来改。")], landedTools: [])),
      NeutralRow(
        id: "a2", ts: ts,
        kind: .assistant(parts: [.tool(id: "t1", name: tool, summary: "改 Theme.kt 的圆角", task: nil)], landedTools: ["t1"])),
      NeutralRow(
        id: results, ts: ts,
        kind: .toolResults(results: [NeutralToolResult(toolUseId: "t1", ok: true, preview: "改好了", createdTaskId: nil)], images: [])),
      NeutralRow(id: "n1", ts: ts, kind: .notice(.compacted)),
    ]
  }

  /// 整串（所有 agent 相同，工具名除外）：相邻的 AI 行成一条，工具结果回填到它的卡上，提示行单独一条。
  private func expectedEntries(tool: String) -> [ProjectedEntry] {
    [
      ProjectedEntry(id: "u1", ts: ts, kind: .user("把圆角改成 12dp")),
      ProjectedEntry(id: "a1", ts: ts, kind: .assistant([
        .text("好，我来改。"),
        .tool(ChatToolCall(toolUseId: "t1", name: tool, summary: "改 Theme.kt 的圆角", result: ChatToolResult(ok: true, preview: "改好了"))),
      ])),
      ProjectedEntry(id: "n1", ts: ts, kind: .notice(.compacted)),
    ]
  }

  /// Claude Code 会话文件里的这段对话（一条回复拆成两行；末尾多一行不该显示的压缩摘要）。
  private func claudeConversation() -> [ClaudeRowDictionary.Record] {
    let rows: [[String: HcJSON]] = [
      [
        "type": "user", "uuid": "u1", "timestamp": .string(ts),
        "message": ["role": "user", "content": "把圆角改成 12dp"],
      ],
      [
        "type": "assistant", "uuid": "a1", "timestamp": .string(ts),
        "message": [
          "id": "m1", "role": "assistant", "model": "claude-opus-5-5",
          "content": [["type": "text", "text": "好，我来改。"]],
        ],
      ],
      [
        "type": "assistant", "uuid": "a2", "timestamp": .string(ts),
        "message": [
          "id": "m1", "role": "assistant", "model": "claude-opus-5-5",
          "content": [[
            "type": "tool_use", "id": "t1", "name": "Bash",
            "input": ["description": "改 Theme.kt 的圆角", "command": "sed -i '' s/8dp/12dp/ Theme.kt"],
          ]],
        ],
      ],
      [
        "type": "user", "uuid": "r1", "timestamp": .string(ts),
        "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "改好了"]]],
      ],
      ["type": "system", "subtype": "compact_boundary", "uuid": "n1", "timestamp": .string(ts)],
      [
        "type": "user", "uuid": "x1", "timestamp": .string(ts), "isCompactSummary": true,
        "message": ["role": "user", "content": "此前讨论了…"],
      ],
    ]
    return rows
  }

  /// omp 会话文件里的这段对话（工具调用与它的结果是两份记录，靠调用号对上；末尾多一条不该显示的用量记录）。
  /// 形状照 omp 19.4.1 的真实会话（`Fixtures/omp/`）。
  private func ompConversation() -> [OmpRowDictionary.Record] {
    let rows: [[String: HcJSON]] = [
      [
        "type": "message", "id": "u1", "parentId": .null, "timestamp": .string(ts),
        "message": ["role": "user", "content": [["type": "text", "text": "把圆角改成 12dp"]], "attribution": "user"],
      ],
      [
        "type": "message", "id": "a1", "parentId": "u1", "timestamp": .string(ts),
        "message": ["role": "assistant", "stopReason": "stop", "content": [["type": "text", "text": "好，我来改。"]]],
      ],
      [
        "type": "message", "id": "a2", "parentId": "a1", "timestamp": .string(ts),
        "message": [
          "role": "assistant", "stopReason": "toolUse",
          "content": [[
            "type": "toolCall", "id": "t1", "name": "bash", "intent": "改 Theme.kt 的圆角",
            "arguments": ["i": "改 Theme.kt 的圆角", "command": "sed -i '' s/8dp/12dp/ Theme.kt"],
          ]],
        ],
      ],
      [
        "type": "message", "id": "r1", "parentId": "a2", "timestamp": .string(ts),
        "message": [
          "role": "toolResult", "toolCallId": "t1", "toolName": "bash",
          "content": [["type": "text", "text": "改好了"]],
        ],
      ],
      [
        "type": "compaction", "id": "n1", "parentId": "r1", "timestamp": .string(ts),
        "summary": "此前讨论了…", "firstKeptEntryId": "a1", "tokensBefore": 180_000, "tokensAfter": 40_000,
      ],
      [
        "type": "model_usage", "id": "x1", "parentId": "n1", "timestamp": .string(ts),
        "purpose": "title", "stopReason": "stop", "usage": ["input": 10, "output": 3],
      ],
    ]
    return rows
  }

  /// opencode 本机服务给出的这段对话（一次模型请求是一条 assistant 消息，工具调用与它的结果在同一个内容块里；末尾多一条
  /// 不该显示的 idle 标记）。形状照 opencode 2.4.5 的真实会话（`Fixtures/opencode/`）；时间戳是毫秒数，词典把它翻回同一个时刻。
  private func opencodeConversation() -> [OpencodeRowDictionary.Record] {
    let created: HcJSON = .number(1_796_374_800_000)
    let model: HcJSON = ["providerID": "opencode", "id": "claude-opus-5-5"]
    let rows: [[String: HcJSON]] = [
      ["id": "u1", "type": "user", "time": ["created": created], "text": "把圆角改成 12dp"],
      [
        "id": "a1", "type": "assistant", "time": ["created": created], "agent": "build", "model": model,
        "finish": "stop", "content": [["type": "text", "text": "好，我来改。"]],
      ],
      [
        "id": "a2", "type": "assistant", "time": ["created": created], "agent": "build", "model": model,
        "finish": "tool-calls",
        "content": [[
          "type": "tool", "id": "t1", "name": "shell", "executed": true,
          "time": ["created": created, "ran": created, "completed": created],
          "state": [
            "status": "completed",
            "input": ["command": "sed -i '' s/8dp/12dp/ Theme.kt", "description": "改 Theme.kt 的圆角"],
            "content": [["type": "text", "text": "改好了"]],
            "metadata": ["truncated": false, "exit": 0, "status": "completed"],
          ],
        ]],
      ],
      [
        "id": "n1", "type": "compaction", "time": ["created": created], "status": "completed", "reason": "auto",
        "summary": "此前讨论了…",
      ],
      ["id": "x1", "type": "idle", "time": ["created": created], "outcome": "succeeded"],
    ]
    return rows
  }
}
