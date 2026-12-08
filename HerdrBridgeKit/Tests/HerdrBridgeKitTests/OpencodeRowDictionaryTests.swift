import Foundation
@testable import HerdrBridgeKit
import Testing

/// opencode 词典的历史侧（agent-adapters 11），接缝是 `RowDictionary.rows(from:)`：输入是本机真实 opencode 会话的消息
/// （`Fixtures/opencode/`，一行一条），输出是中立行。期望值来自一份照 opencode 界面的读法单写的对照，不照实现抄。
@Suite
struct OpencodeRowDictionaryTests {

  /// 一行的可读轮廓：`user 编号 正文` / `ai 编号 块|块` / `results 编号 ok,err` / `notice 编号 种类`。编号取前 12 个字；
  /// 正文与思考只记字数（按码点数），工具记名字与结果。
  static func outline(_ rows: [NeutralRow]) -> [String] {
    var marks: [String: String] = [:]
    for row in rows {
      if case .toolResults(let results, _) = row.kind {
        for result in results { marks[result.toolUseId] = result.ok ? "ok" : "err" }
      }
    }
    return rows.map { row in
      let id = head(base(row.id), 12) + suffix(row.id)
      switch row.kind {
      case .user(let text, _, _): return "user \(id) \(head(text, 16))"
      case .assistant(let parts, _):
        return "ai \(id) " + parts.map { part in
          switch part {
          case .text(let text): return "text[\(text.unicodeScalars.count)]"
          case .thinking(let text): return "think[\(text.unicodeScalars.count)]"
          case .tool(let toolId, let name, _, _): return "\(name)(\(marks[toolId] ?? "-"))"
          }
        }.joined(separator: "|")
      case .toolResults(let results, _):
        return "results \(id) " + results.map { $0.ok ? "ok" : "err" }.joined(separator: ",")
      case .notice(let notice):
        switch notice {
        case .compacted: return "notice \(id) compacted"
        case .interrupted: return "notice \(id) interrupted"
        case .apiError(let text): return "notice \(id) apiError(\(head(text, 24)))"
        }
      }
    }
  }

  /// 结果行与提示行的编号是消息号加后缀（`#r` / `#end`）：轮廓里取消息号的前 12 个字，后缀留着。
  static func base(_ id: String) -> String {
    if id.hasSuffix("#end") { return String(id.dropLast(4)) }
    if id.hasSuffix("#r") { return String(id.dropLast(2)) }
    return id
  }

  static func suffix(_ id: String) -> String { String(id.dropFirst(base(id).count)) }

