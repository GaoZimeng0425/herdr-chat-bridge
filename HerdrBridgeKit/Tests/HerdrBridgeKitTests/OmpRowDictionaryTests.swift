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
    case .assistant(let parts, let landed, _):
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
      case .peerMessage(let sender): return "notice \(row.id) peer \(sender)"
      case .switched(let text): return "notice \(row.id) switched \(text)"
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
    if case .assistant(let parts, _, _) = row.kind { parts } else { [] }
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
    if case .assistant(_, let landed, _) = row.kind { landed } else { [] }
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

  // MARK: - 实时侧（agent-adapters 07）：探头上报的一条 → 中立事件

  /// 一条中立事件的可读形状。
  static func shape(_ event: NeutralEvent) -> String {
    switch event {
    case .delta(let step, let block, let kind, let text):
      return "delta \(step.turn)#\(step.index).\(block) \(kind.rawValue) +「\(text)」"
    case .toolStarted(let id, let name, let summary): return "toolStarted \(name) \(id) \(summary)"
    case .turnDone(let aborted): return "turnDone\(aborted ? " aborted" : "")"
    case .landed(let landed):
      let effect: String
      switch landed.effect {
      case .assistant(let step, let frontier, let toolIds):
        effect = "assistant(\(step.map { "\($0.turn)#\($0.index)" } ?? "-"), 到 \(frontier), 工具 \(toolIds.sorted().joined(separator: ",")))"
      case .user(let spoken, let compaction): effect = "user(\(spoken ?? "-")\(compaction ? ", 压缩命令" : ""))"
      case .entryOnly: effect = "entryOnly"
      case .inserted: effect = "inserted"
      }
      return "landed \(landed.row.map(shape) ?? "不出条目") ⇐ \(effect)"
    default: return "别的事件"
    }
  }

  func shapes(_ items: [OmpLiveItem]) -> [String] { items.flatMap(OmpRowDictionary.events(for:)).map(Self.shape) }

  /// 流式片段 → 进行中接字：哪次请求（探头给的这一轮、omp 自己数的第几次）、第几块、正文还是思考、接上的字。
  @Test func aStreamedDeltaReachesTheInProgressBlock() {
    #expect(shapes([
      .delta(seq: 3, run: "k3j9f2-1", turn: 0, block: 0, kind: .thinking, text: "Let me "),
      .delta(seq: 4, run: "k3j9f2-1", turn: 0, block: 0, kind: .thinking, text: "think"),
      .delta(seq: 5, run: "k3j9f2-1", turn: 1, block: 1, kind: .text, text: "好的"),
    ]) == [
      "delta k3j9f2-1#0.0 thinking +「Let me 」",
      "delta k3j9f2-1#0.0 thinking +「think」",
      "delta k3j9f2-1#1.1 text +「好的」",
    ])
  }

  /// 工具开始跑：工具卡马上出现，摘要与它落盘后那张卡同一套规则（意图 → 命令 → 文件名 → 工具名）。
  @Test func aToolThatStartsRunningShowsItsCardWithTheSameSummaryAsItsLandedRow() {
    #expect(shapes([
      .toolStart(seq: 6, id: "t1", name: "bash", intent: "print a greeting", args: ["command": "echo hi"]),
      .toolStart(seq: 7, id: "t2", name: "bash", intent: nil, args: ["command": "swift test"]),
      .toolStart(seq: 8, id: "t3", name: "read", intent: nil, args: ["path": "/Users/demo/repo/Sources/App.swift"]),
      .toolStart(seq: 9, id: "t4", name: "wait", intent: nil, args: nil),
    ]) == [
      "toolStarted bash t1 print a greeting",
      "toolStarted bash t2 swift test",
      "toolStarted read t3 App.swift",
      "toolStarted wait t4 wait",
    ])
  }

  /// 一次运行结束 → 一轮结束（带是否被打断）；工具的结束与后台调用的进度不出事件（角标归适配器数）。
  @Test func theEndOfARunEndsTheTurnAndToolEndingsCarryNoEvent() {
    let ends = shapes([.turnDone(seq: 9, stop: "aborted"), .turnDone(seq: 10, stop: "stop")])
    #expect(ends == ["turnDone aborted", "turnDone"], "结束原因原样到词典：aborted 才算打断")
    #expect(shapes([
      .toolEnd(seq: 11, id: "t1", name: "bash", background: false),
      .toolState(seq: 12, id: "t2", name: "task", state: "completed"),
    ]) == [])
  }

  /// 角标口径（GLOSSARY「tools」）：正在跑的命令与子代理才算——bash 与 task；一闪而过的读文件、改文件不算。
  @Test func onlyCommandsAndSubagentsCountTowardsTheToolsBadge() {
    #expect(["bash", "task"].filter(OmpRowDictionary.countsTowardsTools) == ["bash", "task"])
    #expect(!["read", "edit", "write", "grep", "glob", "eval", "todo", "ask"].contains(where: OmpRowDictionary.countsTowardsTools))
  }

  /// `#expect` 的参数里嵌得太深的字面量解析不了：先算出来再比。
  func expectShapes(_ items: [OmpLiveItem], _ expected: [String], sourceLine: Int = #line) {
    let got = shapes(items)
    #expect(
      got == expected, "实际：\(got)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  /// 一条 AI 记录落盘：条目与读文件翻出来的一模一样（同一套翻译、同一个编号），效果是取代同一次请求里
  /// 写到那一种为止的进行中块与它调用的工具卡（思考 0、正文 1、工具 2）。
  @Test func aLandedAssistantRecordSupersedesItsOwnRequestUpToItsLastBlockKind() {
    let step = LiveStep(turn: "k3j9f2-1", index: 0)
    expectShapes([
      .rows(seq: 13, rows: [
        OmpLandedEntry(step: step, entry: message([
          "role": "assistant", "stopReason": "toolUse",
          "content": [
            ["type": "thinking", "thinking": "先看一眼"],
            ["type": "text", "text": "跑一下"],
            ["type": "toolCall", "id": "t1", "name": "bash", "intent": "看目录", "arguments": ["command": "ls"]],
          ],
        ])),
      ]),
    ], [
      "landed ai e1 [think 先看一眼]|跑一下|[bash t1 看目录] landed=t1 ⇐ assistant(k3j9f2-1#0, 到 2, 工具 t1)",
    ])
    expectShapes([
      .rows(seq: 14, rows: [
        OmpLandedEntry(step: step, entry: message([
          "role": "assistant", "stopReason": "stop", "content": [["type": "thinking", "thinking": "只想不做"]],
        ])),
      ]),
    ], ["landed ai e1 [think 只想不做] ⇐ assistant(k3j9f2-1#0, 到 0, 工具 )"])
    // 配不上请求的（探头没见过这一轮的 message_end）：只撤它调用的工具卡，进行中的字留给投影层
    expectShapes([
      .rows(seq: 15, rows: [
        OmpLandedEntry(entry: message(["role": "assistant", "stopReason": "stop", "content": [["type": "text", "text": "迟到的"]]])),
      ]),
    ], ["landed ai e1 迟到的 ⇐ assistant(-, 到 1, 工具 )"])
  }

  /// 被打断的一轮落盘：已说出的正文与「已打断」各出一条（同一条记录至多两条，编号带后缀），提示行只出条目。
  @Test func aLandedInterruptedRecordCarriesItsTextAndItsNotice() {
    let long = String(repeating: "字", count: 12)
    let said = message([
      "role": "assistant", "stopReason": "aborted", "errorMessage": "Interrupted by user", "errorId": .number(Double(0x0400_0000)),
      "content": [["type": "text", "text": .string(long)]],
    ])
    let nothingSaid = message([
      "role": "assistant", "stopReason": "aborted", "errorMessage": "Interrupted by user", "content": [],
    ])
    expectShapes(
      [.rows(seq: 20, rows: [OmpLandedEntry(step: LiveStep(turn: "k3j9f2-1", index: 0), entry: said)])],
      [
        "landed ai e1 \(long) ⇐ assistant(k3j9f2-1#0, 到 1, 工具 )",
        "landed notice e1#end interrupted ⇐ entryOnly",
      ])
    // 什么都没说出来就被打断：只有提示行，用记录自己的编号
    expectShapes(
      [.rows(seq: 21, rows: [OmpLandedEntry(entry: nothingSaid)])],
      ["landed notice e1 interrupted ⇐ entryOnly"])
  }

  /// 你说的话、你调用的技能落盘：对得上同文的那句占位；工具结果、压缩记录只出条目；
  /// 不出条目的记录（模型切换、后台任务的结果、空的 AI 记录）没有事件。
  @Test func landedUserWordsToolResultsAndCompactionsCarryTheRightEffects() {
    expectShapes([
      .rows(seq: 30, rows: [OmpLandedEntry(entry: message([
        "role": "user", "attribution": "user", "content": [["type": "text", "text": "帮我看一下"]],
      ]))]),
      .rows(seq: 31, rows: [OmpLandedEntry(entry: entry([
        "type": "custom_message", "customType": "skill-prompt", "attribution": "user", "display": true,
        "details": ["name": "tdd", "prompt": "/skill:tdd OmpRowDictionary"], "content": "…",
      ]))]),
      .rows(seq: 32, rows: [OmpLandedEntry(entry: message([
        "role": "toolResult", "toolCallId": "t1", "isError": false, "content": [["type": "text", "text": "bench-ok"]],
      ]))]),
      .rows(seq: 33, rows: [OmpLandedEntry(entry: entry(["type": "compaction", "summary": "很长的摘要"]))]),
      .rows(seq: 34, rows: [
        OmpLandedEntry(entry: entry(["type": "model_change", "model": "fake/bench"])),
        OmpLandedEntry(entry: entry([
          "type": "custom_message", "customType": "async-result", "attribution": "agent", "display": true, "content": "完成了",
        ])),
        OmpLandedEntry(entry: message(["role": "assistant", "stopReason": "stop", "content": []])),
      ]),
    ], [
      "landed user e1 帮我看一下 ⇐ user(帮我看一下)",
      "landed user e1 /skill:tdd OmpRowDictionary ⇐ user(/skill:tdd OmpRowDictionary)",
      "landed results e1 t1 ok:bench-ok ⇐ entryOnly",
      "landed notice e1 compacted ⇐ entryOnly",
    ])
  }
}
