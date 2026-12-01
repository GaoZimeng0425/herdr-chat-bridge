import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 02 主缝：Mods 上报 → 实时会话台 → 进程内 bridge → 真实 gRPC 客户端那条 Open 流。
/// 上报从「上报入口解析之后」那个测试注入口喂进去（与 HTTP 收到的对象完全相同），断言只看客户端
/// 收到的事件序列。fake hc 给终端表，临时 claude 目录给 pid 文件与会话文件（文件由测试写，模拟它晚于上报落盘）。
@Suite
struct ModsLiveChannelTests {

  let base = HcChatSourceTests()
  static let step = ModsStep(turn: "turn-1", index: 0)

  // MARK: - 夹具

  /// 可拨的钟：暂存了多久该丢，由它说了算。
  final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = ContinuousClock.now

    var now: ContinuousClock.Instant {
      lock.lock()
      defer { lock.unlock() }
      return current
    }

    func advance(_ by: Duration) {
      lock.lock()
      current = current.advanced(by: by)
      lock.unlock()
    }
  }

  actor EventBox {
    private var events: [Bridge_V1_ChatEvent] = []
    func add(_ event: Bridge_V1_ChatEvent) { events.append(event) }
    var count: Int { events.count }
    func all() -> [Bridge_V1_ChatEvent] { events }
  }

  /// 一条开着的 Open 流；`close()` = 客户端关流（退订）。
  struct OpenStream: Sendable {
    let box: EventBox
    let task: Task<Void, Never>

    func close() { task.cancel() }

    /// 等到至少 n 条事件（最多 5 秒），交出已到的全部。
    func events(_ n: Int = 1) async -> [Bridge_V1_ChatEvent] {
      _ = await awaitUntil { await self.box.count >= n }
      return await box.all()
    }
  }

  private final class LiveRef: @unchecked Sendable {
    var value: LiveSessions?
    var hc: HcClient?
  }

  /// fake hc 快照（或 created 事件）里的一个 agent 终端，前台进程号另给。
  func hcTerm(_ address: String, pid: Int32) -> HcJSON {
    .object([
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("claude-code"), "state": .string("idle")]),
      "labels": .object([:]),
      "foreground": .object(["pid": .number(Double(pid)), "name": .string("claude"), "cwd": .string("/tmp")]),
    ])
  }

  struct World: Sendable {
    let claudeDir: URL
    let sessionId: String
    let live: LiveSessions
    let log: LogBox
    let clock: Clock
    let chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>
    let hc: HcClient
    let base: HcChatSourceTests

    var jsonl: URL { claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl") }

    /// 开一条没有期限的 Open 流（关流靠 `close()`）。
    func open(_ terminal: String = "t1") -> OpenStream {
      let box = EventBox()
      let chat = self.chat
      let task = Task {
        do {
          try await chat.open(
            request: .init(message: .with { $0.terminal = terminal }), options: CallOptions.defaults
          ) { stream in
            for try await event in stream.messages { await box.add(event) }
          }
        } catch {
          // 取消、断线：流到此为止
        }
      }
      return OpenStream(box: box, task: task)
    }

    /// 喂进去并等到它们都落地（ingest 只入队，处理是异步的——之后断言内部计数才是确定的）。
    func ingest(_ reports: [ModsReport]) async {
      for report in reports { await live.ingest(report) }
      await live.settle()
    }

    // 上报都经真正的解析器从线上格式造出来——主缝钉的也是报文格式。

    /// 报到。`blocks` = Mods 手上进行中的各块的全文（04 票：心跳与失败后的补报都带；02 票的 Mods 不带）。
    func hello(
      sid: String? = nil, term: String? = "t1", agentId: String? = nil, blocks: [HcJSON] = []
    ) -> ModsReport {
      var fields: [String: HcJSON] = [
        "v": 1, "ev": "hello", "sid": .string(sid ?? sessionId), "term": str(term), "agentId": str(agentId), "t": 1,
      ]
      if !blocks.isEmpty { fields["blocks"] = .array(blocks) }
      return report(.object(fields))
    }

    /// hello 里的一块进行中内容：哪一轮哪次请求的第几块、到目前为止的全文。
    func liveBlock(
      _ text: String, step: ModsStep = ModsLiveChannelTests.step, block: Int = 1, kind: ModsBlockKind = .text
    ) -> HcJSON {
      [
        "step": ["turn": .string(step.turn), "index": .number(Double(step.index))],
        "block": .number(Double(block)), "kind": .string(kind.rawValue), "text": .string(text),
      ]
    }

    func delta(
      _ text: String, step: ModsStep = ModsLiveChannelTests.step, block: Int = 1,
      kind: ModsBlockKind = .text, sid: String? = nil, term: String? = "t1", agentId: String? = nil
    ) -> ModsReport {
      report([
        "v": 1, "ev": "delta", "sid": .string(sid ?? sessionId), "term": str(term), "agentId": str(agentId), "t": 1,
        "step": ["turn": .string(step.turn), "index": .number(Double(step.index))],
        "block": .number(Double(block)), "kind": .string(kind.rawValue), "text": .string(text),
      ])
    }

    /// 一行助手记录存进去之前（事件原样给的 message，没有 id）。
    func row(
      _ uuid: String, _ blocks: [HcJSON], type: String = "assistant",
      step: ModsStep = ModsLiveChannelTests.step, sid: String? = nil, term: String? = "t1", agentId: String? = nil
    ) -> ModsReport {
      report([
        "v": 1, "ev": "append", "sid": .string(sid ?? sessionId), "term": str(term), "agentId": str(agentId), "t": 1,
        "step": ["turn": .string(step.turn), "index": .number(Double(step.index))],
        "uuid": .string(uuid),
        "message": ["type": .string(type), "role": .string(type), "content": .array(blocks)],
      ])
    }

    /// 一轮结束；`aborted` = 这一轮是被打断的（`turn.complete` 的 `isAborted`）。
    func turnDone(
      sid: String? = nil, term: String? = "t1", agentId: String? = nil, aborted: Bool = false
    ) -> ModsReport {
      report([
        "v": 1, "ev": "turn_done", "sid": .string(sid ?? sessionId), "term": str(term), "agentId": str(agentId),
        "t": 1, "aborted": .bool(aborted),
      ])
    }

    /// 上报信封里可空的字符串字段（没带就是 null）。
    private func str(_ s: String?) -> HcJSON { s.map { .string($0) } ?? .null }

    private func report(_ json: HcJSON) -> ModsReport {
      guard let report = ModsReport.parse(json) else {
        Issue.record("测试里的上报本身不合法：\(String(decoding: json.encoded(), as: UTF8.self))")
        return ModsReport(sessionId: "bad-report", event: .turnDone(aborted: false))
      }
      return report
    }

    func text(_ s: String) -> HcJSON { ["type": "text", "text": .string(s)] }
    func thinking(_ s: String) -> HcJSON { ["type": "thinking", "thinking": .string(s), "signature": "sig"] }

    /// 会话文件里的一行助手记录（真写盘的形状；消息 id 一行一个，免得不同的行被归到一起）。
    func fileRow(uuid: String, blocks: [HcJSON]) -> String {
      let json: HcJSON = [
        "type": "assistant", "uuid": .string(uuid), "timestamp": "2026-11-30T12:00:00.000Z",
        "isSidechain": false,
        "message": [
          "id": .string("msg-\(uuid)"), "role": "assistant", "model": "claude-opus-5-5",
          "content": .array(blocks),
        ],
      ]
      return String(decoding: json.encoded(), as: UTF8.self)
    }

    /// 会话文件真的写出了这几行（Claude 比上报晚 0.1–8.7 秒才落盘）。
    func appendFile(_ rows: [String]) throws {
      try base.append(rows.joined(separator: "\n") + "\n", to: jsonl)
    }

    func makePidFile(pid: Int32, sid: String) throws {
      let json: HcJSON = ["pid": .number(Double(pid)), "sessionId": .string(sid)]
      try String(decoding: json.encoded(), as: UTF8.self).write(
        to: claudeDir.appendingPathComponent("sessions/\(pid).json"), atomically: true, encoding: .utf8)
    }
  }

  func withWorld<R: Sendable>(
    lines: [String],
    extraTerminals: [HcJSON] = [],
    hcEnv: [String: String] = [:],
    _ body: (World) async throws -> R
  ) async throws -> R {
    let clock = Clock()
    let log = LogBox()
    let ref = LiveRef()
    let base = self.base
    return try await base.withSources(
      extraTerminals: extraTerminals, lines: lines, hcEnv: hcEnv,
      makeLive: { hc, claudeDir in
        let live = LiveSessions(hc: hc, options: .init(
          claudeDir: claudeDir, log: { log.record($0) }, now: { clock.now }, parkTTL: .seconds(30)))
        ref.value = live
        ref.hc = hc
        return live
      },
      followLive: true
    ) { server, claudeDir, sessionId, _, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
      ) { grpc in
        try await body(World(
          claudeDir: claudeDir, sessionId: sessionId, live: ref.value!, log: log, clock: clock,
          chat: Bridge_V1_ChatService.Client(wrapping: grpc), hc: ref.hc!, base: base))
      }
    }
  }

  /// 写一批 fake hc 在闸门打开后要吐的通知帧。
  func writeFrames(_ frames: [HcJSON]) throws -> (path: String, gate: FrameGate) {
    let path = FileManager.default.temporaryDirectory
      .appendingPathComponent("mods-frames-\(UUID().uuidString).ndjson").path
    let text = frames.map { String(decoding: $0.encoded(), as: UTF8.self) }.joined(separator: "\n") + "\n"
    try text.write(toFile: path, atomically: true, encoding: .utf8)
    let gate = FrameGate()
    return (path, gate)
  }

  // MARK: - 断言用的形状

  func parts(_ m: Bridge_V1_ChatMessage) -> String {
    m.parts.map { part in
      switch part.kind {
      case .text(let t): return t
      case .reasoning(let r): return r.text
      case .tool(let tool): return "[tool \(tool.name)]"
      case .none: return ""
      }
    }.joined(separator: "|")
  }

  func commitParts(_ c: Bridge_V1_LiveCommit) -> (verb: String, message: Bridge_V1_ChatMessage) {
    if case .append(let message) = c.change { return ("append", message) }
    return ("update", c.update)
  }

  /// 事件序列的可读形状。临时块 id 协议里由服务端定、对客户端不透明，这里按首次出现的次序记成 b1、b2…
  func trace(_ events: [Bridge_V1_ChatEvent]) -> [String] {
    var names: [String: String] = [:]
    func block(_ id: String) -> String {
      if let name = names[id] { return name }
      let name = "b\(names.count + 1)"
      names[id] = name
      return name
    }
    return events.map { event in
      switch event.kind {
      case .snapshot(let snap):
        return "snapshot(\(snap.modsConnected ? "mods" : "no-mods"), ids=[\(snap.messages.map(\.id).joined(separator: ","))])"
      case .live(let live):
        switch live.kind {
        case .started(let s): return "started(\(block(s.blockID)),\(s.kind == .thinking ? "thinking" : "text"))"
        case .delta(let d): return "delta(\(block(d.blockID)),\(d.text))"
        case .commit(let c):
          let (verb, message) = commitParts(c)
          return "commit(\(verb) \(message.id) [\(parts(message))], drop=[\(c.dropBlockIds.map(block).joined(separator: ","))])"
        case .drop(let d): return "drop([\(d.blockIds.map(block).joined(separator: ","))])"
        case .turnDone: return "turn_done"
        case .modsState(let m): return "mods_state(\(m.connected))"
        case .none: return "live.none"
        }
      case .append(let m): return "append(\(m.id))"
      case .update(let m): return "update(\(m.id))"
      case .reset: return "reset"
      case .prompt: return "prompt"
      case .resolved: return "resolved"
      case .none: return "none"
      }
    }
  }

  /// 一条流按编号交出去的消息：快照里的 + 落盘取代追加/覆盖的。
  func deliveredIds(_ events: [Bridge_V1_ChatEvent]) -> [String] {
    var ids: [String] = []
    for event in events {
      switch event.kind {
      case .snapshot(let snap): ids += snap.messages.map(\.id)
      case .live(let live):
        if case .commit(let c) = live.kind { ids.append(commitParts(c).message.id) }
      default: break
      }
    }
    return ids
  }

  /// 先取值再比：`#expect` 的展开里放不下 `await`（值抓不下来，失败时看不到实际值），所以都走这里。
  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, sourceLine: Int = #line) {
    #expect(
      actual == expected, "实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  func expectTrue(_ value: Bool, _ what: String = "", sourceLine: Int = #line) {
    #expect(value, "应为真：\(what)", sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  // MARK: - 打开说到一半的会话

  @Test func openingMidTurnReplaysThenStreams() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello(), w.delta("你好")])
      let stream = w.open()
      // 快照 → 重放（进行中的块的全文）
      expectEqual(trace(await stream.events(3)),
                [
        "snapshot(mods, ids=[u0001])", "started(b1,text)", "delta(b1,你好)",
      ])
      // 之后的增量：一段一条
      await w.ingest([w.delta("，世界"), w.delta("！")])
      _ = await stream.events(5)
      await w.ingest([w.row("a1", [w.text("你好，世界！")])])
      _ = await stream.events(6)
      await w.ingest([w.turnDone()])
      let events = await stream.events(7)
      #expect(trace(events) == [
        "snapshot(mods, ids=[u0001])",
        "started(b1,text)", "delta(b1,你好)", "delta(b1,，世界)", "delta(b1,！)",
        "commit(append a1 [你好，世界！], drop=[b1])",
        "turn_done",
      ])
      // live 事件带的是这条流的终端
      guard case .live(let live) = events[1].kind else {
        Issue.record("第二条应为 live：\(events[1])")
        return
      }
      #expect(live.terminal == "t1")
      stream.close()
    }
  }

  /// 文件比上报晚写（实测 0.1–8.7 秒）：说完了才打开，快照里还没有最后那条，快照后面紧跟重放把它补上。
  @Test func committedMessageMissingFromTheFileIsReplayedAfterTheSnapshot() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello(), w.delta("半"), w.row("a1", [w.text("半句话")]), w.turnDone()])
      let stream = w.open()
      expectEqual(trace(await stream.events(2)),
                [
        "snapshot(mods, ids=[u0001])", "commit(append a1 [半句话], drop=[])",
      ])
      stream.close()
      // 文件赶上了：再打开快照里就有，不再重放——列表不重复
      try w.appendFile([w.fileRow(uuid: "a1", blocks: [w.text("半句话")])])
      let reopened = w.open()
      expectEqual(trace(await reopened.events(1)),
                ["snapshot(mods, ids=[u0001,a1])"])
      try? await Task.sleep(for: .milliseconds(500))
      expectEqual(await reopened.box.count,
                1)
      reopened.close()
    }
  }

  /// 断线重连、重新打开：每次快照后都有重放，按编号不重复、不缺口。
  @Test func reconnectReplaysWithoutDuplicatesOrGaps() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let first = w.open()
      _ = await first.events(1)
      // 第一段落盘了（文件还没写出）、第二段说到一半——这时断线
      let step2 = ModsStep(turn: "turn-1", index: 1)  // 第二段是工具调用之后另一次请求的回复
      await w.ingest([w.delta("答"), w.row("a1", [w.text("答案")]), w.delta("下一段", step: step2)])
      expectEqual(trace(await first.events(6)),
                [
        "snapshot(mods, ids=[u0001])", "started(b1,text)", "delta(b1,答)",
        "commit(append a1 [答案], drop=[b1])", "started(b2,text)", "delta(b2,下一段)",
      ])
      first.close()

      let second = w.open()
      // 快照缺 a1 → 重放补上；进行中的块给到目前为止的全文
      expectEqual(trace(await second.events(4)),
                [
        "snapshot(mods, ids=[u0001])", "commit(append a1 [答案], drop=[])", "started(b1,text)", "delta(b1,下一段)",
      ])
      await w.ingest([w.delta("。", step: step2)])
      _ = await second.events(5)

      // 文件有了 a1 之后再开一条：快照带着它，不重放；进行中的块照旧重放全文
      try w.appendFile([w.fileRow(uuid: "a1", blocks: [w.text("答案")])])
      let third = w.open()
      expectEqual(trace(await third.events(3)),
                [
        "snapshot(mods, ids=[u0001,a1])", "started(b1,text)", "delta(b1,下一段。)",
      ])
      await w.ingest([w.row("a2", [w.text("下一段。")], step: step2), w.turnDone()])
      // 两条流各收各的；落盘取代排在它撤掉的块之后
      let secondAll = await second.events(7)
      let thirdAll = await third.events(5)
      #expect(Array(trace(secondAll).dropFirst(4)) == [
        "delta(b1,。)", "commit(append a2 [下一段。], drop=[b1])", "turn_done",
      ])
      #expect(Array(trace(thirdAll).dropFirst(3)) == [
        "commit(append a2 [下一段。], drop=[b1])", "turn_done",
      ])
      // 按编号：每条流交出去的消息不重复、不缺口
      #expect(deliveredIds(secondAll) == ["u0001", "a1", "a2"])
      #expect(deliveredIds(thirdAll) == ["u0001", "a1", "a2"])
      second.close()
      third.close()
    }
  }

  /// 同一次回复的思考 + 正文是两个进行中的块，被一条正式消息取代；消息编号取首行记录的 uuid。
  @Test func oneMessageReplacesSeveralBlocks() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("想想", block: 0, kind: .thinking), w.delta("答案", block: 1)])
      _ = await stream.events(5)
      // 思考块先落盘，正文块后落盘——同一请求，归进同一条消息：先 append 后 update
      await w.ingest([w.row("t1", [w.thinking("想想")])])
      _ = await stream.events(6)
      await w.ingest([w.row("x1", [w.text("答案")])])
      expectEqual(trace(await stream.events(7)),
                [
        "snapshot(mods, ids=[])",
        "started(b1,thinking)", "delta(b1,想想)", "started(b2,text)", "delta(b2,答案)",
        "commit(append t1 [想想], drop=[b1])",
        "commit(update t1 [想想|答案], drop=[b2])",
      ])
      stream.close()
    }
  }

  /// Opus 5.5 的思考块正文是空的（实测）：这一行落盘不出消息，可消息编号取的是它的 uuid。
  @Test func emptyThinkingRowAnchorsTheMessageWithoutShowing() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.row("t1", [w.thinking("")])])
      try? await Task.sleep(for: .milliseconds(400))
      expectEqual(await stream.box.count,
                1)  // 空的思考行不该出消息
      await w.ingest([w.delta("Hi", block: 1)])
      await w.ingest([w.row("x1", [w.text("Hi")])])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()),
                [
        "started(b1,text)", "delta(b1,Hi)", "commit(append t1 [Hi], drop=[b1])",
      ])
      stream.close()
    }
  }

  // MARK: - 一轮结束

  @Test func turnDoneDropsWhatNeverLandedAndTheStageEmpties() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("没落盘的半截")])
      _ = await stream.events(3)
      await w.ingest([w.turnDone()])
      expectEqual(Array(trace(await stream.events(5)).dropFirst()),
                [
        "started(b1,text)", "delta(b1,没落盘的半截)", "drop([b1])", "turn_done",
      ])
      // 一轮结束：实时会话台里这条会话的进行中内容归零（用计数断言，不看全进程内存）
      expectEqual(await w.live.inProgress(sessionId: w.sessionId),
                LiveSessions.Progress(blocks: 0, parked: 0))
      stream.close()
    }
  }

  /// Claude 没说话、Mods 没上报：这条会话只有历史，`mods_connected=false`；文件再长也不推（没有定时器盯它）。
  @Test func sessionWithoutModsStaysHistoryOnly() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let stream = w.open()
      guard case .snapshot(let snap) = await stream.events(1).first?.kind else {
        Issue.record("首条应为快照")
        return
      }
      #expect(!snap.modsConnected)
      try w.appendFile([w.fileRow(uuid: "a1", blocks: [w.text("新的一句")])])
      // 等得比删掉的那套「每 2 秒读一次文件」长出一截（满载下旧定时器也可能晚触发）：把它原样加回来，这里就会变红
      try? await Task.sleep(for: .milliseconds(3000))
      expectEqual(await stream.box.count, 1)  // 没装 Mods 的会话不该有实时事件
      stream.close()
    }
  }

  // MARK: - 报到

  /// 打开之后 Mods 才报到：变了才推；之后打开的快照直接带 mods_connected=true。
  @Test func modsStateIsPushedWhenModsReportsAfterOpen() async throws {
    try await withWorld(lines: []) { w in
      let stream = w.open()
      expectEqual(trace(await stream.events(1)),
                ["snapshot(no-mods, ids=[])"])
      await w.ingest([w.hello(), w.hello()])  // 重复报到不重复推
      expectEqual(trace(await stream.events(2)),
                ["snapshot(no-mods, ids=[])", "mods_state(true)"])
      try? await Task.sleep(for: .milliseconds(400))
      expectEqual(await stream.box.count,
                2)
      stream.close()
      let again = w.open()
      expectEqual(trace(await again.events(1)),
                ["snapshot(mods, ids=[])"])
      again.close()
    }
  }

  // MARK: - 子代理

  /// Task 派出的子代理带着主会话号和 agentId 报上来：不混进主会话。
  @Test func subagentReportsNeverReachTheStream() async throws {
    try await withWorld(lines: []) { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.hello(agentId: "agent-7"), w.delta("子代理的话", agentId: "agent-7"),
        w.row("s1", [w.text("子代理的话")], agentId: "agent-7"), w.turnDone(agentId: "agent-7"),
      ])
      try? await Task.sleep(for: .milliseconds(500))
      expectEqual(await stream.box.count,
                1)
      expectEqual(await w.live.inProgress(sessionId: w.sessionId),
                LiveSessions.Progress(blocks: 0, parked: 0))
      expectEqual(await w.live.modsConnected(sessionId: w.sessionId),
                false)
      stream.close()
    }
  }

  // MARK: - 多条连接

  @Test func twoConnectionsGetTheSameEventsAndJudgeAppendOrUpdateEach() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let a = w.open()
      _ = await a.events(1)
      await w.ingest([w.delta("答")])
      _ = await a.events(3)
      // 第二条连接在说到一半时打开：快照 + 重放全文
      let b = w.open()
      expectEqual(trace(await b.events(3)),
                ["snapshot(mods, ids=[u0001])", "started(b1,text)", "delta(b1,答)"])
      // 同一条消息分两行落盘：先 append 后 update
      await w.ingest([w.row("a1", [w.text("答")])])
      _ = await a.events(4)
      _ = await b.events(4)
      // 文件写出第一行之后再开一条：快照里的编号算「发过」，之后也是 update
      try w.appendFile([w.fileRow(uuid: "a1", blocks: [w.text("答")])])
      let c = w.open()
      _ = await c.events(1)
      await w.ingest([w.row("a1b", [w.text("案")])])
      _ = await a.events(5)
      _ = await b.events(5)
      let cAll = await c.events(2)
      expectEqual(Array(trace(await b.events()).dropFirst()),
                [
        "started(b1,text)", "delta(b1,答)",
        "commit(append a1 [答], drop=[b1])",
        "commit(update a1 [答|案], drop=[])",
      ])
      expectEqual(trace(await a.events()),
                ["snapshot(mods, ids=[u0001])"] + Array(trace(await b.events()).dropFirst()))
      #expect(trace(cAll) == ["snapshot(mods, ids=[u0001,a1])", "commit(update a1 [答|案], drop=[])"])
      a.close()
      b.close()
      c.close()
    }
  }

  // MARK: - 对不上终端的上报

  /// pid 文件还没写出来：先暂存；下一份上报到达时对上了，按序补处理。
  @Test func unmappedReportsAreParkedAndFlushedInOrderOnceTheTerminalIsKnown() async throws {
    try await withWorld(lines: [], extraTerminals: [hcTerm("t2", pid: 999)]) { w in
      await w.ingest([
        w.hello(sid: "sess-other", term: "t2"), w.delta("A", sid: "sess-other", term: "t2"),
        w.delta("B", sid: "sess-other", term: "t2"),
      ])
      expectEqual(await w.live.inProgress(sessionId: "sess-other"),
                LiveSessions.Progress(blocks: 0, parked: 3))
      try w.makePidFile(pid: 999, sid: "sess-other")
      let stream = w.open("t2")
      expectEqual(trace(await stream.events(1)),
                ["snapshot(no-mods, ids=[])"])
      await w.ingest([w.delta("C", sid: "sess-other", term: "t2")])
      expectEqual(Array(trace(await stream.events(6)).dropFirst()),
                [
        "mods_state(true)", "started(b1,text)", "delta(b1,A)", "delta(b1,B)", "delta(b1,C)",
      ])
      expectEqual(await w.live.inProgress(sessionId: "sess-other"),
                LiveSessions.Progress(blocks: 1, parked: 0))
      #expect(w.log.lines.contains { $0.contains("sess-other") && $0.contains("3 条") }, "\(w.log.lines)")
      // live 事件带的是这条流自己的终端
      var terminals: Set<String> = []
      for event in await stream.events() {
        if case .live(let live) = event.kind { terminals.insert(live.terminal) }
      }
      expectEqual(terminals, ["t2"])
      stream.close()
    }
  }

  /// bridge 刚起、hc 表还没跟上：会话文件与 pid 文件都在、终端表里没有那个终端；表一变就重试。
  @Test func parkedReportsAreRetriedWhenTheHcTableChanges() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t2", "type": "created", "data": hcTerm("t2", pid: 999),
      ]],
    ])
    try await withWorld(lines: [], hcEnv: gate.env(frames: framesPath)) { w in
      try w.makePidFile(pid: 999, sid: "sess-other")
      await w.ingest([w.hello(sid: "sess-other", term: nil), w.delta("A", sid: "sess-other", term: nil)])
      expectEqual(await w.live.inProgress(sessionId: "sess-other"),
                LiveSessions.Progress(blocks: 0, parked: 2))
      gate.open()  // hc 表跟上了
      let flushed = await awaitUntil { await w.live.inProgress(sessionId: "sess-other").parked == 0 }
      expectTrue(flushed, "hc 表跟上后，暂存的上报应被补处理")
      let stream = w.open("t2")
      expectEqual(trace(await stream.events(3)),
                ["snapshot(mods, ids=[])", "started(b1,text)", "delta(b1,A)"])
      stream.close()
    }
  }

  /// 暂存超过保留时间仍对不上：丢弃并记日志（下一份上报到达时顺手清）。
  @Test func parkedReportsExpireWithALogLine() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(sid: "sess-nobody", term: nil), w.delta("A", sid: "sess-nobody", term: nil)])
      expectEqual(await w.live.inProgress(sessionId: "sess-nobody"),
                LiveSessions.Progress(blocks: 0, parked: 2))
      w.clock.advance(.seconds(31))
      await w.ingest([w.delta("B", sid: "sess-nobody", term: nil)])
      expectEqual(await w.live.inProgress(sessionId: "sess-nobody"),
                LiveSessions.Progress(blocks: 0, parked: 1))
      #expect(
        w.log.lines.contains { $0.contains("sess-nobody") && $0.contains("对不上") && $0.contains("2 条") },
        "\(w.log.lines)")
    }
  }

  /// 上报自带的终端与反查结果不一致：记日志，事件照反查结果走。
  @Test func terminalThatDisagreesWithTheLookupIsLogged() async throws {
    try await withWorld(
      lines: [base.userMsg("第1句", "0001")], extraTerminals: [hcTerm("t9", pid: 777)]
    ) { w in
      await w.ingest([w.hello(term: "t9")])
      let stream = w.open("t1")
      // 快照是 hello 之后取的：报到了
      expectEqual(trace(await stream.events(1)),
                ["snapshot(mods, ids=[u0001])"])
      #expect(
        w.log.lines.contains { $0.contains("t9") && $0.contains("t1") && $0.contains("不一致") },
        "\(w.log.lines)")
      stream.close()
    }
  }

  /// 已落盘的消息只留最近的一批：内存不随会话长度涨。
  @Test func landedMessagesAreCapped() async throws {
    try await withWorld(lines: []) { w in
      var reports: [ModsReport] = [w.hello()]
      for i in 0..<40 {
        let step = ModsStep(turn: "turn-\(i)", index: 0)
        reports.append(w.row("m\(i)", [w.text("第 \(i) 句")], step: step))
        reports.append(w.turnDone())
      }
      await w.ingest(reports)
      expectEqual(await w.live.landedCount(sessionId: w.sessionId), 32)
      // 一次打开重放的是最近的那些，按先后
      let stream = w.open()
      let replayed = await stream.events(33)
      expectEqual(Array(deliveredIds(replayed).prefix(3)), ["m8", "m9", "m10"])
      stream.close()
    }
  }

  /// 同一会话上 Mods 重新起来（进程重启后又 resume 了同一个会话）：上一个进程留下的半截作废。
  @Test func helloDiscardsWhatThePreviousProcessLeftBehind() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("半截")])
      _ = await stream.events(3)
      await w.ingest([w.hello()])
      expectEqual(trace(await stream.events(4)), [
        "snapshot(mods, ids=[])", "started(b1,text)", "delta(b1,半截)", "drop([b1])",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 0))
      stream.close()
    }
  }

  // MARK: - 重新报到（04 票：心跳、失败后的补报都带进行中各块的全文）

  /// bridge 刚重启、手上什么都没有：hello 带来说到一半的那段，之后开着的流靠重放看到它、接着出增量。
  @Test func helloCarryingBlocksRestoresWhatTheBridgeNeverSaw() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([
        w.hello(blocks: [w.liveBlock("想一想", block: 0, kind: .thinking), w.liveBlock("你好，世界", block: 1)]),
      ])
      let stream = w.open()
      expectEqual(trace(await stream.events(5)), [
        "snapshot(mods, ids=[u0001])", "started(b1,thinking)", "delta(b1,想一想)",
        "started(b2,text)", "delta(b2,你好，世界)",
      ])
      await w.ingest([w.delta("！", block: 1)])
      expectEqual(trace(await stream.events(6)).last, "delta(b2,！)")
      stream.close()
    }
  }

  /// bridge 漏了几段（重启那几秒里的）：hello 的全文比手上的长，只把差的那段发给开着的流；全文一样就什么都不发。
  @Test func helloOnlySendsThePartTheBridgeMissed() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello(), w.delta("你好")])
      let stream = w.open()
      _ = await stream.events(3)
      await w.ingest([w.hello(blocks: [w.liveBlock("你好，世界")])])
      let after = await stream.events(4)
      expectEqual(trace(after).count, 4)
      expectEqual(trace(after).last, "delta(b1,，世界)")
      await w.ingest([w.hello(blocks: [w.liveBlock("你好，世界")])])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 4)
      stream.close()
    }
  }

  /// hello 里的块集合比手上的少（Mods 重新起，上一轮的半截它不认了）：多出来的撤掉，留下的不动。
  @Test func helloDropsBlocksTheModsNoLongerHas() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(), w.delta("想一想", block: 0, kind: .thinking), w.delta("答案", block: 1)])
      let stream = w.open()
      _ = await stream.events(5)
      await w.ingest([w.hello(blocks: [w.liveBlock("答案", block: 1)])])
      expectEqual(trace(await stream.events(6)).last, "drop([b1])")
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 1, parked: 0))
      stream.close()
    }
  }

  /// 同一块、全文对不上（不是接着往后长）：旧的撤掉、按新的重来，不留半截。
  @Test func helloWithADivergentBlockReplacesIt() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(), w.delta("你好")])
      let stream = w.open()
      _ = await stream.events(3)
      await w.ingest([w.hello(blocks: [w.liveBlock("再见")])])
      expectEqual(Array(trace(await stream.events(6)).dropFirst(3)), ["drop([b1])", "started(b2,text)", "delta(b2,再见)"])
      stream.close()
    }
  }

  /// 心跳不结束这一轮：这一轮里已落盘的消息留在原处（同一条消息的第二行仍是 update），也不重发 mods_state。
  @Test func heartbeatHelloDoesNotEndTheTurn() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      // 思考行先落盘（开得了消息），随后一次心跳带着正文块
      await w.ingest([w.delta("想一想", block: 0, kind: .thinking), w.row("a1", [w.thinking("想一想")])])
      _ = await stream.events(4)
      await w.ingest([w.hello(blocks: [w.liveBlock("答案", block: 1)])])
      _ = await stream.events(6)
      // 正文行落盘（会话文件里每块一行，这一行只带正文）：同一条消息的第二行 → update，不是另起一条
      await w.ingest([w.row("a2", [w.text("答案")])])
      expectEqual(trace(await stream.events(7)), [
        "snapshot(mods, ids=[])",
        "started(b1,thinking)", "delta(b1,想一想)", "commit(append a1 [想一想], drop=[b1])",
        "started(b2,text)", "delta(b2,答案)",
        "commit(update a1 [想一想|答案], drop=[b2])",
      ])
      stream.close()
    }
  }

  /// 空闲时的心跳（手上没有进行中的块）：开着的流什么都收不到。
  @Test func idleHeartbeatIsInvisibleToTheStream() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.hello(blocks: []), w.hello(blocks: [])])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 1)
      stream.close()
    }
  }

  /// 关流 = 退订：没报到过、什么都没留下的条目不留在实时会话台里。
  @Test func closingTheStreamDropsItsSubscription() async throws {
    try await withWorld(lines: []) { w in
      let stream = w.open()
      _ = await stream.events(1)
      expectEqual(await w.live.sessionCount, 1)
      stream.close()
      let dropped = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(dropped, "关流后条目应清掉")
    }
  }

  /// 工具调用那一行落盘先出卡片，工具结果那一行落盘把结果回填进去（同一套归一化；逐段显示留给 06 票）。
  @Test func toolResultRowFillsInTheCall() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.row("m1", [["type": "tool_use", "id": "toolu_1", "name": "Bash", "input": ["command": "ls"]]]),
        w.row(
          "r1", [["type": "tool_result", "tool_use_id": "toolu_1", "content": "a.txt", "is_error": false]],
          type: "user"),
      ])
      let events = await stream.events(3)
      expectEqual(
        trace(events).dropFirst(),
        ["commit(append m1 [[tool Bash]], drop=[])", "commit(update m1 [[tool Bash]], drop=[])"])
      var previews: [String?] = []
      for event in events.dropFirst() {
        if case .live(let live) = event.kind, case .commit(let c) = live.kind {
          if let call = commitParts(c).message.parts.first?.tool {
            previews.append(call.hasResult ? (call.result.ok ? call.result.preview : "错误") : nil)
          }
        }
      }
      expectEqual(previews, [nil, "a.txt"])
      stream.close()
    }
  }

  /// 上一次请求的正文块还没落盘（比如那一条上报丢了），下一次请求的正文是另一块，不往旧块上接。
  @Test func aNewRequestStartsANewBlock() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.delta("旧请求的"), w.delta("新请求的", step: ModsStep(turn: "turn-1", index: 1)),
      ])
      expectEqual(
        trace(await stream.events(5)).dropFirst(),
        ["started(b1,text)", "delta(b1,旧请求的)", "started(b2,text)", "delta(b2,新请求的)"])
      stream.close()
    }
  }

  /// pid 文件正在改写、一时读不出来：拿不准就当它还在，不因为一次读失败把条目清掉。
  /// 同一个测试里走到底做正向对照：随后 pid 文件指到别的会话号，条目就被清掉——证明上面那一下判定真的被走到过。
  @Test func unreadablePidFileDoesNotEvictTheEntry() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "working"]],
      ]],
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 102, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ])
    // 两帧隔 2 秒：第一帧时 pid 文件读不出来；第二帧之前把它改成别的会话号
    let env = gate.env(frames: framesPath).merging(["FAKE_FRAME_GAP_MS": "2000"]) { _, new in new }
    try await withWorld(lines: [], hcEnv: env) { w in
      await w.ingest([w.hello()])
      expectEqual(await w.live.sessionCount, 1)
      let pidFile = w.claudeDir.appendingPathComponent("sessions/\(w.base.pid).json")
      try "{broken".write(to: pidFile, atomically: true, encoding: .utf8)
      gate.open()
      // 第一帧到了（hc 表里 t1 变成 working）、之后又留了时间：条目还在
      let firstFrame = await awaitUntil { await w.hc.get("t1")?.status?.state == .working }
      expectTrue(firstFrame, "第一帧没到")
      try? await Task.sleep(for: .milliseconds(600))
      expectEqual(await w.live.sessionCount, 1)
      // 正向对照：pid 文件指到别的会话号，第二帧到了，条目被清掉
      try w.makePidFile(pid: w.base.pid, sid: "sess-other")
      let secondFrame = await awaitUntil { await w.hc.get("t1")?.status?.state == .idle }
      expectTrue(secondFrame, "第二帧没到")
      let dropped = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(dropped, "pid 文件指到别的会话后条目应清掉——证明上面那一下确实走过了这条判定")
    }
  }

  /// 被打断：打断前说出来的部分会落盘、由落盘取代并入（文字不变），然后这一轮结束——没有东西被撤掉。
  @Test func interruptedTurnKeepsWhatWasSaid() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("说到一半")])
      _ = await stream.events(3)
      // 票 00 实测的顺序：助手正文落盘 →（引擎的一行提示，Mods 不报）→ turn.complete(isAborted)
      await w.ingest([w.row("a1", [w.text("说到一半")]), w.turnDone(aborted: true)])
      expectEqual(
        trace(await stream.events(5)).dropFirst(),
        ["started(b1,text)", "delta(b1,说到一半)", "commit(append a1 [说到一半], drop=[b1])", "turn_done"])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 0))
      stream.close()
    }
  }

  /// 思考行那一条上报丢了：正文行落盘时把同一请求里排在它前面的块一并收走——一次落盘取代撤掉多个块，
  /// 不留半截。
  @Test func aLateRowReplacesEveryBlockBeforeIt() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("想想", block: 0, kind: .thinking), w.delta("答案", block: 1)])
      _ = await stream.events(5)
      // （思考行的上报没到）正文行落盘：两个块都被这一条消息取代
      await w.ingest([w.row("x1", [w.text("答案")])])
      expectEqual(
        trace(await stream.events(6)).dropFirst(),
        [
          "started(b1,thinking)", "delta(b1,想想)", "started(b2,text)", "delta(b2,答案)",
          "commit(append x1 [答案], drop=[b1,b2])",
        ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 0))
      stream.close()
    }
  }

  /// 加密的思考块（`redacted_thinking`）开得了消息、出不了消息，消息编号取它的 uuid——所以 Mods 把它一起报。
  @Test func redactedThinkingRowAnchorsTheMessage() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.row("r1", [["type": "redacted_thinking", "data": "…"]])])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 1)
      await w.ingest([w.delta("答案", block: 1), w.row("x1", [w.text("答案")])])
      expectEqual(
        trace(await stream.events(4)).dropFirst(),
        ["started(b1,text)", "delta(b1,答案)", "commit(append r1 [答案], drop=[b1])"])
      stream.close()
    }
  }

  /// 同一会话被两个进程打开（`claude --resume`）：两个终端上的 Mods 各报各的，进行中的块、一轮结束、
  /// 报到状态互不干扰——每份上报只动它自带终端的那一份。
  @Test func twoProcessesOnOneSessionKeepSeparateTurns() async throws {
    try await withWorld(lines: [], extraTerminals: [hcTerm("t2", pid: 60456)]) { w in
      try w.makePidFile(pid: 60456, sid: w.sessionId)  // 第二个进程：同一个会话号，另一个 pid
      let a = w.open("t1")
      let b = w.open("t2")
      expectEqual(trace(await a.events(1)), ["snapshot(no-mods, ids=[])"])
      expectEqual(trace(await b.events(1)), ["snapshot(no-mods, ids=[])"])
      // 报到按终端算：t1 的 Mods 报到，t2 的流不受影响
      await w.ingest([w.hello(term: "t1")])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await b.box.count, 1)
      await w.ingest([w.hello(term: "t2"), w.delta("甲的话", term: "t1"), w.delta("乙的话", term: "t2")])
      expectEqual(
        trace(await a.events(4)).dropFirst(), ["mods_state(true)", "started(b1,text)", "delta(b1,甲的话)"])
      expectEqual(
        trace(await b.events(4)).dropFirst(), ["mods_state(true)", "started(b1,text)", "delta(b1,乙的话)"])
      // 甲这一轮结束：只动甲那一份，乙还在说的那块不受影响
      await w.ingest([w.row("a1", [w.text("甲的话")], term: "t1"), w.turnDone(term: "t1")])
      _ = await a.events(6)
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(trace(await a.events()).dropFirst(4), ["commit(append a1 [甲的话], drop=[b1])", "turn_done"])
      expectEqual(await b.box.count, 4)
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 1, parked: 0))
      await w.ingest([w.row("b1", [w.text("乙的话")], term: "t2"), w.turnDone(term: "t2")])
      expectEqual(trace(await b.events(6)).dropFirst(4), ["commit(append b1 [乙的话], drop=[b1])", "turn_done"])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 0))
      a.close()
      b.close()
    }
  }

  /// 上报没带终端号（Mods 读不到 `HC_TERMINAL_ID`）、同一会话又开着两个进程：分不出是哪个进程说的，
  /// 反查到的每个终端各收到一份。
  @Test func reportsWithoutATerminalReachEveryProcessOfTheSession() async throws {
    try await withWorld(lines: [], extraTerminals: [hcTerm("t2", pid: 60456)]) { w in
      try w.makePidFile(pid: 60456, sid: w.sessionId)
      let a = w.open("t1")
      let b = w.open("t2")
      _ = await a.events(1)
      _ = await b.events(1)
      await w.ingest([w.delta("两个进程都像在说这句话", term: nil)])
      for stream in [a, b] {
        expectEqual(
          trace(await stream.events(3)).dropFirst(),
          ["started(b1,text)", "delta(b1,两个进程都像在说这句话)"])
      }
      a.close()
      b.close()
    }
  }

  /// 暂存区还有字节上限：单会话超过 1 MiB 就先到先丢（条数远没到上限）。
  @Test func parkedBytesAreCappedPerSession() async throws {
    try await withWorld(lines: []) { w in
      let big = String(repeating: "x", count: 300_000)
      await w.ingest((0..<4).map { _ in w.delta(big, sid: "sess-big", term: nil) })
      expectEqual(await w.live.inProgress(sessionId: "sess-big"), LiveSessions.Progress(blocks: 0, parked: 3))
    }
  }

  /// 全局的字节上限：所有会话的暂存加起来超过 8 MiB，就丢所有暂存里最旧的。
  @Test func parkedBytesAreCappedInTotal() async throws {
    try await withWorld(lines: []) { w in
      let big = String(repeating: "x", count: 300_000)
      for session in (0..<10).map({ "sess-\($0)" }) {
        await w.ingest((0..<3).map { _ in w.delta(big, sid: session, term: nil) })
      }
      var parked = 0
      for session in (0..<10).map({ "sess-\($0)" }) {
        parked += await w.live.inProgress(sessionId: session).parked
      }
      // 30 条 × 30 万字节 = 900 万 > 8 MiB；丢到装得下为止
      expectEqual(parked, 27)
    }
  }

  /// 暂存区有上限：对不上终端的上报攒到 256 条之后先到先丢，补处理时把丢掉的条数记进日志。
  @Test func parkedReportsAreCapped() async throws {
    try await withWorld(lines: [], extraTerminals: [hcTerm("t2", pid: 999)]) { w in
      await w.ingest((0..<300).map { w.delta("第\($0)段", sid: "sess-cap", term: nil) })
      expectEqual(await w.live.inProgress(sessionId: "sess-cap"), LiveSessions.Progress(blocks: 0, parked: 256))
      // pid 文件写出来了：下一份上报对上了，暂存的按序补上，日志里记着因上限丢了几条
      try w.makePidFile(pid: 999, sid: "sess-cap")
      let stream = w.open("t2")
      _ = await stream.events(1)
      await w.ingest([w.delta("最后一段", sid: "sess-cap", term: "t2")])
      expectEqual(await w.live.inProgress(sessionId: "sess-cap"), LiveSessions.Progress(blocks: 1, parked: 0))
      #expect(
        w.log.lines.contains { $0.contains("sess-cap") && $0.contains("256 条") && $0.contains("44 条") },
        "\(w.log.lines)")
      stream.close()
    }
  }

  /// 终端在一轮说到一半时结束了：条目跟着清掉（内存不随开过的会话数涨）；还开着这条流的手机
  /// 先收到「撤掉进行中的块」，再收到「没有 Mods 在为这条会话上报了」。
  @Test func entryIsDroppedWhenItsTerminalIsGone() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "finished", "data": ["exit_code": 0, "reason": "exit"],
      ]],
    ])
    try await withWorld(lines: [], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(mods, ids=[])"])
      await w.ingest([w.delta("说到一半")])
      _ = await stream.events(3)
      gate.open()  // t1 结束
      let dropped = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(dropped, "终端没了，条目应清掉")
      expectEqual(trace(await stream.events(5)).dropFirst(3), ["drop([b1])", "mods_state(false)"])
      stream.close()
    }
  }

  // MARK: - 会话切换（票 10）

  /// 新会话的会话文件（/clear 之后 Claude 写的那一份）。
  func writeTranscript(_ w: World, sid: String, lines: [String]) throws {
    try (lines.joined(separator: "\n") + "\n").write(
      to: w.claudeDir.appendingPathComponent("projects/-Users-demo/\(sid).jsonl"), atomically: true, encoding: .utf8)
  }

  /// /clear、/resume 之后：Mods 带着新会话号报到，对到了这个终端、却与流开着的会话不同 → 这条流收到
  /// reset、新会话的快照、重放，之后是新会话的增量；被离开的那个会话迟到的上报进不来。
  @Test func sessionSwitchReportedByModsResetsTheStream() async throws {
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(mods, ids=[u0001])"])
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      await w.ingest([w.hello(sid: newSid), w.delta("新的回答", sid: newSid)])
      expectEqual(
        trace(await stream.events(5)),
        ["snapshot(mods, ids=[u0001])", "reset", "snapshot(mods, ids=[u0002])", "started(b1,text)", "delta(b1,新的回答)"])
      // 之后是新会话的增量；旧会话迟到的一段对不上终端（进程文件已是新会话号），不进这条流
      await w.ingest([w.delta("旧会话迟到的", sid: w.sessionId), w.delta("。", sid: newSid)])
      expectEqual(trace(await stream.events(6)).dropFirst(5), ["delta(b1,。)"])
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(await stream.box.count, 6)
      stream.close()
    }
  }

  /// 打开时进程文件还没写出来（会话号未知）：Mods 第一次为这个终端报到就算切换——reset 加新快照。
  @Test func streamOpenedBeforeTheSessionIsKnownSwitchesOnFirstReport() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let pidFile = w.claudeDir.appendingPathComponent("sessions/\(w.base.pid).json")
      try FileManager.default.removeItem(at: pidFile)
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(no-mods, ids=[])"])
      try w.makePidFile(pid: w.base.pid, sid: w.sessionId)
      await w.ingest([w.hello()])
      expectEqual(trace(await stream.events(3)), ["snapshot(no-mods, ids=[])", "reset", "snapshot(mods, ids=[u0001])"])
      stream.close()
    }
  }

  /// hc 表先变了（/clear 前后状态在动），这时进程文件已是新会话号：开着的流不丢，同样 reset 到新会话；
  /// Mods 随后为新会话报到，流上只多一声「Mods 在了」，不再 reset 第二次。
  @Test func sessionSwitchSeenOnAnHcChangeKeepsTheStream() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "status",
        "data": ["status": ["app": "claude-code", "state": "idle"]],
      ]],
    ])
    try await withWorld(lines: [base.userMsg("旧会话的话", "0001")], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      expectEqual(trace(await stream.events(1)), ["snapshot(mods, ids=[u0001])"])
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [base.userMsg("新会话的话", "0002")])
      gate.open()
      expectEqual(
        trace(await stream.events(3)), ["snapshot(mods, ids=[u0001])", "reset", "snapshot(no-mods, ids=[u0002])"])
      await w.ingest([w.hello(sid: newSid)])
      expectEqual(trace(await stream.events(4)).dropFirst(3), ["mods_state(true)"])
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(await stream.box.count, 4)
      stream.close()
    }
  }

  /// 切换的那一刻手机关了流：流已结束（退订早于重新订阅、什么也没退掉）时，重新订阅不把它挂回去。
  @Test func streamClosedDuringASwitchIsNotResubscribed() async throws {
    // 只动实时会话台本身：订阅不碰 hc，hc 客户端不启动
    let live = LiveSessions(hc: HcClient(options: .init(command: ["/usr/bin/false"])))
    let (_, continuation) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    continuation.finish()
    await live.subscribe(
      sessionId: "sess-a", terminal: "t1", knownIds: [], snapshot: .init(), id: UUID(),
      continuation: continuation, reopen: { _ in })
    expectEqual(await live.subscriberCount, 0)
    // 正向对照：开着的流照常登记
    let (openStream, open) = AsyncStream.makeStream(of: Bridge_V1_ChatEvent.OneOf_Kind.self)
    await live.subscribe(
      sessionId: "sess-a", terminal: "t1", knownIds: [], snapshot: .init(), id: UUID(),
      continuation: open, reopen: { _ in })
    expectEqual(await live.subscriberCount, 1)
    withExtendedLifetime(openStream) { open.finish() }
  }

  /// 切换后读不了新会话的文件：不给半截快照，流以 UNAVAILABLE（read_transcript_failed）收尾，手机自己重开。
  @Test func unreadableTranscriptAfterASwitchFailsTheStream() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let failed = Task { () -> RPCError? in
        do {
          try await w.chat.open(request: .init(message: .with { $0.terminal = "t1" })) { stream in
            for try await _ in stream.messages {}
          }
          return nil
        } catch let error as RPCError {
          return error
        } catch {
          return nil
        }
      }
      _ = await awaitUntil { await w.live.subscriberCount == 1 }
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try w.makePidFile(pid: w.base.pid, sid: newSid)
      try writeTranscript(w, sid: newSid, lines: [])
      let jsonl = w.claudeDir.appendingPathComponent("projects/-Users-demo/\(newSid).jsonl")
      try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: jsonl.path)
      await w.ingest([w.hello(sid: newSid)])
      let error = await failed.value
      expectEqual(error?.code, .unavailable)
      expectTrue(error?.message.hasPrefix("read_transcript_failed") == true, "实际：\(String(describing: error))")
    }
  }
}