  /// 前 `n` 个码点。
  static func head(_ text: String, _ n: Int) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.prefix(n)))
  }

  static func rows(_ lines: [String]) -> [NeutralRow] {
    OpencodeRowDictionary().rows(from: OpencodeFixture.messages(lines))
  }

  // MARK: - 真实会话

  /// 真实的一轮（从手机发出第一句）：你说的一句、AI 的三步（思考、正文、工具卡按先后）、每一步的工具结果紧跟在它后面；
  /// idle 标记本身不出行。条目带 opencode 自己的消息编号，时间戳是毫秒数翻成的 ISO 时刻。
  @Test func aRealFirstTurnIsYourMessageAndTheStepsThatFollowed() {
    let rows = Self.rows(OpencodeFixture.firstTurn)
    #expect(
      Self.outline(rows) == [
        "user msg_2538e775 看下当前项目",
        "ai msg_2538e786 think[219]|text[49]|read(ok)|shell(ok)|read(ok)",
        "results msg_2538e786#r ok,ok,ok",
        "ai msg_2538e8db think[307]|read(ok)|shell(ok)|read(ok)",
        "results msg_2538e8db#r ok,ok,ok",
        "ai msg_2538ea44 think[306]|text[308]",
      ], "\(Self.outline(rows))")
    #expect(rows.map(\.ts).first == "2026-12-08T02:49:35.549Z", "\(rows.first?.ts ?? "")")
  }

  /// 真实会话里的系统注入与通知不出（与 Claude、omp 不出系统注入同一个口径）：子代理完成的通知、idle 标记都不占行，
  /// 所以三十多步的轮廓里一句用户输入之后直接就是 AI 的步。
  @Test func noticesFromTheSystemTakeNoRow() {
    let rows = Self.rows(OpencodeFixture.toolRun)
    let shown = Self.outline(rows)
    #expect(rows.count == 73, "\(rows.count)")
    #expect(shown.filter { $0.hasPrefix("user ") }.count == 1, "只有你自己的一句：\(shown.filter { $0.hasPrefix("user ") })")
    #expect(shown.filter { $0.hasPrefix("notice ") }.isEmpty, "没有提示行：\(shown)")
    #expect(Array(shown.prefix(11)) == [
      "user msg_240218c5 可以看下现在架构那里有问题吗?",
      "ai msg_240218ca think[307]|text[97]|read(ok)|read(ok)",
      "results msg_240218ca#r ok,ok",
      "ai msg_24021a1c think[307]|text[86]|shell(ok)|read(ok)",
      "results msg_24021a1c#r ok,ok",
      "ai msg_24021bf1 think[308]|shell(ok)",
      "results msg_24021bf1#r ok",
      "ai msg_24021d94 think[95]|shell(ok)",
      "results msg_24021d94#r ok",
      "ai msg_24021eae think[308]|text[122]|subagent(ok)|subagent(ok)",
      "results msg_24021eae#r ok,ok",
    ], "\(Array(shown.prefix(11)))")
  }

  /// 真实会话里出错的工具：那张卡标成出错，预览是 opencode 给的出错原文（那次调用没有输出）。
  @Test func aFailedToolCallCarriesTheErrorAsItsResult() {
    let rows = Self.rows(OpencodeFixture.toolRun)
    guard let row = rows.first(where: { $0.id.hasPrefix("msg_240251ef") && $0.id.hasSuffix("#r") }),
      case .toolResults(let results, _) = row.kind
    else {
      Issue.record("没找到那一步的结果行：\(rows.map(\.id))")
      return
    }
    #expect(results.map(\.ok) == [false])
    #expect(
      results.first?.preview == "File not found: HerdrBridgeKit/Sources/HerdrBridgeKit/BridgeRuntime.swift",
      "\(results.first?.preview ?? "")")
  }

  /// 真实会话里连续的一段：被打断的一步（`aborted`）后面一行「已打断」，紧跟的 idle 标记（outcome 是 interrupted）不再出一行；
  /// 下一轮照常。
  @Test func anInterruptedStepEndsTheTurnWithOneNotice() {
    let rows = Self.rows(OpencodeFixture.interrupted)
    #expect(
      Self.outline(rows) == [
        "ai msg_1afb518f text[308]",
        "user msg_1afb8945 你帮我打开, 是我打开地址不对吗",
        "ai msg_1afb894e think[105]|shell(ok)",
        "results msg_1afb894e#r ok",
        "ai msg_1afb8b30 shell(ok)",
        "results msg_1afb8b30#r ok",
        "ai msg_1afb8c99 shell(ok)",
        "results msg_1afb8c99#r ok",
        "ai msg_1afb8ddc shell(ok)",
        "results msg_1afb8ddc#r ok",
        "notice msg_1afb8ddc#end interrupted",
        "user msg_1afb9086 打开 html",
        "ai msg_1afb9088 shell(ok)",
        "results msg_1afb9088#r ok",
        "ai msg_1afb91d4 text[306]",
        "user msg_1afba181 生成交接 prompt, 我要交",
      ], "\(Self.outline(rows))")
  }

  /// 真实会话的末尾：出错的最后一步带着原文出一行，idle 标记里的同一条出错原文不重复出。这一步一个字都没吐出来，
  /// 只有提示——提示行就用它自己的消息编号（与 omp 的词典同一个约定：连着内容的提示才加 `#end` 后缀）。
  @Test func aFailedTurnShowsItsErrorOnce() {
    let rows = Self.rows(OpencodeFixture.failed)
    #expect(
      Self.outline(rows) == [
        "ai msg_1a562065 edit(ok)",
        "results msg_1a562065#r ok",
        "ai msg_1a562228 edit(ok)",
        "results msg_1a562228#r ok",
        "ai msg_1a562d66 edit(ok)",
        "results msg_1a562d66#r ok",
        "ai msg_1a562fee think[307]|shell(ok)",
        "results msg_1a562fee#r ok",
        "ai msg_1a5634fd think[120]|shell(ok)",
        "results msg_1a5634fd#r ok",
        "ai msg_1a5635fe edit(ok)",
        "results msg_1a5635fe#r ok",
        "ai msg_1a563932 write(ok)",
        "results msg_1a563932#r ok",
        "ai msg_1a5640c4 think[307]|shell(ok)",
        "results msg_1a5640c4#r ok",
        "ai msg_1a565765 think[307]|edit(ok)",
        "results msg_1a565765#r ok",
        "ai msg_1a56598b think[111]|shell(ok)",
        "results msg_1a56598b#r ok",
        "notice msg_1a567530 apiError(Free usage limit reached)",
      ], "\(Self.outline(rows))")
    #expect(rows.last?.ts == "2026-11-04T07:12:54.550Z", "\(rows.last?.ts ?? "")")
  }

  /// 真实会话（249 条，三次压缩）：每处压缩一行「已压缩上下文」，压缩前的历史照在——四轮对话、231 步、230 份结果、6 行提示。
  @Test func compactionNoticesKeepTheHistoryBeforeThem() {
    let rows = Self.rows(OpencodeFixture.compacted)
    let shown = Self.outline(rows)
    #expect(rows.count == 471, "\(rows.count)")
    #expect(shown.filter { $0.hasPrefix("user ") } == [
      "user msg_1afbf593 你来接手 Curator（mac",
      "user msg_1b3c6b65 继续",
      "user msg_1b400318 改动不好看, 左侧 sideba",
      "user msg_1b404392 改动不好看, 左侧 sideba",
    ], "\(shown.filter { $0.hasPrefix("user ") })")
    #expect(shown.filter { $0.hasPrefix("notice ") } == [
      "notice msg_1afdbf21 compacted",
      "notice msg_1afdfcbd apiError(Free usage limit reached)",
      "notice msg_1b3d4094 compacted",
      "notice msg_1b3e6817 compacted",
      "notice msg_1b400a77 apiError(Free usage limit reached)",
      "notice msg_1b4043a0 apiError(Free usage limit reached)",
    ], "\(shown.filter { $0.hasPrefix("notice ") })")
    let failedEdits = shown.reduce(0) { $0 + ($1.components(separatedBy: "edit(err)").count - 1) }
    #expect(failedEdits == 2, "\(shown.filter { $0.contains("edit(err)") })")
    // 时间戳：毫秒数翻成 ISO 时刻（UTC、毫秒三位）
    #expect(rows.first?.ts == "2026-11-06T07:25:15.554Z", "\(rows.first?.ts ?? "")")
    let continued = rows.first { $0.id.hasPrefix("msg_1b3c6b65") }
    #expect(continued?.ts == "2026-11-07T02:11:47.487Z", "\(continued?.ts ?? "")")
  }

  // MARK: - 真实会话里没有的形状（按接口定义与界面的读法手搭）

  static let at: HcJSON = .number(1_796_374_800_000)

  static func user(_ id: String, _ text: String) -> OpencodeRowDictionary.Record {
    ["id": .string(id), "type": "user", "time": ["created": at], "text": .string(text)]
  }

  /// AI 的一步：出错时一个字都没吐出来（与真实的额度用尽那一步同形）；`retry` = 这一步排了重试。
  static func step(_ id: String, error: (String, String)? = nil, retry: Bool = false) -> OpencodeRowDictionary.Record {
    var message: OpencodeRowDictionary.Record = [
      "id": .string(id), "type": "assistant", "time": ["created": at], "agent": "build",
      "model": ["providerID": "opencode", "id": "m"], "finish": error == nil ? "stop" : "error",
      "content": error == nil ? [["type": "text", "text": "好。"]] : [],
    ]
    if let error { message["error"] = ["type": .string(error.0), "message": .string(error.1)] }
    if retry { message["retry"] = ["attempt": 1, "at": at, "error": ["type": "x", "message": "y"]] }
    return message
  }

  static func idle(_ id: String, _ outcome: String, error: (String, String)? = nil) -> OpencodeRowDictionary.Record {
    var message: OpencodeRowDictionary.Record = ["id": .string(id), "type": "idle", "time": ["created": at], "outcome": .string(outcome)]
    if let error { message["error"] = ["type": .string(error.0), "message": .string(error.1)] }
    return message
  }

  static func translated(_ messages: [OpencodeRowDictionary.Record]) -> [NeutralRow] {
    OpencodeRowDictionary().rows(from: messages)
  }

  /// 一轮结束的标记（`idle`）自己不显示；它带的出错原文跟上一步已经报过的相同就不重复，不一样（整轮执行的失败）才出一行。
  @Test func anIdleMarkerOnlyShowsAnErrorThatWasNotAlreadyShown() {
    let free = ("provider.free-limit", "Free usage limit hit")
    let rows = Self.translated([
      Self.user("msg_1", "继续"),
      Self.step("msg_2", error: free),
      Self.idle("msg_3", "failed", error: free),
      Self.user("msg_4", "再来"),
      Self.step("msg_5"),
      Self.idle("msg_6", "failed", error: ("RuntimeError", "Too many steps")),
    ])
    #expect(Self.outline(rows) == [
      "user msg_1 继续",
      "notice msg_2 apiError(Free usage limit hit)",
      "user msg_4 再来",
      "ai msg_5 text[2]",
      "notice msg_6 apiError(Too many steps)",
    ], "\(Self.outline(rows))")
  }

  /// 两步之间被打断（没有哪一步是 aborted 的）：结束标记的 outcome 是 interrupted，出「已打断」；紧挨着已经有被打断的一步时
  /// 不再出一行。
  @Test func anInterruptedRunEndsWithOneNotice() {
    let rows = Self.translated([
      Self.user("msg_1", "跑"),
      Self.step("msg_2"),
      Self.idle("msg_3", "interrupted"),
      Self.user("msg_4", "再跑"),
      Self.step("msg_5", error: ("aborted", "Step interrupted")),
      Self.idle("msg_6", "interrupted"),
      Self.user("msg_7", "好了"),
      Self.step("msg_8"),
      Self.idle("msg_9", "succeeded"),
    ])
    #expect(Self.outline(rows) == [
      "user msg_1 跑",
      "ai msg_2 text[2]",
      "notice msg_3 interrupted",
      "user msg_4 再跑",
      "notice msg_5 interrupted",
      "user msg_7 好了",
      "ai msg_8 text[2]",
    ], "\(Self.outline(rows))")
  }

  /// 你在 opencode 里用 `!` 跑的一条命令（会话的 shell，只会由你发起）是你做的一件事，出一句话——与 omp 的 `!` 同一种画法。
  @Test func aShellCommandRunInTheSessionIsSomethingYouDid() {
    let shell: OpencodeRowDictionary.Record = [
      "id": "msg_2", "type": "shell", "time": ["created": Self.at], "shellID": "sh_1", "command": "git status",
      "status": "exited", "exit": 0,
      "output": ["output": "clean", "cursor": 5, "size": 5, "truncated": false],
      "metadata": ["sessionID": "ses_1", "background": true],
    ]
    let rows = Self.translated([Self.user("msg_1", "看下状态"), shell, Self.step("msg_3")])
    #expect(
      Self.outline(rows) == ["user msg_1 看下状态", "user msg_2 ! git status", "ai msg_3 text[2]"], "\(Self.outline(rows))")
  }

  /// 压缩：完成后一行提示；失败且不是被打断的带着原文出一行（紧跟的结束标记不重复报）；被打断的、进行中的不出。
  @Test func compactionShowsDependingOnHowItEnded() {
    let lost = ("provider.transport", "Connection lost")
    func compaction(_ id: String, _ status: String, error: (String, String)? = nil) -> OpencodeRowDictionary.Record {
      var message: OpencodeRowDictionary.Record = [
        "id": .string(id), "type": "compaction", "time": ["created": Self.at], "status": .string(status), "reason": "auto",
        "summary": "此前讨论了…",
      ]
      if let error { message["error"] = ["type": .string(error.0), "message": .string(error.1)] }
      return message
    }
    let rows = Self.translated([
      Self.user("msg_1", "一"),
      compaction("msg_2", "running"),
      compaction("msg_3", "failed", error: ("aborted", "Aborted")),
      compaction("msg_4", "failed", error: lost),
      Self.idle("msg_5", "failed", error: lost),
      Self.user("msg_6", "二"),
      compaction("msg_7", "completed"),
    ])
    #expect(Self.outline(rows) == [
      "user msg_1 一",
      "notice msg_4 apiError(Connection lost)",
      "user msg_6 二",
      "notice msg_7 compacted",
    ], "\(Self.outline(rows))")
  }

  // MARK: - 手搭：撤销、工具卡、不出的种类

  /// 在 opencode 里撤销过（消息菜单里的 Undo，还没提交）：界面只画撤销点之前的消息（`rows.ts` 的 `revertBoundary`），撤销点上
  /// 那一条与之后的都不出；没有撤销点时照旧，撤销点在整串之前就是什么都不出、在之后就是全出。
  @Test func messagesFromTheUndoPointOnAreLeftOut() {
    let all = [Self.user("msg_1", "一"), Self.step("msg_2"), Self.user("msg_3", "二"), Self.step("msg_4")]
    func kept(_ boundary: String?) -> [String] {
      Self.outline(OpencodeRowDictionary().rows(from: all, revertedAt: boundary))
    }
    #expect(kept("msg_3") == ["user msg_1 一", "ai msg_2 text[2]"])
    #expect(kept(nil).count == 4)
    #expect(kept("msg_0").isEmpty)
    #expect(kept("msg_9").count == 4)
    // 真实的一轮：撤销点划在第二步上，只剩你的一句与第一步
    let recorded = OpencodeFixture.messages(OpencodeFixture.firstTurn)
    let boundary = recorded[2]["id"]?.string
    let rows = OpencodeRowDictionary().rows(from: recorded, revertedAt: boundary)
    #expect(
      Self.outline(rows) == [
        "user msg_2538e775 看下当前项目",
        "ai msg_2538e786 think[219]|text[49]|read(ok)|shell(ok)|read(ok)",
        "results msg_2538e786#r ok,ok,ok",
      ], "\(Self.outline(rows))")
  }

  /// 一次工具调用的参数与期望：工具名、入参、卡上的名字（从 v1 迁来的旧名换成现在的）、卡上的摘要。
  struct Call: Sendable {
    let name: String
    let input: HcJSON
    let shown: String
    let summary: String
  }

  /// 参数的键取自真实录制（`edit` / `read` / `grep` / `write` 用 `path`，`shell` 另带工作目录与超时，`subagent` 带模型写的描述）
  /// 与 opencode 的工具定义；旧名 `bash` / `task` 在从 v1 迁来的会话里见得到。
  static let calls: [Call] = [
    Call(name: "read", input: ["path": "/tmp/opencode/HerdrBridgeKit/Package.swift"], shown: "read", summary: "Package.swift"),
    Call(name: "edit", input: ["path": "Notes.md", "oldString": "a", "newString": "b"], shown: "edit", summary: "Notes.md"),
    Call(name: "write", input: ["path": "/a/新文件.md", "content": "x"], shown: "write", summary: "新文件.md"),
    Call(name: "shell", input: ["command": "git status --short", "workdir": "/tmp"], shown: "shell", summary: "git status --short"),
    Call(name: "grep", input: ["pattern": "TODO", "path": "Sources"], shown: "grep", summary: "TODO"),
    Call(name: "glob", input: ["pattern": "**/*.swift"], shown: "glob", summary: "**/*.swift"),
    Call(name: "webfetch", input: ["url": "https://example.com/docs"], shown: "webfetch", summary: "https://example.com/docs"),
    Call(
      name: "websearch", input: ["query": "swift actor reentrancy"], shown: "websearch", summary: "swift actor reentrancy"),
    Call(
      name: "subagent", input: ["agent": "reviewer", "description": "Review server architecture now", "prompt": "…"],
      shown: "subagent", summary: "Review server architecture now"),
    Call(name: "task", input: ["agent": "general", "prompt": "…"], shown: "subagent", summary: "subagent"),
    Call(name: "bash", input: ["command": "ls"], shown: "shell", summary: "ls"),
    Call(name: "todowrite", input: ["todos": [["content": "x", "status": "pending"]]], shown: "todowrite", summary: "todowrite"),
    Call(name: "lsp", input: ["path": "/a/b.swift", "operation": "hover"], shown: "lsp", summary: "b.swift"),
  ]

  /// AI 的一步里的一次工具调用（调用号的键照真实录制是 `id`）。`state` 照接口里的四种：`streaming`（入参还在流）、`running`、
  /// `completed`、`error`。
  static func call(
    _ name: String, id: String = "msg_2", callID: String = "call_1", state: OpencodeRowDictionary.Record
  ) -> OpencodeRowDictionary.Record {
    [
      "id": .string(id), "type": "assistant", "time": ["created": at], "finish": "tool-calls",
      "content": [["type": "tool", "id": .string(callID), "name": .string(name), "state": .object(state)]],
    ]
  }

  static func cards(_ rows: [NeutralRow]) -> [(name: String, summary: String, landed: [String])] {
    var cards: [(name: String, summary: String, landed: [String])] = []
    for row in rows {
      guard case .assistant(let parts, let landed) = row.kind else { continue }
      for part in parts {
        if case .tool(_, let name, let summary, _) = part {
          cards.append((name: name, summary: summary, landed: landed))
        }
      }
    }
    return cards
  }

  /// 工具卡的摘要取这次调用的主角：模型给这次调用写的描述，没写时命令取命令、搜索取样式、抓页取网址 / 查询，带路径的取文件名，
  /// 其余用工具名（换算成现在的名字）。
  @Test(arguments: OpencodeRowDictionaryTests.calls)
  func theSummaryNamesTheSubjectOfTheCall(_ call: Call) {
    let rows = Self.translated([
      Self.call(call.name, state: ["status": "completed", "input": call.input, "content": [["type": "text", "text": "ok"]]])
    ])
    let cards = Self.cards(rows)
    #expect(cards.count == 1, "\(Self.outline(rows))")
    let card = cards.first ?? ("", "", [])
    #expect(card.name == call.shown, "\(Self.outline(rows))")
    #expect(card.summary == call.summary, "\(Self.outline(rows))")
    #expect(card.landed == ["call_1"], "这一步里出现过的工具调用号都记下：\(card.landed)")
  }

  /// 摘要超过 80 字截成 80 字加一个省略号（与 Claude、omp 的工具摘要同一条规矩；描述、命令都一样）。
  @Test func aLongSummaryIsCutAtEighty() {
    let long = String(repeating: "看", count: 100)
    let rows = Self.translated([
      Self.call("subagent", id: "msg_1", state: ["status": "completed", "input": ["description": .string(long)]]),
      Self.call("shell", id: "msg_2", callID: "call_2", state: ["status": "completed", "input": ["command": .string(long)]]),
    ])
    let summaries = Self.cards(rows).map(\.summary)
    let lengths = summaries.map { $0.unicodeScalars.count }
    #expect(lengths == [81, 81], "\(lengths)")
    let ellipsized = summaries.allSatisfy { $0.hasSuffix("…") }
    #expect(ellipsized, "\(summaries)")
  }

  /// 还没出结果的工具调用也是一张卡（手机上显示运行中）：还在跑的、入参还在流的都没有结果；入参还在流时摘要按已经到了的入参给，
  /// 主角还没到就先用工具名。这一步之后没有结果行。
  @Test func aToolThatHasNotFinishedIsACardWithoutAResult() {
    let rows = Self.translated([
      Self.call("shell", state: ["status": "running", "input": ["command": "sleep 9"], "time": ["start": Self.at]]),
      Self.call("read", id: "msg_3", callID: "call_2", state: ["status": "streaming", "input": ["path": "Notes.md"]]),
      Self.call("glob", id: "msg_4", callID: "call_3", state: ["status": "streaming", "input": [:]]),
    ])
    #expect(
      Self.outline(rows) == ["ai msg_2 shell(-)", "ai msg_3 read(-)", "ai msg_4 glob(-)"], "\(Self.outline(rows))")
    #expect(Self.cards(rows).map(\.summary) == ["sleep 9", "Notes.md", "glob"])
  }

  /// 出了错的工具调用：卡标成出错，预览是 opencode 给的出错原文（`error.message`）；原文为空才退到输出文字。
  @Test func aFailedToolCallIsMarkedFailedWithItsMessage() {
    let notFound: OpencodeRowDictionary.Record = [
      "status": "error", "input": ["path": "nope.md"],
      "error": ["type": "FileNotFound", "message": "File not found: nope.md"],
    ]
    let blank: OpencodeRowDictionary.Record = [
      "status": "error", "input": ["pattern": "x"],
      "content": [["type": "text", "text": "nothing"]],
      "error": ["message": ""],
    ]
    let rows = Self.translated([
      Self.call("read", state: notFound),
      Self.call("glob", id: "msg_3", callID: "call_2", state: blank),
    ])
    guard case .toolResults(let first, _)? = rows.first(where: { $0.id == "msg_2#r" })?.kind,
      case .toolResults(let second, _)? = rows.first(where: { $0.id == "msg_3#r" })?.kind
    else {
      Issue.record("没找到结果行：\(Self.outline(rows))")
      return
    }
    #expect(first.map(\.ok) == [false])
    #expect(first.first?.preview == "File not found: nope.md")
    #expect(second.map(\.ok) == [false])
    #expect(second.first?.preview == "nothing")
  }

  /// 界面上不成行的消息手机上也不出（真实会话里录到了 `synthetic` 与 `idle`，其余按接口定义手搭）：你亲手调用的 skill
  /// （那句话已经在 `user` 里）、换 agent / 换模型 / 换目录、系统注入与通知、认不出的类型、没有编号的消息。
  @Test func messagesThatAreNotConversationTakeNoRow() {
    let at = Self.at
    let hidden: [OpencodeRowDictionary.Record] = [
      ["id": "msg_1", "type": "skill", "time": ["created": at], "skill": "review", "name": "review", "text": "/review"],
      ["id": "msg_2", "type": "agent-switched", "time": ["created": at], "agent": "plan", "previous": "build"],
      ["id": "msg_3", "type": "model-switched", "time": ["created": at], "model": ["providerID": "opencode", "id": "m2"]],
      ["id": "msg_4", "type": "location-switched", "time": ["created": at], "projectID": "p", "location": "/tmp"],
      ["id": "msg_5", "type": "system", "time": ["created": at], "text": "Instructions updated"],
      ["id": "msg_6", "type": "synthetic", "time": ["created": at], "text": "Task completed"],
      ["id": "msg_7", "type": "something-new", "time": ["created": at], "text": "…"],
      ["type": "user", "time": ["created": at], "text": "没有编号"],
    ]
    let rows = Self.translated(hidden + [Self.user("msg_8", "在"), Self.step("msg_9")])
    #expect(Self.outline(rows) == ["user msg_8 在", "ai msg_9 text[2]"], "\(Self.outline(rows))")
  }

  /// 只有空白的不算：空的一句、AI 一步里空白的正文与思考都不出；这一步别的什么都没有时整步不出（它带提示时提示照出）。
  @Test func blankTextTakesNoRow() {
    let blank: OpencodeRowDictionary.Record = [
      "id": "msg_3", "type": "assistant", "time": ["created": Self.at],
      "content": [["type": "text", "text": " \n "], ["type": "reasoning", "text": ""]],
    ]
    let failed: OpencodeRowDictionary.Record = [
      "id": "msg_4", "type": "assistant", "time": ["created": Self.at],
      "content": [["type": "text", "text": " "]],
      "error": ["type": "provider.error", "message": "Nope"],
    ]
    let rows = Self.translated([Self.user("msg_1", " \n "), Self.user("msg_2", "在"), blank, failed])
    #expect(Self.outline(rows) == ["user msg_2 在", "notice msg_4 apiError(Nope)"], "\(Self.outline(rows))")
  }
}
