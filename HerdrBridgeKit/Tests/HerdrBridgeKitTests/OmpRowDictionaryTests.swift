import Foundation
@testable import HerdrBridgeKit
import Testing

/// omp 词典的历史侧（agent-adapters 06），接缝 `OmpRowDictionary.rows(from:)`：一条 omp 会话记录翻成什么中立行、哪些不翻。
/// 有真实样本的用夹具（`Fixtures/omp/`，omp 19.4.1 的真实会话）；本机没出现过的情形按 omp 源码里的类型定义手写
/// （出处写在各条用例旁）。
@Suite
struct OmpRowDictionaryTests {

  let ts = "2026-12-03T13:33:20.781Z"

  /// 一条中立行的可读形状：`user 编号 正文` / `ai 编号 块|块` / `results 编号 调用号 ok:预览` / `notice 编号 种类`。
  static func shape(_ row: NeutralRow) -> String {
    switch row.kind {
    case .user(let text, _, _): return "user \(row.id) \(text)"
    case .assistant(let parts, let landed):
      return "ai \(row.id) " + parts.map(part).joined(separator: "|")
        + (landed.isEmpty ? "" : " landed=\(landed.joined(separator: ","))")
    case .toolResults(let results, _):
      return "results \(row.id) "
        + results.map { "\($0.toolUseId) \($0.ok ? "ok" : "error"):\($0.preview)" }.joined(separator: ";")
    case .notice(let notice):
      switch notice {
      case .compacted: return "notice \(row.id) compacted"
      case .interrupted: return "notice \(row.id) interrupted"
      case .apiError(let text): return "notice \(row.id) apiError \(text)"
      }
    }
  }

  static func part(_ part: NeutralPart) -> String {
    switch part {
    case .text(let text): return text
    case .thinking(let text): return "[think \(text)]"
    case .tool(let id, let name, let summary, _): return "[\(name) \(id) \(summary)]"
    }
  }

  func shapes(_ records: [[String: HcJSON]]) -> [String] {
    OmpRowDictionary().rows(from: records).map(Self.shape)
  }

  /// 一条记录：编号 e1、没有父节点，字段合并进来。
  func entry(_ fields: [String: HcJSON]) -> [String: HcJSON] {
    ["id": .string("e1"), "parentId": .null, "timestamp": .string(ts)].merging(fields) { _, new in new }
  }

  func message(_ fields: [String: HcJSON]) -> [String: HcJSON] {
    entry(["type": "message", "message": .object(fields)])
  }

  func isUser(_ row: NeutralRow) -> Bool {
    if case .user = row.kind { true } else { false }
  }

  func assistantParts(_ row: NeutralRow) -> [NeutralPart] {
    if case .assistant(let parts, _) = row.kind { parts } else { [] }
  }

  func results(_ row: NeutralRow) -> [NeutralToolResult] {
    if case .toolResults(let results, _) = row.kind { results } else { [] }
  }

  // MARK: - 真实会话

