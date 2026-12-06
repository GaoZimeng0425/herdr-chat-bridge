import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 07 主缝：omp 探头的实时上报 → 开着的 OpenProjected 流。输入 = 探头往上报入口 POST 的上报（与真探头同一条路、
/// 同一个线上格式）；输出 = 这条流上的事件（照手机的规则应用后是什么画面）与 Agent 卡片的角标。沿用 05 的回环
/// （`OmpProbeLoopbackTests` 的全套：fake hc + omp 适配器 + 真上报入口 + 真实 gRPC 客户端）。
@Suite
struct OmpLiveLoopbackTests {

  let base = OmpProbeLoopbackTests()
  typealias Chat = OmpProbeLoopbackTests.Chat
  let ts = "2026-12-05T15:29:13.239Z"

  // MARK: - 夹具

  /// 这条流收到的事件，照到达先后。
  actor EventLog {
    private(set) var all: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { all.append(event) }
  }

  /// 一条开着的流。
  struct Stream: Sendable {
    let log: EventLog

    /// 等到至少 `n` 条事件（最多 5 秒），交出已到的全部。
    func events(_ n: Int) async -> [Bridge_V1_ProjectedEvent] {
      _ = await awaitUntil { await self.log.all.count >= n }
      return await log.all
    }

    /// 至少 `n` 条事件到了之后，这条流上事件的可读形状（`list[…]` / `+ai …` / `live[…]@…` / `delta(…)`）。
    func shapes(_ n: Int) async -> [String] { await events(n).map(ProjectedLiveTests.shape) }

    /// 此刻手机照画出来的画面（首条整串 + 之后的事件照手机的规则应用）。
    func view(_ n: Int) async -> ProjectedInProgressTests.ClientView { ProjectedInProgressTests.ClientView.apply(await events(n)) }
  }

  func open(_ world: OmpProbeLoopbackTests.World, _ chat: Chat, _ terminal: String) -> Stream {
    let log = EventLog()
    let options = base.options
    world.streams.add(Task {
      do {
        _ = try await chat.openProjected(
          request: .init(message: .with {
            $0.terminal = terminal
            $0.limit = 0
          }), options: options
        ) { stream -> Int in
          var count = 0
          for try await event in stream.messages {
            count += 1
            await log.add(event)
          }
          return count
        }
      } catch {
        // 这条流怎么结束不归这里的用例看（结束方式的用例在 05 的那一份）
      }
    })
    return Stream(log: log)
  }

  /// 探头的一条实时上报（线上格式见 `OmpLiveReport` 的头注释）。
  func live(sid: String, term: String? = "t2", pid: Int32? = 2002, _ items: [HcJSON]) -> HcJSON {
    var json: [String: HcJSON] = [
      "v": .number(1), "agent": .string("omp"), "ev": .string("live"), "sid": .string(sid), "items": .array(items),
    ]
    json["term"] = term.map { .string($0) } ?? .null
    json["pid"] = pid.map { .number(Double($0)) } ?? .null
    return .object(json)
  }

  /// 一条流式片段。
  func delta(_ seq: Int, run: String = "k3j9f2-1", turn: Int = 0, block: Int, kind: String, _ text: String) -> HcJSON {
    [
      "seq": .number(Double(seq)), "ev": .string("delta"), "run": .string(run), "turn": .number(Double(turn)),
      "block": .number(Double(block)), "kind": .string(kind), "text": .string(text),
    ]
  }

  /// 一条落盘的记录（omp 会话记录的原样）；`run` nil = 探头没给它配上请求。
  func row(seq: Int, run: String? = "k3j9f2-1", turn: Int = 0, _ entry: [String: HcJSON]) -> HcJSON {
    var landed: [String: HcJSON] = ["entry": .object(entry)]
    if let run {
      landed["run"] = .string(run)
      landed["turn"] = .number(Double(turn))
    }
    return ["seq": .number(Double(seq)), "ev": .string("rows"), "rows": .array([.object(landed)])]
  }

