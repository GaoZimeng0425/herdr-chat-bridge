import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 06 主缝：工具一开始执行就出卡片（名称 + 一句话说明），做完由落盘的那两行（工具调用、工具结果）
/// 换成正式消息、回填结果预览。用户环境里模型调的是 REPL / Poll 外壳，真正的工具由引擎补写成「合成行」
/// （`message.id` 是 UUID、一行一条消息）——外壳不出卡（用户 2026-12-01 定，历史同一口径），卡片上是真正的工具名。
/// 实测形状见 `.scratch/mods-live-channel/evidence/06-tool-calls.md`。
extension ModsLiveChannelTests {

  // MARK: - 开始就出现、做完回填

  /// REPL 层里的一次 Bash（实测次序）：tool.call → 卡片；引擎补写的合成行落盘 → 换成正式消息（自成一条，编号是
  /// 那一行的 uuid，与文件一致）；结果行落盘 → 整条覆盖、带上结果。成功的结果在文件里就是空串，卡片上也是空的。
  @Test func aToolCardStartsAtOnceThenItsRowsReplaceAndFillIt() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.tool("repl_1", "Bash", ["command": "sleep 2; echo hello", "description": "等两秒再打招呼"])])
      expectEqual(trace(await stream.events(2)), ["snapshot(mods, ids=[u0001])", "started(b1,tool,Bash,等两秒再打招呼)"])
      await w.ingest([
        w.synthetic("s1", [w.toolUse("repl_1", "Bash", ["command": "sleep 2; echo hello", "description": "等两秒再打招呼"])]),
        w.row("r1", [w.toolResult("repl_1", "")], type: "user"),
      ])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,tool,Bash,等两秒再打招呼)",
        "commit(append s1 [[tool Bash]], drop=[b1])",
        "commit(update s1 [[tool Bash=ok:]], drop=[])",
      ])
      stream.close()
    }
  }

  /// 失败的工具（is_error）照常表达：卡片回填成失败、带错误文本。
  @Test func aFailedToolCarriesItsError() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.tool("repl_2", "Bash", ["command": "ls /nope"]),
        w.synthetic("s2", [w.toolUse("repl_2", "Bash", ["command": "ls /nope"])]),
        w.row("r2", [w.toolResult("repl_2", "Exit code 1\nls: /nope: No such file", error: true)], type: "user"),
      ])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,tool,Bash,ls /nope)",
        "commit(append s2 [[tool Bash]], drop=[b1])",
        "commit(update s2 [[tool Bash=error:Exit code 1\nls: /nope: No such file]], drop=[])",
      ])
      stream.close()
    }
  }

  /// 不经 REPL 的环境：工具调用那一行先落盘（已是正式卡片），tool.call 后到——不再出第二张卡。
  @Test func aCallThatLandedFirstDoesNotGetASecondCard() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.row("a1", [w.toolUse("toolu_9", "Bash", ["description": "看日志"])]),
        w.tool("toolu_9", "Bash", ["description": "看日志"]),
        w.row("r9", [w.toolResult("toolu_9", "ok")], type: "user"),
      ])
      expectEqual(Array(trace(await stream.events(3)).dropFirst()), [
        "commit(append a1 [[tool Bash]], drop=[])",
        "commit(update a1 [[tool Bash=ok:ok]], drop=[])",
      ])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 3)
      stream.close()
    }
  }

  /// 同一个调用的 tool.call 来几次（REPL 读超长输出时一个调用号下连着 18 次 Read，实测）都只有一张卡；
  /// 一句话说明与历史同一套规则（文件类工具取文件名）。
  @Test func repeatedCallsOfOneIdAreOneCard() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let read: HcJSON = ["file_path": "/etc/hosts", "limit": 3]
      await w.ingest([w.tool("repl_3", "Read", read), w.tool("repl_3", "Read", read), w.tool("repl_3", "Read", read)])
      expectEqual(Array(trace(await stream.events(2)).dropFirst()), ["started(b1,tool,Read,hosts)"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 2)
      stream.close()
    }
  }

  // MARK: - REPL 层

  /// 模型调的 REPL / Poll 外壳不出卡（历史同一口径）：外壳那一行与它的结果都不产生消息；真正的工具照常出卡、照常落盘。
  @Test func theReplShellNeverShowsOnlyTheRealTools() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.row("a1", [w.thinking(""), w.toolUse("toolu_r", "REPL", ["code": "await tools.Bash({command: 'ls'})"])]),
        w.row("a2", [w.toolUse("toolu_p", "Poll", [:])]),
        w.row("r0", [w.toolResult("toolu_r", "(dispatched #1)")], type: "user"),
        w.tool("repl_4", "Bash", ["command": "ls"]),
        w.row("r1", [w.toolResult("toolu_p", "<system>events…</system>")], type: "user"),
        w.synthetic("s4", [w.toolUse("repl_4", "Bash", ["command": "ls"])]),
        w.row("r4", [w.toolResult("repl_4", "")], type: "user"),
      ])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,tool,Bash,ls)",
        "commit(append s4 [[tool Bash]], drop=[b1])",
        "commit(update s4 [[tool Bash=ok:]], drop=[])",
      ])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 4)
      stream.close()
    }
  }

  /// 合成行自成一条消息（文件里它的 message.id 是一个 UUID），哪怕它在同一次请求的正文之后落盘——不并进那条正文；
  /// 文件写出来之后重开，快照里编号相同，不重放、不重复。
  @Test func aSyntheticRowIsItsOwnMessageLikeTheFile() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.row("a1", [w.text("我来跑一下")]),
        w.tool("repl_5", "Bash", ["command": "ls"]),
        w.synthetic("s5", [w.toolUse("repl_5", "Bash", ["command": "ls"])]),
      ])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "commit(append a1 [我来跑一下], drop=[])",
        "started(b1,tool,Bash,ls)",
        "commit(append s5 [[tool Bash]], drop=[b1])",
      ])
      try w.appendFile([
        w.fileRow(uuid: "a1", blocks: [w.text("我来跑一下")]),
        w.syntheticFileRow(uuid: "s5", blocks: [w.toolUse("repl_5", "Bash", ["command": "ls"])]),
      ])
      let reopened = w.open()
      expectEqual(trace(await reopened.events(1)), ["snapshot(mods, ids=[a1,s5])"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await reopened.box.count, 1)
      stream.close()
      reopened.close()
    }
  }

  /// 同一次 REPL 脚本里两次工具调用 = 两条合成行 = 两条消息（各自的编号），不并成一条。
  @Test func twoSyntheticRowsAreTwoMessages() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.synthetic("s1", [w.toolUse("repl_1", "Bash", ["command": "ls"])]),
        w.synthetic("s2", [w.toolUse("repl_2", "Read", ["file_path": "/a/b.txt"])]),
      ])
      expectEqual(Array(trace(await stream.events(3)).dropFirst()), [
        "commit(append s1 [[tool Bash]], drop=[])", "commit(append s2 [[tool Read]], drop=[])",
      ])
      stream.close()
    }
  }

  /// 合成行不属于哪次请求：它落盘时不收任何别的块——回复进行中排队的那句话照样挂着。
  @Test func aSyntheticRowLeavesOtherBlocksAlone() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.prompt("p1", "排队的一句"),
        w.tool("repl_1", "Bash", ["command": "ls"]),
        w.synthetic("s1", [w.toolUse("repl_1", "Bash", ["command": "ls"])]),
      ])
      expectEqual(Array(trace(await stream.events(5)).dropFirst()), [
        "started(b1,user_input)", "delta(b1,排队的一句)", "started(b2,tool,Bash,ls)",
        "commit(append s1 [[tool Bash]], drop=[b2])",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 1)
      stream.close()
    }
  }

  // MARK: - 重放、重新报到、一轮结束

  /// 工具跑到一半打开：卡片在重放里（名称与说明都在）。
  @Test func openingWhileAToolRunsReplaysItsCard() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(), w.tool("repl_6", "Bash", ["description": "编译"])])
      let stream = w.open()
      expectEqual(trace(await stream.events(2)), ["snapshot(mods, ids=[])", "started(b1,tool,Bash,编译)"])
      stream.close()
    }
  }

  /// bridge 重启后 Mods 的 hello 带着还在跑的工具：卡片补出来；之后的 hello 不再有它（落盘了或一轮结束）就撤掉。
  @Test func helloCarriesARunningTool() async throws {
    try await withWorld(lines: []) { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.hello(blocks: [w.toolBlock("repl_7", "Bash", ["description": "跑测试"])])])
      await w.ingest([w.hello(blocks: [w.toolBlock("repl_7", "Bash", ["description": "跑测试"])])])
      await w.ingest([w.hello()])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "mods_state(true)", "started(b1,tool,Bash,跑测试)", "drop([b1])",
      ])
      stream.close()
    }
  }

  /// hello 排在调用那一行落盘之前发出、之后才到：已是正式卡片的那次调用不再补一张卡。
  @Test func helloDoesNotRestoreALandedTool() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.row("a1", [w.toolUse("toolu_1", "Bash", ["command": "ls"])]),
        w.hello(blocks: [w.toolBlock("toolu_1", "Bash", ["command": "ls"])]),
      ])
      expectEqual(Array(trace(await stream.events(2)).dropFirst()), ["commit(append a1 [[tool Bash]], drop=[])"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 2)
      stream.close()
    }
  }

  /// 一轮结束（含被打断）时还没落盘的工具卡留到下一轮开始（07 票改：原先当场作废），与正文同一条规则；
  /// 下一轮开始时撤掉，实时会话台归零。
  @Test func aToolThatNeverLandedLingersUntilTheNextTurn() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.tool("repl_8", "Bash", ["command": "sleep 99"]), w.turnDone(aborted: true)])
      expectEqual(Array(trace(await stream.events(3)).dropFirst()), ["started(b1,tool,Bash,sleep 99)", "turn_done"])
      await w.ingest([w.prompt("p1", "继续"), w.turnDone(waiting: [])])
      expectEqual(Array(trace(await stream.events(8)).dropFirst(3)), [
        "drop([b1])", "started(b2,user_input)", "delta(b2,继续)", "drop([b2])", "turn_done",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 0)
      stream.close()
    }
  }

  /// 工具调用那一行落盘时，同一次请求里还挂着的正文块也收掉（工具排在正文之后：它落盘时正文必然写完了）。
  @Test func aToolRowLandingCollectsTheRequestsText() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("我看看", block: 0), w.row("a1", [w.toolUse("toolu_a", "Grep", ["pattern": "x"])])])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,text)", "delta(b1,我看看)", "commit(append a1 [[tool Grep]], drop=[b1])",
      ])
      stream.close()
    }
  }

  /// 子代理的工具调用（带 agentId）不出卡。
  @Test func aSubagentsToolIsIgnored() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.tool("repl_x", "Bash", ["command": "ls"], agentId: "agent-1")])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 1)
      stream.close()
    }
  }

  // MARK: - 报文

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

  /// hello 里一张还在跑的工具卡。
  func toolBlock(_ id: String, _ name: String, _ input: HcJSON = [:]) -> HcJSON {
    ["kind": "tool", "tool": ["id": .string(id), "name": .string(name), "input": input]]
  }

  /// 引擎补写的合成行（REPL 层里真正的工具调用）：不带请求号、带 synthetic。
  func synthetic(_ uuid: String, _ blocks: [HcJSON]) -> ModsReport {
    report([
      "v": 1, "ev": "append", "sid": .string(sessionId), "term": "t1", "agentId": .null, "t": 1, "synthetic": true,
      "uuid": .string(uuid), "message": ["type": "assistant", "content": .array(blocks)],
    ])
  }

  func toolUse(_ id: String, _ name: String, _ input: HcJSON) -> HcJSON {
    ["type": "tool_use", "id": .string(id), "name": .string(name), "input": input]
  }

  func toolResult(_ id: String, _ content: String, error: Bool = false) -> HcJSON {
    ["type": "tool_result", "tool_use_id": .string(id), "content": .string(content), "is_error": .bool(error)]
  }

  /// 会话文件里的合成行（真写盘的形状：message.id 是一个 UUID，模型是 <synthetic>）。
  func syntheticFileRow(uuid: String, blocks: [HcJSON]) -> String {
    let json: HcJSON = [
      "type": "assistant", "uuid": .string(uuid), "timestamp": "2026-11-30T12:00:01.000Z", "isSidechain": false,
      "message": ["id": .string(UUID().uuidString.lowercased()), "model": "<synthetic>", "content": .array(blocks)],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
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
    let messages = normalizeRecords(Self.lines, terminal: "t1")
    let tools = messages.flatMap { m in m.parts.compactMap { part -> String? in
      guard case .tool(let call) = part else { return nil }
      return "\(m.id):\(call.name):\(call.result.map { $0.ok ? "ok" : "error:\($0.preview)" } ?? "-")"
    } }
    #expect(tools == ["s-bash:Bash:error:Exit code 1"])
  }
}