  /// 真实会话（first-steps）：你调用的技能是你的一句话；两次 API 出错各出一行提示（带出错原文）；模型切换、思考档位、
  /// 标题模型的用量记录、凭据指纹、扩展自己的记录、标题槽与会话头都不出。
  @Test func aRealSessionShowsYourWordsSkillsAndApiErrors() {
    #expect(shapes(OmpFixture.records(OmpFixture.firstSteps)) == [
      "user ad501785 /skill:implement",
      "notice 4f67c478 apiError 401 {\"error\":{\"message\":\"身份验证失败。\",\"type\":\"1000\"}}",
      "user 08876365 clear",
      "notice f1162064 apiError 401 {\"error\":{\"message\":\"身份验证失败。\",\"type\":\"1000\"}}",
    ])
  }

  /// 真实的子代理会话（review）：任务书是 agent 署名的 user 记录，不是你说的话；7 份 AI 记录与 23 份工具结果各出一条，
  /// 每个结果都对得上出现过的调用，最后一条是 AI 的正文。
  @Test func aRealSubagentSessionHasNoUserBubbleAndEveryResultMatchesACall() {
    let rows = OmpRowDictionary().rows(from: OmpFixture.records(OmpFixture.review))
    #expect(!rows.contains(where: isUser), "任务书不是你说的话：\(rows.filter(isUser).map(Self.shape))")
    #expect(rows.count == 30, "AI 记录 7 份 + 工具结果 23 份")
    let landed = rows.flatMap(landedTools)
    #expect(rows.flatMap(results).allSatisfy { landed.contains($0.toolUseId) }, "每个结果都对得上一次调用")
    let last = rows.last.map(assistantParts) ?? []
    if case .text = last.last {} else { Issue.record("最后一条该以 AI 的正文收尾：\(rows.last.map(Self.shape) ?? "没有")") }
  }

  func landedTools(_ row: NeutralRow) -> [String] {
    if case .assistant(_, let landed) = row.kind { landed } else { [] }
  }

  /// 真实会话（compacted）：压缩记录是一行「已压缩上下文」；系统注入（eval 的状态说明）与旁支的用量记录不出；
  /// 工具摘要取模型写的意图。
  @Test func aRealCompactionIsOneNoticeRowAndSystemInjectionsStayHidden() {
    let rows = OmpRowDictionary().rows(from: OmpFixture.records(OmpFixture.compacted))
    #expect(rows.filter { if case .notice = $0.kind { true } else { false } }.map(Self.shape)
      == ["notice fcc1a15b compacted"], "只有压缩出提示行")
    #expect(!rows.contains { $0.id == "4d027ea1" }, "role=custom 的系统注入不出")
    #expect(!rows.contains { $0.id == "9de100a7" }, "旁支的用量记录不出")
    #expect(rows.contains {
      assistantParts($0).contains(.tool(id: "call_f1fc83380d5f4680b4771033", name: "read", summary: "Reading handoff doc", task: nil))
    })
  }

  // MARK: - 出错与打断（omp `src/session/agent-session.ts` 的 abort、`transcript/messages.ts`）

  /// 你打断的一轮（夹具里是真实记录行，结束原因照 omp 的写法）：已经说出的正文留着，后面跟一行「已打断」。
  @Test func anInterruptedTurnKeepsWhatWasSaidAndEndsWithANotice() {
    let rows = OmpRowDictionary().rows(from: [OmpFixture.entry("00000008", in: OmpFixture.branched)])
    #expect(rows.count == 2, "\(rows.map(Self.shape))")
    #expect(rows.last.map(Self.shape) == "notice 00000008#end interrupted")
    let parts = rows.first.map(assistantParts) ?? []
    #expect(parts.contains { if case .text = $0 { true } else { false } }, "已说出的正文留着：\(parts.map(Self.part))")
  }

  /// 不是你打断的中止：带原因的原样显示成出错行，没原因的算打断；omp 自己内部过渡用的静默中止什么都不出。
  @Test func otherAbortsShowTheirReasonOrCountAsInterrupted() {
    func shapesOf(_ fields: [String: HcJSON]) -> [String] {
      shapes([message(["role": "assistant", "stopReason": "aborted", "content": []].merging(fields) { _, new in new })])
    }
    // 没有内容的一轮只有提示行，它用这条记录自己的编号
    #expect(shapesOf(["errorMessage": "Interrupted by user"]) == ["notice e1 interrupted"])
    #expect(shapesOf(["errorId": .number(Double(0x0400_1000))]) == ["notice e1 interrupted"], "只带 UserInterrupt 标志")
    #expect(shapesOf(["errorMessage": "Stopped by parent agent"]) == ["notice e1 interrupted"])
    #expect(shapesOf(["errorMessage": "Request was aborted"]) == ["notice e1 interrupted"], "没带原因的中止")
    #expect(shapesOf([:]) == ["notice e1 interrupted"])
    #expect(shapesOf(["errorMessage": "Turn budget exhausted"]) == ["notice e1 apiError Turn budget exhausted"])
    #expect(shapesOf(["errorId": .number(Double(0x0200_1000))]) == [], "静默中止（errorId 带 SilentAbort 标志）不出")
    #expect(shapesOf(["errorMessage": "__omp.silent_abort__"]) == [])
  }

  /// API 出错时已经说出一半的正文也留着，出错行跟在后面。
  @Test func anApiErrorKeepsPartialTextBeforeTheNotice() {
    #expect(shapes([message([
      "role": "assistant", "stopReason": "error", "errorMessage": "502 Bad Gateway",
      "content": [["type": "text", "text": "先看一下"], ["type": "text", "text": "问题在哪"]],
    ])]) == ["ai e1 先看一下|问题在哪", "notice e1#end apiError 502 Bad Gateway"])
  }

  // MARK: - 你说的话

  /// 你亲手调用的技能是你的一句话，显示 omp 自己的写法 `/skill:名字 参数`（`details.prompt` 是你交上去的草稿）；
  /// agent 自己触发的技能、`display` 为假的、后台任务的结果都不是。
  @Test func onlyYourOwnSkillInvocationsAreYourWords() {
    func custom(_ fields: [String: HcJSON]) -> [String] {
      shapes([entry(["type": "custom_message"].merging(fields) { _, new in new })])
    }
    #expect(custom([
      "customType": "skill-prompt", "attribution": "user", "display": true,
      "details": ["name": "implement", "prompt": "/skill:implement 票 06", "lineCount": 11],
      "content": "[IMPORTANT: User invoked the \"implement\" skill…",
    ]) == ["user e1 /skill:implement 票 06"])
    #expect(custom([
      "customType": "skill-prompt", "attribution": "user", "display": true,
      "details": ["name": "tdd", "args": "OmpRowDictionary", "lineCount": 40], "content": "…",
    ]) == ["user e1 /skill:tdd OmpRowDictionary"], "没有草稿时用名字和参数拼")
    #expect(custom([
      "customType": "skill-prompt", "attribution": "agent", "display": true,
      "details": ["name": "review", "prompt": "/skill:review"], "content": "…",
    ]) == [], "agent 自己触发的技能不是你说的话")
    #expect(custom([
      "customType": "skill-prompt", "attribution": "user", "display": false,
      "details": ["name": "quiet", "prompt": "/skill:quiet"], "content": "…",
    ]) == [], "omp 自己都不画的（display 为假）不出")
    #expect(custom([
      "customType": "mid-run-todo-nudge", "attribution": "agent", "display": false,
      "content": "<system-reminder>\n19 todo items still open…",
    ]) == [])
    #expect(custom([
      "customType": "async-result", "attribution": "agent", "display": true,
      "content": "<system-notice>\nBackground job bg_14 has completed…",
    ]) == [])
  }

  /// 系统以 developer 身份写进会话的提醒、以 user 身份写的 agent 署名内容不出；`!` 跑的命令行是你的一句话
  /// （`src/session/transcript/messages.ts` 的 BashExecutionMessage，本机没有样本）。
  @Test func developerRemindersStayHiddenButBangCommandsAreYourWords() {
    #expect(shapes([message([
      "role": "developer", "attribution": "agent",
      "content": [["type": "text", "text": "<system-reminder>\nYour bash calls left 1 process running…"]],
    ])]) == [])
    #expect(shapes([message([
      "role": "user", "attribution": "agent",
      "content": [["type": "text", "text": "Complete assignment thoroughly:\n\n# Target\nSpec axis…"]],
    ])]) == [])
    #expect(shapes([message([
      "role": "bashExecution", "command": "ls -la", "output": "total 0", "exitCode": 0, "cancelled": false, "truncated": false,
    ])]) == ["user e1 ! ls -la"])
  }

  /// 你说的几段文字用换行拼成一句；只有空白的不算一句话。
  @Test func yourTextBlocksJoinIntoOneMessage() {
    #expect(shapes([message([
      "role": "user", "attribution": "user", "content": [["type": "text", "text": "先看这里"], ["type": "text", "text": "再看那里"]],
    ])]) == ["user e1 先看这里\n再看那里"])
    #expect(shapes([message(["role": "user", "content": [["type": "text", "text": "  \n "]]])]) == [])
  }

  // MARK: - AI 的内容块与工具

  /// 工具调用的摘要：模型写的意图优先；没写时 bash 取命令、带路径的取文件名、其余用工具名；都截 80 字。
  @Test func toolSummariesPreferTheModelsIntent() {
    let clipped = String(repeating: "找", count: 80) + "…"
    #expect(shapes([message([
      "role": "assistant", "stopReason": "toolUse",
      "content": [
        ["type": "toolCall", "id": "t1", "name": "bash", "intent": " ", "arguments": ["command": "swift test"]],
        ["type": "toolCall", "id": "t2", "name": "read", "arguments": ["path": "/Users/demo/repo/Sources/App.swift"]],
        ["type": "toolCall", "id": "t3", "name": "wait", "arguments": .object([:])],
        ["type": "toolCall", "id": "t4", "name": "grep", "intent": .string(String(repeating: "找", count: 100)), "arguments": ["pattern": "x"]],
      ],
    ])]) == ["ai e1 [bash t1 swift test]|[read t2 App.swift]|[wait t3 wait]|[grep t4 \(clipped)] landed=t1,t2,t3,t4"])
  }

  /// 工具结果：失败的（isError）标成出错，预览截 500 字；没有调用号的结果挂不上任何卡，不出。
  @Test func toolResultsCarryFailureAndACappedPreview() {
    // 长文本先存局部变量：`#expect` 的参数里字典值位置上直接写 `String(repeating:)` 解析不了
    let long = String(repeating: "输出", count: 300)
    let capped = String(repeating: "输出", count: 250) + "…"
    #expect(shapes([message([
      "role": "toolResult", "toolCallId": "t9", "toolName": "edit", "isError": true,
      "content": [["type": "text", "text": "This edit anchors to lines that never displayed"]],
    ])]) == ["results e1 t9 error:This edit anchors to lines that never displayed"])
    #expect(shapes([message([
      "role": "toolResult", "toolCallId": "t1", "content": [["type": "text", "text": .string(long)]],
    ])]) == ["results e1 t1 ok:\(capped)"])
    #expect(shapes([message(["role": "toolResult", "content": []])]) == [])
  }

  /// 不该出的块与记录：空的正文、空的思考、认不出的块（如只带数据的加密思考）、没有编号的行（标题槽、会话头）、认不出的记录类型。
  @Test func emptyUnknownAndIdlessRecordsAreSkipped() {
    #expect(shapes([message([
      "role": "assistant", "stopReason": "stop",
      "content": [["type": "text", "text": ""], ["type": "thinking", "thinking": ""], ["type": "redacted_thinking", "data": "opaque"]],
    ])]) == [])
    #expect(shapes([
      ["type": "title", "v": 1, "title": "会话标题", "updatedAt": .string(ts), "pad": .string(" ")],
      ["type": "session", "version": 3, "id": "s1", "timestamp": .string(ts), "cwd": "/Users/demo/repo"],
      ["type": "something_new", "id": "n1", "parentId": .null, "timestamp": .string(ts), "data": ["x": 1]],
    ]) == [])
  }
}