  /// 一次工具调用的开始 / 结束 / 后台进度。
  func tool(_ seq: Int, _ ev: String, id: String, name: String, _ extra: [String: HcJSON] = [:]) -> HcJSON {
    var item: [String: HcJSON] = ["seq": .number(Double(seq)), "ev": .string(ev), "id": .string(id), "name": .string(name)]
    for (key, value) in extra { item[key] = value }
    return .object(item)
  }

  /// 一次运行结束；`stop` 是 omp 给这一轮的结束原因。
  func turnDone(_ seq: Int, stop: String = "stop") -> HcJSON {
    ["seq": .number(Double(seq)), "ev": .string("turn_done"), "stop": .string(stop)]
  }

  /// 一条 omp 会话记录。
  func record(id: String, parent: String, type: String = "message", _ fields: [String: HcJSON]) -> [String: HcJSON] {
    [
      "id": .string(id), "parentId": .string(parent), "type": .string(type), "timestamp": .string(ts),
    ].merging(fields) { _, new in new }
  }

  /// 一条 AI 记录：`stop` 是结束原因，`content` 是内容块（思考 / 正文 / 工具调用）。
  func assistant(
    id: String, parent: String = "9ad5d34e", stop: String = "stop", content: [HcJSON], fields: [String: HcJSON] = [:]
  ) -> [String: HcJSON] {
    let message: [String: HcJSON] = [
      "role": .string("assistant"), "stopReason": .string(stop), "content": .array(content),
    ].merging(fields) { _, new in new }
    return record(id: id, parent: parent, ["message": .object(message)])
  }

  /// 你说的一句话。
  func userRow(id: String, parent: String = "642c83f1", _ text: String) -> [String: HcJSON] {
    record(id: id, parent: parent, ["message": [
      "role": .string("user"), "attribution": .string("user"), "content": .array([["type": .string("text"), "text": .string(text)]]),
    ]])
  }

  /// 一次工具调用的结果。
  func toolResult(id: String, parent: String, call: String, ok: Bool = true, _ text: String) -> [String: HcJSON] {
    record(id: id, parent: parent, ["message": [
      "role": .string("toolResult"), "toolCallId": .string(call), "isError": .bool(!ok),
      "content": .array([["type": .string("text"), "text": .string(text)]]),
    ]])
  }

  func think(_ text: String) -> HcJSON { ["type": .string("thinking"), "thinking": .string(text)] }
  func text(_ text: String) -> HcJSON { ["type": .string("text"), "text": .string(text)] }
  func call(_ id: String, _ name: String, intent: String, _ args: [String: HcJSON]) -> HcJSON {
    ["type": .string("toolCall"), "id": .string(id), "name": .string(name), "intent": .string(intent), "arguments": .object(args)]
  }

  /// 一份「会话文件」：这些记录整读出来的整投影。
  func file(_ records: [[String: HcJSON]]) -> TranscriptProjection {
    var projection = TranscriptProjection()
    for row in OmpRowDictionary().rows(from: records) { projection.apply(row) }
    return projection
  }

  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", sourceLine: Int = #line) {
    #expect(
      actual == expected, "\(message)实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  /// 手机上的画面：`整串 […] + 进行中 [b1:…] @光标`。
  func screen(_ view: ProjectedInProgressTests.ClientView) -> String {
    let entries = view.entries.map(ProjectedOpenTests.shape).joined(separator: " / ")
    let live = view.liveBlocks.map(ProjectedInProgressTests.liveShape).joined(separator: ",")
    return "[\(entries)] + [\(live)] @\(ProjectedInProgressTests.cursorShape(view.cursor))"
  }

  // MARK: - 逐段出现与落盘取代

