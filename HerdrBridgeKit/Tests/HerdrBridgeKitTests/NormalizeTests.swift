import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 会话记录的显示规则落在投影层（message-model 09 起旧归一化 `TranscriptNormalizer` 删除）：这里沿用
/// bridge/test/transcript/normalize.test.ts 移植来的夹具与用例，断言改到投影出的整串上——
/// 工具摘要 / 结果预览、思考截断、sidechain 与注入内容跳过、isMeta 与任务通知不成气泡、任务变更的线上形态。
/// fixture 原随 bridge TS 树，cutover 迁入 kit（真实记录形状 claude 2.1.327 抓样，内容虚构）。
@Suite
struct NormalizeTests {

  static let fixturePath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // NormalizeTests.swift
    .deletingLastPathComponent()  // HerdrBridgeKitTests
    .deletingLastPathComponent()  // Tests
    .appendingPathComponent("Tests/Fixtures/session-sample.jsonl")

  static let fixtureLines: [String] = {
    // fixture 在仓内随 commit 走：缺失 = 构建破损，大声死优于静默空数组
    // （cutover 迁路径时静默吞过错层，下游下标越界崩得更远——教训钉死）
    guard let text = try? String(contentsOf: fixturePath, encoding: .utf8) else {
      fatalError("fixture 缺失: \(fixturePath.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }()

  /// 逐行解析（坏行跳过）后一次性投影。
  static func project(_ lines: [String]) -> [ProjectedEntry] {
    TranscriptProjection.project(ClaudeRowDictionary().rows(from: lines.compactMap { HcJSON.parse(Data($0.utf8))?.object }))
  }

  let entries = NormalizeTests.project(NormalizeTests.fixtureLines)

  private func parts(_ entry: ProjectedEntry) -> [ChatPart] {
    if case .assistant(let parts) = entry.kind { return parts }
    return []
  }

  private func userText(_ entry: ProjectedEntry) -> String? {
    if case .user(let text, _) = entry.kind { return text }
    return nil
  }

  private func textParts(_ entry: ProjectedEntry) -> [String] {
    parts(entry).compactMap { if case .text(let t) = $0 { return t } else { return nil } }
  }

  private func allTexts(_ list: [ProjectedEntry]) -> [String] {
    list.flatMap { textParts($0) + [userText($0)].compactMap { $0 } }
  }

  private func toolPart(_ entry: ProjectedEntry) -> ChatToolCall? {
    for part in parts(entry) {
      if case .tool(let call) = part { return call }
    }
    return nil
  }

  private func kinds(_ list: [ProjectedEntry]) -> [String] {
    list.map {
      switch $0.kind {
      case .user: "user"
      case .assistant: "ai"
      case .notice: "notice"
      }
    }
  }

  /// 夹具第 7 行的斜杠命令显示成命令名（06 起的规则，见 ProjectedBranchesTests）；工具结果行把同一 message.id 的
  /// 回复断成前后两条；sidechain、未知类型、数组形态的注入文字不出条目。
  @Test func overallEntriesInFileOrder() {
    #expect(kinds(entries) == ["user", "ai", "ai", "user", "ai"])
    #expect(entries.map(\.id) == [
      "u0001-0000-0000-0000-000000000001", "a0002-0000-0000-0000-000000000002",
      "a0006-0000-0000-0000-000000000006", "u0007-0000-0000-0000-000000000007",
      "a0012-0000-0000-0000-000000000012",
    ])
  }

  @Test func userStringContentBecomesBubble() {
    let e = entries[0]
    #expect(e.id == "u0001-0000-0000-0000-000000000001")
    #expect(e.ts == "2026-11-20T10:00:01.000Z")
    #expect(e.kind == .user("帮我看下这个报错"))
  }

  @Test func sameMessageIdBlocksMergeInOrderUntilAToolResult() {
    let a = entries[1]
    #expect(a.id == "a0002-0000-0000-0000-000000000002")  // 首行的 uuid
    #expect(a.ts == "2026-11-20T10:00:02.000Z")  // 首行的时间
    // 纯 thinking 的首行出思考块、排在最前
    #expect(parts(a).map {
      if case .text = $0 { return "text" }
      if case .reasoning = $0 { return "thinking" }
      return "tool"
    } == ["thinking", "text", "tool"])
    #expect(textParts(a) == ["我来看下日志。"])
    #expect(textParts(entries[2]) == ["找到了，是 app.py 第 3 行的拼写问题。"])
  }

  @Test func toolUseSummaryAndLateToolResultAttach() {
    let tool = toolPart(entries[1])
    #expect(tool?.toolUseId == "toolu_demo_01")
    #expect(tool?.name == "Bash")
    #expect(tool?.summary == "看日志末尾")  // Bash 优先 input.description
    #expect(tool?.result == ChatToolResult(
      ok: true,
      preview: "Traceback (most recent call last):\n  File \"app.py\", line 3"
    ))
  }

  @Test func editSummaryUsesFileNameAndArrayContentPreview() {
    let tool = toolPart(entries[4])
    #expect(tool?.name == "Edit")
    #expect(tool?.summary == "app.py")
    #expect(tool?.result == ChatToolResult(ok: false, preview: "The file /tmp/demo/app.py has been updated."))
    #expect(textParts(entries[4]) == ["改好了"])
  }

  @Test func userInputStripsSystemTags() {
    let lines = [
      #"{"type":"user","uuid":"u1","timestamp":"t","message":{"role":"user","content":"<system-reminder>内部提醒不要展示</system-reminder>\n那修一下吧"}}"#,
    ]
    #expect(Self.project(lines).map(\.kind) == [.user("那修一下吧")])
  }

  @Test func sidechainSubAgentSkipped() {
    #expect(!allTexts(entries).joined(separator: "\n").contains("子 agent"))
  }

  @Test func unknownTypesAndInjectedTextBlocksSkipped() {
    #expect(!allTexts(entries).joined(separator: "\n").contains("注入内容"))
    #expect(!entries.contains { $0.id == "at0011-0000-0000-0000-000000000011" })
    #expect(!entries.contains { $0.id == "u0014-0000-0000-0000-000000000014" })
  }

  @Test func badJsonLinesAreSkippedSilently() {
    let mixed = ["{\"garbage\":true}", "not even json"] + Self.fixtureLines
    let again = Self.project(mixed)
    #expect(again.count == 5)
    #expect(again == entries)
  }

  // MARK: - 思考块（thinking block → reasoning，05 票）

  @Test func thinkingBlockProducesReasoningPartInOrder() {
    let content = jsonEscaped([
      ["type": "thinking", "thinking": "先想清楚再动"],
      ["type": "text", "text": "结论如下"],
    ])
    let lines = [
      "{\"type\":\"assistant\",\"uuid\":\"think-1\",\"timestamp\":\"2026-11-22T10:00:00.000Z\",\"message\":{\"id\":\"think-1\",\"content\":PLACEHOLDER}}".replacingOccurrences(of: "PLACEHOLDER", with: content),
    ]
    let list = Self.project(lines)
    #expect(list.count == 1)
    #expect(list.first.map(parts) == [.reasoning(ChatThinking(text: "先想清楚再动")), .text("结论如下")])
  }

  @Test func thinkingTextTruncatedTo2000() {
    let long = String(repeating: "考", count: 2_500)
    let content = jsonEscaped([["type": "thinking", "thinking": long]])
    let lines = [
      "{\"type\":\"assistant\",\"uuid\":\"think-2\",\"timestamp\":\"2026-11-22T10:00:00.000Z\",\"message\":{\"id\":\"think-2\",\"content\":PLACEHOLDER}}".replacingOccurrences(of: "PLACEHOLDER", with: content),
    ]
    guard case .reasoning(let thinking)? = Self.project(lines).first.map(parts)?.first else {
      Issue.record("应为思考块")
      return
    }
    #expect(thinking.text == String(repeating: "考", count: 2_000) + "…")  // 2000 + 省略号
  }

  /// 测试行内联 JSON 数组（jsonl content 字段是 JSON 字符串）。
  private func jsonEscaped(_ blocks: [[String: String]]) -> String {
    let data = try! JSONSerialization.data(withJSONObject: blocks)
    return String(data: data, encoding: .utf8)!
  }

  /// isMeta 的 user 记录是系统注入（图片元信息、local-command-caveat），不是用户说的话。
  @Test func isMetaUserRecordIsNotABubble() {
    let lines = [
      #"{"type":"user","uuid":"u1","timestamp":"t","message":{"role":"user","content":"真问题"}}"#,
      #"{"type":"user","uuid":"m1","isMeta":true,"timestamp":"t","message":{"role":"user","content":"[Image: original 3024x1896]"}}"#,
    ]
    #expect(Self.project(lines).map(\.id) == ["u1"])
  }

  /// 后台任务完成通知以 user 身份落盘（<task-notification> 块，外面还包着一段「[SYSTEM NOTIFICATION…]」
  /// 说明），整条是宿主注入，不是用户说的话——不开用户气泡（2026-11-28 pad 真机反馈）。
  @Test func taskNotificationIsNotABubble() {
    let lines = [
      #"{"type":"user","uuid":"u1","timestamp":"t","message":{"role":"user","content":"真问题"}}"#,
      #"{"type":"user","uuid":"n1","timestamp":"t","message":{"role":"user","content":"[SYSTEM NOTIFICATION - NOT USER INPUT]\nThis is an automated background-task event.\n<task-notification>\n<task-id>exec_1</task-id>\n<status>completed</status>\n</task-notification>"}}"#,
    ]
    #expect(Self.project(lines).map(\.id) == ["u1"])
  }

  // MARK: - 任务变更（TaskCreate / TaskUpdate → 工具调用上的结构化字段；parity-1-discover 00）
  // 夹具与它的线上期望形态见 TasksFixture（TestSupport.swift），与回环契约测试共用一份。

  /// 线上形态的工具调用（投影 → toProto），按出现顺序——断言落在客户端看得到的字段上。
  private func wireTools(_ lines: [String]) -> [Bridge_V1_ToolCall] {
    Self.project(lines).flatMap(parts).map(toProto).compactMap {
      if case .tool(let call)? = $0.kind { return call }
      return nil
    }
  }

  @Test func taskToolsCarryStructuredChangeOnTheWire() {
    #expect(wireTools(TasksFixture.lines).map(\.task) == TasksFixture.expectedTasks)
  }

  @Test func taskCreateWaitsForItsResultNumber() {
    // 结果还没落盘：创建没有编号 → 不带字段；更新的编号与状态入参里就有，调用一出现就带
    let beforeResults = TasksFixture.lines.filter { !$0.contains(#""tool_result""#) }
    #expect(wireTools(beforeResults).map(\.task) == [
      nil, nil,
      .taskStatus(.with { $0.id = 1; $0.status = "in_progress" }),
      .taskStatus(.with { $0.id = 9; $0.status = "completed" }),
      nil, nil,
    ])
  }

  @Test func taskIdAcceptsNumbersButNotFractionsOrWords() {
    // taskId 实测是字符串 "3"，数字也认；小数、非数字串、创建没有标题 → 静默跳过，不报错
    let lines = [
      #"{"type":"assistant","uuid":"a1","timestamp":"t","message":{"id":"m1","content":[{"type":"tool_use","id":"n1","name":"TaskUpdate","input":{"taskId":3,"status":"completed"}},{"type":"tool_use","id":"f1","name":"TaskUpdate","input":{"taskId":1.5,"status":"completed"}},{"type":"tool_use","id":"x1","name":"TaskUpdate","input":{"taskId":"abc","status":"completed"}},{"type":"tool_use","id":"x2","name":"TaskCreate","input":{"description":"没有标题"}}]}}"#,
    ]
    #expect(wireTools(lines).map(\.task) == [
      .taskStatus(.with { $0.id = 3; $0.status = "completed" }), nil, nil, nil,
    ])
  }

  // MARK: - 上下文窗口表 / effort / usage 易碎解析（session-card-v2）

  @Test func contextWindowTableCoversFamiliesSuffixesAndUnknown() {
    let cases: [(String, Int64)] = [
      ("opus-5-5", 1_000_000),
      ("claude-opus-5-5", 1_000_000),
      ("sonnet-5-5", 1_000_000),
      ("haiku-5-5", 1_000_000),
      ("opus-4-7", 1_000_000),
      ("opus-4-8", 1_000_000),
      ("fable-5-2", 1_000_000),
      // 5 系按系列认：出了新的小版本不用改表（2026-12 的 5.6 曾因不在表里，手机上的上下文环全灰）
      ("claude-opus-5-6", 1_000_000),
      ("sonnet-5-6", 1_000_000),
      ("opus-5", 1_000_000),
      ("opus-5-6-20261221", 1_000_000),
      ("opus-5-20261221", 1_000_000),
      ("haiku-5-9", 1_000_000),
      // 没见过的大版本、不是这几个系列的不猜
      ("opus-6", 0),
      ("opus-55", 0),
      ("custom-5-6", 0),
      ("mythos-5-1", 1_000_000),
      ("opus-4-6", 200_000),
      ("sonnet-4-6", 200_000),
      ("opus-4-5-20251101", 200_000),
      ("sonnet-4-5@20250929", 200_000),
      ("haiku-4-5-20251001", 200_000),
      ("sonnet-4-6[1m]", 1_000_000),
      ("  OPUS-4-6[1M] ", 1_000_000),
      ("custom-unknown-9", 0),
      ("", 0),
      ("   ", 0),
    ]
    for (model, expected) in cases {
      #expect(contextWindowTokens(forModel: model) == expected, "model=\(model)")
    }
  }

  @Test func effortAndUsageSkipMalformedSyntheticAndSidechain() {
    let valid: [String: HcJSON] = [
      "type": "assistant",
      "isSidechain": false,
      "effort": "  high ",
      "message": [
        "model": "claude-opus-5-5",
        "usage": [
          "input_tokens": 10,
          "cache_creation_input_tokens": 200,
          "cache_read_input_tokens": 3_000,
          "output_tokens": 999,
        ],
      ],
    ]
    #expect(recordEffort(valid) == "high")
    #expect(assistantContextUsed(valid) == 3_210)

    // sidechain 跳过
    let sidechain: [String: HcJSON] = [
      "type": "assistant", "isSidechain": true, "effort": "low",
      "message": ["model": "claude-opus-5-5", "usage": ["input_tokens": 50]],
    ]
    #expect(recordEffort(sidechain) == nil)
    #expect(assistantContextUsed(sidechain) == nil)

    // <synthetic> 跳过 usage；effort 空白 / 非字符串跳过
    let synthetic: [String: HcJSON] = [
      "type": "assistant", "effort": "   ",
      "message": ["model": "<synthetic>", "usage": ["input_tokens": 50]],
    ]
    #expect(recordEffort(synthetic) == nil)
    #expect(assistantContextUsed(synthetic) == nil)

    let malformed: [String: HcJSON] = [
      "type": "assistant", "effort": 123,
      "message": [
        "model": "claude-opus-5-5",
        "usage": ["input_tokens": "bad", "cache_creation_input_tokens": -50, "cache_read_input_tokens": 10],
      ],
    ]
    #expect(recordEffort(malformed) == nil)
    #expect(assistantContextUsed(malformed) == 0)  // 负和钳到 0

    let missingUsage: [String: HcJSON] = [
      "type": "assistant", "message": ["model": "claude-opus-5-5"],
    ]
    #expect(assistantContextUsed(missingUsage) == nil)
  }
}
