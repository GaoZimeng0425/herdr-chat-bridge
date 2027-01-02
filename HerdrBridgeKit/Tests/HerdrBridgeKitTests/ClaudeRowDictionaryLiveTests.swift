import Foundation
@testable import HerdrBridgeKit
import Testing

/// Claude 词典的实时侧（agent-adapters 04）：Mods 的一份上报 → 中立事件。这里只钉「这份上报算什么事件」——落盘的行怎么翻、
/// 它取代哪些进行中的块、排队的那几句怎么对上原文；事件接到整串与进行中区域上之后的画面归投影（Projected*Tests 走端到端）。
@Suite
struct ClaudeRowDictionaryLiveTests {

  static let step = ModsStep(turn: "turn-1", index: 0)
  let time = Date(timeIntervalSince1970: 1_764_666_000)
  var ts: String { time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)) }

  // MARK: - 造上报的小工具

  private func obj(_ fields: [String: HcJSON]) -> HcJSON { .object(fields) }

  private func text(_ s: String) -> HcJSON { ["type": "text", "text": .string(s)] }

  private func thinking(_ s: String) -> HcJSON { ["type": "thinking", "thinking": .string(s)] }

  private func toolUse(_ id: String, _ name: String, _ input: [String: HcJSON] = [:]) -> HcJSON {
    obj(["type": "tool_use", "id": .string(id), "name": .string(name), "input": obj(input)])
  }

  private func toolResult(_ id: String, _ content: String) -> HcJSON {
    obj(["type": "tool_result", "tool_use_id": .string(id), "content": .string(content)])
  }

  /// 原样转发的一行（请求形态的 message）。
  private func row(
    _ door: String, uuid: String? = "u1", content: HcJSON, origin: [String: HcJSON] = [:], step: ModsStep? = nil,
    agentId: String? = nil, name: String? = nil
  ) -> ModsReport {
    var message: [String: HcJSON] = [
      "type": .string(door == "response" ? "assistant" : "user"),
      "role": .string(door == "response" ? "assistant" : "user"),
      "content": content,
    ]
    if let name { message["name"] = .string(name) }
    return ModsReport(
      sessionId: "s1", terminal: "t1", agentId: agentId, time: time,
      event: .row(ModsRow(door: door, origin: origin, uuid: uuid, agentId: agentId, step: step, message: message, time: time)))
  }

  private func queue(_ text: String) -> ModsReport {
    row("queue", uuid: "q", content: .string(text), origin: ["kind": "engine"])
  }

  /// 插进这一轮的附件：只带包给模型的渲染文本（01 实测）。
  private func delivery(_ uuid: String?, _ spoken: String, kind: String = "composer") -> ModsReport {
    row(
      "delivery", uuid: uuid, content: .string("The user sent a new message while you were working:\n\(spoken)"),
      origin: ["kind": .string(kind)], name: "queued_command")
  }

  private func spoken(_ id: String, _ text: String) -> NeutralRow {
    NeutralRow(id: id, ts: ts, kind: .user(text: text, images: [], spokenId: id))
  }

  private let steering = "The user sent a new message while you were working:\n"

  /// 事件序列里那一条落盘的行（序列的头一个不是它 → nil）。
  private func landed(_ events: [NeutralEvent]) -> LandedRow? {
    guard case .landed(let row)? = events.first else { return nil }
    return row
  }

  // MARK: - 落盘的行

  /// AI 的一行：翻成 AI 行（与读文件同一种），带上它取代什么——同一次请求里写到工具块为止、它调用的工具卡。
  @Test func assistantRowLandsWithWhatItSupersedes() {
    var dictionary = ClaudeRowDictionary()
    let report = row(
      "response", uuid: "a1", content: .array([thinking("想"), text("好"), toolUse("t1", "Bash", ["command": "ls"])]),
      origin: ["model": "claude-opus-5-5"], step: Self.step)
    #expect(
      dictionary.events(from: report)
        == [
          .landed(LandedRow(
            id: "a1",
            row: NeutralRow(
              id: "a1", ts: ts,
              kind: .assistant(parts: [.thinking("想"), .text("好"), .tool(id: "t1", name: "Bash", summary: "ls", task: nil)], landedTools: ["t1"],
                reply: ReplyConfig(model: "opus-5-5", modelName: "Opus 5.5"))),
            effect: .assistant(step: Self.step, frontier: 2, toolIds: ["t1"])))
        ])

    // 合成行（REPL 层的调用、API 出错）：认 origin 里的 model，翻成提示行
    let apiError = row("response", uuid: "e1", content: .array([text("API Error: 529")]), origin: ["model": "<synthetic>"])
    #expect(
      landed(dictionary.events(from: apiError))?.row
        == NeutralRow(id: "e1", ts: ts, kind: .notice(.apiError("API Error: 529"))))
  }

  /// 你说的话落盘：`spoken` 给原文（占位对上、上一轮的半截撤掉）；斜杠命令不是一句话；`/compact` 标成压缩。
  @Test func yourSentenceLandsWithItsTextForThePlaceholder() {
    var dictionary = ClaudeRowDictionary()
    let prompt = row("prompt", uuid: "u1", content: .array([text("稍等")]), origin: ["kind": "human"])
    #expect(
      landed(dictionary.events(from: prompt))
        == LandedRow(id: "u1", row: spoken("u1", "稍等"), effect: .user(spoken: "稍等", compaction: false)))

    let review = row(
      "command", uuid: "c1", content: "<command-name>/review</command-name>\n<command-message>review</command-message>",
      origin: ["kind": "human"])
    #expect(
      landed(dictionary.events(from: review))
        == LandedRow(id: "c1", row: spoken("c1", "/review"), effect: .user(spoken: nil, compaction: false)))

    let compact = row(
      "command", uuid: "c010", content: "<command-name>/compact</command-name>\n<command-message>compact</command-message>",
      origin: ["kind": "human"])
    #expect(
      landed(dictionary.events(from: compact))
        == LandedRow(id: "c010", row: spoken("c010", "/compact"), effect: .user(spoken: nil, compaction: true)))
  }

  /// 工具结果：只出条目（回填到卡上归投影）。
  @Test func toolResultsOnlyAddTheirEntry() {
    var dictionary = ClaudeRowDictionary()
    let report = row("tool-result", uuid: "r1", content: .array([toolResult("t1", "a.txt")]), origin: ["kind": "tool_result"])
    let results = [NeutralToolResult(toolUseId: "t1", ok: true, preview: "a.txt", createdTaskId: nil)]
    #expect(
      landed(dictionary.events(from: report))
        == LandedRow(id: "r1", row: NeutralRow(id: "r1", ts: ts, kind: .toolResults(results: results, images: [])), effect: .entryOnly))
  }

  // MARK: - 排队与插入

  @Test func insertedSentenceIsTheLongestQueuedOneContainedInTheRendering() {
    var dictionary = ClaudeRowDictionary()
    #expect(dictionary.events(from: queue("好")) == [.queueReported("好")])
    #expect(dictionary.events(from: queue("好的")) == [.queueReported("好的")])

    // 渲染文本里「好」也含在「好的」里：取最长的
    #expect(
      dictionary.events(from: delivery("d1", "好的"))
        == [.landed(LandedRow(id: "d1", row: spoken("d1", "好的"), effect: .inserted(rendered: steering + "好的")))])
    #expect(
      dictionary.events(from: delivery("d2", "好"))
        == [.landed(LandedRow(id: "d2", row: spoken("d2", "好"), effect: .inserted(rendered: steering + "好")))])

    // 对不上入队原文的（bridge 中途重启漏了入队）只撤占位、不出条目；没有 uuid 的行也出不了条目
    let unmatched = LandedRow(id: "d3", row: nil, effect: .inserted(rendered: steering + "漏了入队的"))
    #expect(dictionary.events(from: delivery("d3", "漏了入队的")) == [.landed(unmatched)])
    #expect(dictionary.events(from: delivery("d4", "再一句")) == [.landed(LandedRow(id: "d4", row: nil, effect: .inserted(rendered: steering + "再一句")))])
    #expect(dictionary.events(from: delivery(nil, "好")) == [.landed(LandedRow(id: nil, row: nil, effect: .inserted(rendered: steering + "好")))])
    // 任务通知（来源不是人）不是排队的那句
    #expect(dictionary.events(from: delivery("d5", "任务完成", kind: "unclassified")) == [])
  }

  /// 回复中途说的那句没赶上插入、这一轮结束后成了下一轮的开头（没有 queue 门事件）：它不再算排队着。
  @Test func sentenceThatBecomesTheNextTurnLeavesTheQueue() {
    var dictionary = ClaudeRowDictionary()
    _ = dictionary.events(from: queue("再等等"))
    let nextTurn = row("prompt", uuid: "u9", content: .string("再等等"), origin: ["kind": "human"])
    #expect(landed(dictionary.events(from: nextTurn))?.effect == .user(spoken: "再等等", compaction: false))
    #expect(dictionary.events(from: delivery("d1", "再等等")) == [.landed(LandedRow(id: "d1", row: nil, effect: .inserted(rendered: steering + "再等等")))])
  }

  // MARK: - 子代理与流式上报

  /// 子代理的行与片段不进主会话：一份事件都不出。
  @Test func subagentRowsAndReportsAreDropped() {
    var dictionary = ClaudeRowDictionary()
    #expect(dictionary.events(from: row("response", uuid: "a", content: .array([text("子代理")]), agentId: "agent-1")).isEmpty)
    #expect(
      dictionary
        .events(from: ModsReport(sessionId: "s1", agentId: "agent-1", event: .delta(step: Self.step, block: 1, kind: .text, text: "x")))
        .isEmpty)
    #expect(dictionary.events(from: ModsReport(sessionId: "s1", agentId: "agent-1", event: .tool(id: "t", name: "Bash", summary: "s"))).isEmpty)
    #expect(dictionary.events(from: ModsReport(sessionId: "s1", agentId: "agent-1", event: .prompt(text: "子代理的输入", queued: false))).isEmpty)
  }

  @Test func streamingReportsBecomeNeutralEvents() {
    var dictionary = ClaudeRowDictionary()
    func events(_ event: ModsReport.Event, agentId: String? = nil) -> [NeutralEvent] {
      dictionary.events(from: ModsReport(sessionId: "s1", terminal: "t1", agentId: agentId, time: time, event: event))
    }
    #expect(events(.delta(step: Self.step, block: 1, kind: .text, text: "你")) == [.delta(step: Self.step, block: 1, kind: .text, text: "你")])
    #expect(events(.tool(id: "t1", name: "Bash", summary: "列目录")) == [.toolStarted(id: "t1", name: "Bash", summary: "列目录")])
    #expect(events(.prompt(text: "稍等", queued: true)) == [.promptSubmitted(text: "稍等", queued: true)])
    #expect(events(.turnDone(aborted: true)) == [.turnDone(aborted: true)])

    // 不是你说的话（命令、后台任务通知）：不出占位
    #expect(events(.prompt(text: "/clear", queued: true)).isEmpty)
    #expect(events(.prompt(text: "<task-notification>done</task-notification>", queued: true)).isEmpty)

    // 报到带着进行中的各块全文：只留主会话的
    let blocks = [
      ModsLiveBlock(step: Self.step, block: 1, kind: .text, text: "全文"),
      ModsLiveBlock(tool: "t9", name: "Read", summary: "y"),
      ModsLiveBlock(step: Self.step, block: 1, kind: .text, text: "子代理的", agentId: "agent-1"),
    ]
    #expect(
      events(.hello(plugin: "p@0.11.0", blocks: blocks))
        == [
          .carried(blocks: [
            LiveBlock(key: .response(step: Self.step, block: 1), kind: .text, text: "全文"),
            LiveBlock(key: .tool("t9"), kind: .tool, text: "", toolName: "Read", summary: "y"),
          ])
        ])
    #expect(events(.hello(plugin: nil, blocks: [])) == [.carried(blocks: [])])

    // 命令清单与用量不进会话内容
    #expect(events(.commands([CatalogCommand(name: "compact", description: "压缩", scope: "builtin")])).isEmpty)
    #expect(events(.usage([])).isEmpty)
  }

  /// 一句输入是不是你说的话（才出占位）：命令、后台任务通知、只剩空白的都不是。
  @Test func onlySpokenInputBecomesAPlaceholder() {
    #expect(ClaudeRowDictionary.isSpeech("你好"))
    #expect(!ClaudeRowDictionary.isSpeech(" /clear"))
    #expect(!ClaudeRowDictionary.isSpeech("<task-notification>done</task-notification>"))
    #expect(!ClaudeRowDictionary.isSpeech("   "))
  }
}