  /// 流式片段到了就上进行中块（思考、正文、光标贴在最后一个字后面）；落盘的 AI 记录到了就取代它——同一条流上紧挨着
  /// 「末尾加一条」与「进行中整段重设」；一轮结束光标灭。一条上报只发一次（攒着几条一起到的那份，各块各发一次）。
  @Test func streamedTextShowsUpAndIsSupersededWhenItsRowLands() async throws {
    let landed = assistant(id: "7c0dc896", content: [think("想一想"), text("你好，世界")])
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        #expect(await stream.shapes(1) == ["list[]"])

        let first = await base.posted(world, live(sid: "s-a", [
          delta(1, block: 0, kind: "thinking", "想一想"),
          delta(2, block: 1, kind: "text", "你好"),
        ]))
        #expect(first == 200)
        expectEqual(await stream.shapes(2), [
          "list[]",
          "live[b1:thinking(想一想),b2:text(你好)]@reply@live:b2",
        ])

        #expect(await base.posted(world, live(sid: "s-a", [delta(3, block: 1, kind: "text", "，世界")])) == 200)
        expectEqual(await stream.shapes(3).last, "delta(b2,，世界)")

        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 4, landed), turnDone(5)])) == 200)
        expectEqual(await stream.shapes(5).suffix(2), ["+ai 7c0d [think 想一想]|你好，世界", "live[]@idle"])
        expectEqual(screen(await stream.view(5)), "[ai 7c0d [think 想一想]|你好，世界] + [] @idle")
      }
    }
  }

  // MARK: - 工具卡

  /// 工具调用一开始跑，工具卡就出现（摘要与它落盘后那张卡一样）；AI 的记录落盘后进行中的字与卡被这一条取代、不出两张；
  /// 结果落盘回填到卡上；一轮结束光标灭。
  @Test func aToolCardAppearsWhenTheCallStartsAndItsResultFillsItIn() async throws {
    let callRow = assistant(id: "031624c2", parent: "617ca8d6", stop: "toolUse", content: [
      text("跑一下"), call("t1", "bash", intent: "看目录", ["command": .string("ls")]),
    ])
    let resultRow = toolResult(id: "27bbc585", parent: "112ae7ab", call: "t1", "bench-ok")
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])
        let started = await base.posted(world, live(sid: "s-a", [
          delta(1, block: 0, kind: "text", "跑一下"),
          tool(2, "tool_start", id: "t1", name: "bash", ["intent": .string("看目录"), "args": ["command": .string("ls")]]),
        ]))
        #expect(started == 200)
        expectEqual(await stream.shapes(2), ["list[]", "live[b1:text(跑一下),b2:tool(bash,看目录)]@reply@none"])

        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 3, callRow)])) == 200)
        expectEqual(await stream.shapes(4).suffix(2), ["+ai 0316 跑一下|[bash 看目录]", "live[]@reply@none"])

        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 4, run: nil, resultRow), turnDone(5)])) == 200)
        expectEqual(await stream.shapes(6).suffix(2), ["~ai 0316 跑一下|[bash 看目录 ok:bench-ok]", "live[]@idle"])
      }
    }
  }

  // MARK: - 回复中途打开

  /// 回复说到一半才打开会话：首条整串自带正在说的那段全文与光标，也已经报上来、还没写进文件的那几行
  /// （新开的流先拿这个终端的实时状态当种子，再读文件）；之后落盘的 AI 记录取代进行中的那一段。
  @Test func openingMidReplyCarriesTheTextSoFarAndRowsTheFileDoesNotHaveYet() async throws {
    let history = file([userRow(id: "9ad5d34e", _: "第一句")])
    try await base.withWorld(makeOmp: { hc, log in
      OmpAdapter(hc: hc, log: log, read: { _ in history })
    }) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let said = assistant(id: "7c0dc896", content: [think("想一想"), text("第二句的回答")])
        #expect(await base.posted(world, live(sid: "s-a", [
          row(seq: 1, run: nil, userRow(id: "5a38aca5", parent: "9ad5d34e", "第二句")),
          delta(2, block: 0, kind: "thinking", "想一想"),
          delta(3, block: 1, kind: "text", "第二句的"),
        ])) == 200)

        let stream = open(world, chat, "t2")
        expectEqual(
          screen(await stream.view(1)), "[user 9ad5 第一句 / user 5a38 第二句] + [b1:thinking(想一想),b2:text(第二句的)] @reply@live:b2")

        #expect(await base.posted(world, live(sid: "s-a", [delta(4, block: 1, kind: "text", "回答"), row(seq: 5, said), turnDone(6)])) == 200)
        expectEqual(
          screen(await stream.view(3)),
          "[user 9ad5 第一句 / user 5a38 第二句 / ai 7c0d [think 想一想]|第二句的回答] + [] @idle")
      }
    }
  }

  // MARK: - 「发送中」占位

  /// 手机发了一句：「发送中」占位马上出现；omp 把它写进会话、那一行报上来之后占位撤掉、你的气泡出现在原位。
  @Test func aSentMessageShowsAPlaceholderUntilItsRowLands() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        #expect(await stream.shapes(1) == ["list[]"])

        _ = try await chat.send(.with { $0.terminal = "t2"; $0.text = "帮我看一下" }, options: base.options)
        expectEqual(await stream.shapes(2).last, "live[b1:user(帮我看一下,sending)]@idle")

        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 1, run: nil, userRow(id: "9ad5d34e", _: "帮我看一下"))])) == 200)
        expectEqual(await stream.shapes(4).suffix(2), ["+user 9ad5 帮我看一下", "live[]@idle"])

        // 以 / 开头的命令不出占位（omp 里它们多数不落成一句话，挂上就撤不掉）
        _ = try await chat.send(.with { $0.terminal = "t2"; $0.text = "/skill:tdd 票 07" }, options: base.options)
        expectEqual(await stream.shapes(4).count, 4, "命令那一句没有任何事件")
      }
    }
  }

  /// 没报到的 omp 终端：手机发的那句不记占位（没有实时可等，挂上就撤不掉）；别的终端照常。
  @Test func aSentMessageToAnUncheckedInTerminalShowsNoPlaceholder() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        let waiting = await base.openAndGet(world, chat, "t3")
        #expect(await waiting.adapterState == .notReported)
        _ = try await chat.send(.with { $0.terminal = "t3"; $0.text = "在吗" }, options: base.options)
        #expect(await waiting.events == 1, "只有首条整串")
      }
    }
  }

  // MARK: - 报到与实时上报的先后、换会话、清上下文

  /// bridge 重启后这里是空的：实时上报比报到的心跳先到时回 409（探头收到就先报一声到再送），报到之后照收；
  /// 换会话后旧会话迟到的上报不认；认不出的条目整条按 422 回。
  @Test func aLiveReportIsOnlyAcceptedForTheCheckedInSession() async throws {
    try await base.withWorld() { world, _ in
      let hello = await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "你好")]))
      #expect(hello == 409, "还没报到：先不认")
      #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
      #expect(await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "你好")])) == 200)

      #expect(await base.posted(world, base.hello(sid: "s-b")) == 200)
      #expect(await base.posted(world, live(sid: "s-a", [delta(2, block: 0, kind: "text", "迟到的")])) == 409, "旧会话的不认")
      #expect(await base.posted(world, live(sid: "s-b", [delta(3, block: 0, kind: "text", "新的")])) == 200)

      let unknown: HcJSON = [
        "v": 1, "agent": "omp", "ev": "live", "sid": "s-b", "term": "t2", "pid": 2002,
        "items": [["seq": 9, "ev": "holo"]],
      ]
      #expect(await base.posted(world, unknown) == 422, "一条认得的条目都没有：认不出")
    }
  }

  /// 没送到的那批会原样重发（同一个序号）：bridge 只认第一次——片段不接两遍。
  @Test func aRetriedReportIsAppliedOnlyOnce() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])
        let report = live(sid: "s-a", [delta(1, block: 0, kind: "text", "你好")])
        #expect(await base.posted(world, report) == 200)
        #expect(await base.posted(world, report) == 200, "重发的那一份照常收下")
        expectEqual(await stream.shapes(2), ["list[]", "live[b1:text(你好)]@reply@live:b1"])
        #expect(await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "你好"), delta(2, block: 0, kind: "text", "呀")])) == 200)
        expectEqual(await stream.shapes(3).last, "delta(b1,呀)")
      }
    }
  }

  /// 清上下文（omp 的 `/clear`）：会话号不变，开着的流照样以「会话换了」结束，手机重开拿到「正常」；记一笔日志。
  @Test func clearingTheContextEndsTheOpenStreamThoughTheSessionIdIsTheSame() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await base.posted(world, checkIn(sid: "s-a", why: "clear", clear: true)) == 200)
        #expect(await base.ended(seen) == "error unavailable session_switched: t2")
        let reopened = await base.openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
        #expect(await reopened.isOpen)
      }
      #expect(world.log.lines.contains { $0.contains("会话 s-a 清了上下文") }, "\(world.log.lines)")
    }
  }

  /// 探头的一报道到（线上格式见 `ProbeHello` 的头注释）。
  func checkIn(sid: String, why: String = "start", clear: Bool = false) -> HcJSON {
    var json: [String: HcJSON] = [
      "v": .number(1), "agent": .string("omp"), "ev": .string("hello"),
      "probe": .object(["name": .string("herdr-chat-bridge"), "version": .string("0.2.0")]),
      "agentVersion": .string("19.4.4"), "sid": .string(sid), "term": .string("t2"), "pid": .number(2002),
      "file": .string("/Users/demo/.omp/agent/sessions/-Users-demo/\(sid).jsonl"),
      "why": .string(why), "t": .number(1_764_498_300_000),
    ]
    if clear { json["clear"] = .bool(true) }
    return .object(json)
  }

  // MARK: - 打断、出错、残留

  /// 你打断的一轮：已经说出的正文落盘成一条、后面跟一行「已打断」（同一条 omp 记录出的两条），一轮结束光标灭；
  /// API 出错的那一轮是一行带原文的出错提示。
  @Test func anInterruptedTurnEndsWithItsTextAndAnInterruptedNotice() async throws {
    let said = assistant(id: "0d0d27b1", parent: "1bf61b92", stop: "aborted", content: [text("说到一半")], fields: [
      "errorMessage": .string("Interrupted by user"), "errorId": .number(Double(0x0400_0000)),
    ])
    let failed = assistant(id: "6a25c393", parent: "dbe9b58f", stop: "error", content: [], fields: [
      "errorMessage": .string("502 Bad Gateway"), "errorId": .number(135_168),
    ])
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])

        #expect(await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "说到一半")])) == 200)
        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 2, said), turnDone(3, stop: "aborted")])) == 200)
        expectEqual(await stream.shapes(5).suffix(3), ["+ai 0d0d 说到一半", "+notice 0d0d interrupted", "live[]@idle"])

        #expect(await base.posted(world, live(sid: "s-a", [
          row(seq: 4, run: "k3j9f2-2", turn: 0, failed), turnDone(5),
        ])) == 200)
        // 没有进行中的东西了：只多一行提示，进行中区域不动、不发重设
        expectEqual(await stream.shapes(6).last, "+notice 6a25 apiError 502 Bad Gateway")
      }
    }
  }

  /// 一轮结束了、进行中的那段却没等到落盘的那行（片段丢了、记录又被 omp 撤掉）：它留在屏幕上但光标灭，
  /// 下一轮开始才撤——与 Claude 会话同一条规矩。
  @Test func textThatNeverLandsLingersUntilTheNextTurnStarts() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])

        #expect(await base.posted(world, live(sid: "s-a", [
          delta(1, block: 0, kind: "text", "没落盘的"), turnDone(2, stop: "aborted"),
        ])) == 200)
        expectEqual(await stream.shapes(2).last, "live[b1:text(没落盘的)]@idle")

        #expect(await base.posted(world, live(sid: "s-a", [
          delta(3, run: "k3j9f2-2", turn: 0, block: 0, kind: "text", "新的一轮"),
        ])) == 200)
        expectEqual(await stream.shapes(3).last, "live[b2:text(新的一轮)]@reply@live:b2")
      }
    }
  }

  /// 终端结束了：开着的流收到「终端没了」——进行中的块撤掉、光标灭，不至于对着一条再也不会有事件的流干等。
  @Test func aFinishedTerminalClearsTheInProgressAreaOfItsOpenStream() async throws {
    let frames = [base.frame(101, "t2", "finished", ["exit_code": 0])]
    try await base.withWorld(frames: frames) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "说到一半")])) == 200)
        expectEqual(await stream.shapes(2).last, "live[b1:text(说到一半)]@reply@live:b1")

        gate.open()
        expectEqual(await stream.shapes(3).last, "live[]@idle")
      }
    }
  }

  // MARK: - 角标

  /// Watch 流上各终端最近一张卡片。
  actor Cards {
    private(set) var latest: [String: Bridge_V1_Agent] = [:]
    func apply(_ event: Bridge_V1_AgentEvent) {
      switch event.kind {
      case .snapshot(let snap): for agent in snap.agents { latest[agent.terminal] = agent }
      case .updated(let agent): latest[agent.terminal] = agent
      case .gone(let terminal): latest[terminal] = nil
      default: break
      }
    }

    func tools(_ terminal: String) -> Int32? { latest[terminal]?.tools }
  }

  func watchCards(_ world: OmpProbeLoopbackTests.World, _ watch: Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>) -> Cards {
    let cards = Cards()
    let options = base.options
    world.streams.add(Task {
      _ = try? await watch.watch(.init(), options: options) { stream -> Int in
        var count = 0
        for try await event in stream.messages {
          count += 1
          await cards.apply(event)
        }
        return count
      }
    })
    return cards
  }

  /// 等这个终端的卡片角标离开 `from`（首张卡片到了之后才比），交出新的数；一直没变（最多 5 秒）交出当时的数。
  func toolsAfter(_ cards: Cards, _ terminal: String, changingFrom from: Int32?) async -> Int32? {
    _ = await awaitUntil {
      guard let tools = await cards.tools(terminal) else { return false }
      return from == nil || tools != from
    }
    return await cards.tools(terminal)
  }

  /// 角标（GLOSSARY「tools」）：命令开始跑挂 1、跑完归零；读文件这类一闪而过的工具不算；
  /// task 是后台调用——调用返回时子代理还在跑，角标留着，等它的进度说到结束才归零。数一变卡片就重推，不等 hc 的终端表变。
  @Test func theToolsBadgeCountsRunningCommandsAndSubagents() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { _, watch in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let cards = watchCards(world, watch)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: nil), 0, "首张卡片：没有在跑的")

        #expect(await base.posted(world, live(sid: "s-a", [tool(1, "tool_start", id: "t1", name: "bash")])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 0), 1, "命令开始跑")

        // 读文件不算：bash 跑完就直接归零（算的话这里还会剩 1）
        #expect(await base.posted(world, live(sid: "s-a", [
          tool(2, "tool_start", id: "t2", name: "read"), tool(3, "tool_end", id: "t1", name: "bash"),
        ])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 1), 0, "跑完归零，读文件不算")

        #expect(await base.posted(world, live(sid: "s-a", [tool(4, "tool_start", id: "t3", name: "task")])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 0), 1, "子代理开始跑")

        // task 的调用返回了、子代理还在跑：角标留着；再加一条命令
        #expect(await base.posted(world, live(sid: "s-a", [
          tool(5, "tool_end", id: "t3", name: "task", ["background": .bool(true)]),
          tool(6, "tool_start", id: "t4", name: "bash"),
        ])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 1), 2, "子代理还在跑")

        #expect(await base.posted(world, live(sid: "s-a", [
          tool(7, "tool_state", id: "t3", name: "task", ["state": .string("completed")]),
        ])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 2), 1, "子代理跑完归零")

        #expect(await base.posted(world, live(sid: "s-a", [tool(8, "tool_end", id: "t4", name: "bash")])) == 200)
        expectEqual(await toolsAfter(cards, "t2", changingFrom: 1), 0)
      }
    }
  }

  // MARK: - 太大的记录

  /// 探头截短过的落盘记录照样显示（截过的那一份），bridge 记一行日志说这个终端有几条被截——手机上看到的不是全文，
  /// 重开会话从文件读到的才是；没截的不记。
  @Test func aRowTheProbeHadToCutIsShownAsSentAndLogged() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat, "t2")
        expectEqual(await stream.shapes(1), ["list[]"])

        let cutRow: HcJSON = ["seq": 1, "ev": "rows", "rows": [.object([
          "run": .string("k3j9f2-1"), "turn": .number(0), "cut": .array([.string(".message.content[0].text")]),
          "entry": .object(assistant(id: "7c0dc896", content: [text("被截的那一段")])),
        ])]]
        #expect(await base.posted(world, live(sid: "s-a", [cutRow])) == 200)
        expectEqual(await stream.shapes(2).last, "+ai 7c0d 被截的那一段")
        let lines = world.log.lines.filter { $0.contains("探头已截断") }
        expectEqual(
          lines, ["omp: 终端 t2 的实时上报里有 1 条落盘记录太大、探头已截断（.message.content[0].text）；完整内容以会话文件为准"])

        #expect(await base.posted(world, live(sid: "s-a", [row(seq: 2, run: nil, userRow(id: "9ad5d34e", _: "完整的一句"))])) == 200)
        expectEqual(world.log.lines.filter { $0.contains("探头已截断") }.count, 1, "没截的不记")
      }
    }
  }

  // MARK: - 切分支

  /// omp 里回退 / 切分支（`/rewind` 一类）不换会话号，但 omp 显示的是另一串对话：探头报一声 branch，开着的流照样以「会话换了」
  /// 结束、实时状态从头来——重开的流只带文件里读到的（当前分支），切走的那一支上进行中的字不再出现。
  @Test func aBranchReportEndsTheOpenStreamThoughTheSessionIdIsTheSame() async throws {
    try await base.withWorld() { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let before = open(world, chat, "t2")
        expectEqual(await before.shapes(1), ["list[]"])
        #expect(await base.posted(world, live(sid: "s-a", [delta(1, block: 0, kind: "text", "旧分支的话")])) == 200)
        expectEqual(await before.shapes(2).last, "live[b1:text(旧分支的话)]@reply@live:b1")

        #expect(await base.posted(world, base.hello(sid: "s-a", why: "branch")) == 200)
        expectEqual(world.log.lines.filter { $0.contains("会话 s-a 切换了分支") }.count, 1)

        let after = open(world, chat, "t2")
        expectEqual(screen(await after.view(1)), "[] + [] @idle")
        #expect(await base.posted(world, live(sid: "s-a", [delta(2, run: "k3j9f2-2", block: 0, kind: "text", "新分支的话")])) == 200)
        expectEqual(await after.shapes(2).last, "live[b1:text(新分支的话)]@reply@live:b1")
        // 旧的那条流已经结束了：之后的事件到不了它
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(await before.shapes(2).count, 2)
      }
    }
  }
}
