import Foundation
// 222350c 的用例断言内部的 messageGroupKey（分页切点口径），要 testable 才看得见
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 归一化——逐条移植 bridge/test/transcript/normalize.test.ts（bun 版为规格）。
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

  let messages = normalizeRecords(Self.fixtureLines, terminal: "t16y")

  private func textParts(_ m: ChatMsg) -> [String] {
    m.parts.compactMap { if case .text(let t) = $0 { return t } else { return nil } }
  }

  private func allTexts(_ list: [ChatMsg]) -> [String] {
    list.flatMap(textParts)
  }

  private func toolPart(_ m: ChatMsg) -> ChatToolCall? {
    for part in m.parts {
      if case .tool(let call) = part { return call }
    }
    return nil
  }

  @Test func overallFourMessagesInFileOrder() {
    #expect(messages.map(\.role) == [.user, .assistant, .user, .assistant])
  }

  @Test func userStringContentBecomesBubble() {
    let m = messages[0]
    #expect(m.id == "u0001-0000-0000-0000-000000000001")
    #expect(m.role == .user)
    #expect(m.ts == "2026-11-20T10:00:01.000Z")
    #expect(m.terminal == "t16y")
    #expect(m.parts == [.text("帮我看下这个报错")])
  }

  @Test func sameMessageIdBlocksMergeInOrder() {
    let a = messages[1]
    #expect(a.id == "a0002-0000-0000-0000-000000000002")  // 首条记录的 uuid
    #expect(a.ts == "2026-11-20T10:00:02.000Z")  // 首条记录的时间
    // 05 票起 thinking block 产出思考块：fixture 首条记录（msg_demo_A）是纯
    // thinking（此前跳过），现排在最前
    #expect(a.parts.map {
      if case .text = $0 { return "text" }
      if case .reasoning = $0 { return "thinking" }
      return "tool"
    } == ["thinking", "text", "tool", "text"])
    #expect(textParts(a).first == "我来看下日志。")
    #expect(textParts(a).last == "找到了，是 app.py 第 3 行的拼写问题。")
  }

  @Test func toolUseSummaryAndLateToolResultAttach() {
    let tool = toolPart(messages[1])
    #expect(tool?.toolUseId == "toolu_demo_01")
    #expect(tool?.name == "Bash")
    #expect(tool?.summary == "看日志末尾")  // Bash 优先 input.description
    #expect(tool?.result == ChatToolResult(
      ok: true,
      preview: "Traceback (most recent call last):\n  File \"app.py\", line 3"
    ))
  }

  @Test func editSummaryUsesFileNameAndArrayContentPreview() {
    let tool = toolPart(messages[3])
    #expect(tool?.name == "Edit")
    #expect(tool?.summary == "app.py")
    #expect(tool?.result == ChatToolResult(ok: false, preview: "The file /tmp/demo/app.py has been updated."))
  }

  @Test func userInputStripsSystemTags() {
    #expect(messages[2].parts == [.text("那修一下吧")])
  }

  @Test func sidechainSubAgentSkipped() {
    #expect(!allTexts(messages).joined(separator: "\n").contains("子 agent"))
  }

  @Test func unknownTypesAndInjectedTextBlocksSkipped() {
    #expect(!allTexts(messages).joined(separator: "\n").contains("注入内容"))
    #expect(!messages.contains { $0.id == "at0011-0000-0000-0000-000000000011" })
  }

  @Test func badJsonLinesAreSkippedSilently() {
    let mixed = ["{\"garbage\":true}", "not even json"] + Self.fixtureLines
    let again = normalizeRecords(mixed, terminal: "t16y")
    #expect(again.count == 4)
    #expect(again == messages)
  }

  // MARK: - 思考块（thinking block → reasoning，05 票）

  @Test func thinkingBlockProducesReasoningPartInOrder() {
    let content = jsonEscaped([
      ["type": "thinking", "thinking": "先想清楚再动"],
      ["type": "text", "text": "结论如下"],
    ])
    let lines = [
      "{\"type\":\"assistant\",\"timestamp\":\"2026-11-22T10:00:00.000Z\",\"message\":{\"id\":\"think-1\",\"content\":PLACEHOLDER}}".replacingOccurrences(of: "PLACEHOLDER", with: content),
    ]
    let msgs = normalizeRecords(lines, terminal: "t")
    guard msgs.count == 1, msgs[0].parts.count == 2 else {
      Issue.record("thinking 与 text 各成 part、顺序保持")
      return
    }
    guard case .reasoning(let thinking)? = msgs[0].parts.first else {
      Issue.record("首个 part 应为思考块")
      return
    }
    #expect(thinking.text == "先想清楚再动")
    guard case .text(let text)? = msgs[0].parts.last else { return }
    #expect(text == "结论如下")
  }

  @Test func thinkingTextTruncatedTo2000() {
    let long = String(repeating: "考", count: 2_500)
    let content = jsonEscaped([["type": "thinking", "thinking": long]])
    let lines = [
      "{\"type\":\"assistant\",\"timestamp\":\"2026-11-22T10:00:00.000Z\",\"message\":{\"id\":\"think-2\",\"content\":PLACEHOLDER}}".replacingOccurrences(of: "PLACEHOLDER", with: content),
    ]
    guard case .reasoning(let thinking)? = normalizeRecords(lines, terminal: "t").first?.parts.first else {
      Issue.record("应为思考块")
      return
    }
    #expect(thinking.text.count == 2_001)  // 2000 + 省略号
  }

  /// 测试行内联 JSON 数组（jsonl content 字段是 JSON 字符串）。
  private func jsonEscaped(_ blocks: [[String: String]]) -> String {
    let data = try! JSONSerialization.data(withJSONObject: blocks)
    return String(data: data, encoding: .utf8)!
  }

  // MARK: - 排队标记（promptSource → queued，00 票）

  static let queuedFixturePath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // NormalizeTests.swift
    .deletingLastPathComponent()  // HerdrBridgeKitTests
    .appendingPathComponent("Fixtures/session-queued.jsonl")

  static let queuedFixtureLines: [String] = {
    guard let text = try? String(contentsOf: queuedFixturePath, encoding: .utf8) else { return [] }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }()

  @Test func queuedPromptSourceFlagsUserMessage() {
    let msgs = normalizeRecords(Self.queuedFixtureLines, terminal: "t9")
    #expect(msgs.map(\.id) == [
      "q0001-0000-0000-0000-000000000001",
      "q0002-0000-0000-0000-000000000002",
      "q0003-0000-0000-0000-000000000003",
    ])
    // 记录级 promptSource:"queued" → true；typed / 缺省（旧版本）→ nil
    #expect(msgs.map(\.queued) == [nil, true, nil])
  }

  /// isMeta 的 user 记录是系统注入（图片元信息、local-command-caveat），不是用户说的话
  /// （stateless-bridge 05：spike 01 的分组规则，否则分页切点会落进一条助手消息中间）。
  @Test func isMetaUserRecordIsNotABubble() {
    let lines = [
      #"{"type":"user","uuid":"u1","timestamp":"t","message":{"role":"user","content":"真问题"}}"#,
      #"{"type":"user","uuid":"m1","isMeta":true,"timestamp":"t","message":{"role":"user","content":"[Image: original 3024x1896]"}}"#,
    ]
    #expect(normalizeRecords(lines, terminal: "t1").map(\.id) == ["u1"])
  }

  /// 后台任务完成通知以 user 身份落盘（<task-notification> 块，外面还包着一段「[SYSTEM NOTIFICATION…]」
  /// 说明），整条是宿主注入，不是用户说的话——不开用户气泡，也不算一轮的起点（2026-11-28 pad 真机反馈）。
  @Test func taskNotificationIsNotABubble() {
    let lines = [
      #"{"type":"user","uuid":"u1","timestamp":"t","message":{"role":"user","content":"真问题"}}"#,
      #"{"type":"user","uuid":"n1","timestamp":"t","message":{"role":"user","content":"[SYSTEM NOTIFICATION - NOT USER INPUT]\nThis is an automated background-task event.\n<task-notification>\n<task-id>exec_1</task-id>\n<status>completed</status>\n</task-notification>"}}"#,
    ]
    #expect(normalizeRecords(lines, terminal: "t1").map(\.id) == ["u1"])
    #expect(messageGroupKey(lines[1]) == nil)
  }

  // MARK: - 任务变更（TaskCreate / TaskUpdate → 工具调用上的结构化字段；parity-1-discover 00）
  // 夹具与它的线上期望形态见 TasksFixture（TestSupport.swift），与回环契约测试共用一份。

  /// 线上形态的工具调用（归一化 → toProto），按出现顺序——断言落在客户端看得到的字段上。
  private func wireTools(_ lines: [String]) -> [Bridge_V1_ToolCall] {
    wireTools(normalizeRecords(lines, terminal: "t1"))
  }

  private func wireTools(_ messages: [ChatMsg]) -> [Bridge_V1_ToolCall] {
    messages.map(toProto).flatMap(\.parts).compactMap {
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
