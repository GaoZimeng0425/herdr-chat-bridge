import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 02 主缝：Mods 上报 → 实时会话台 → 进程内 bridge → 真实 gRPC 客户端那条 OpenProjected 流。
/// 上报从「上报入口解析之后」那个测试注入口喂进去（与 HTTP 收到的对象完全相同），断言看客户端收到的事件
/// （按手机同一规则应用后的镜像）与实时会话台的计数。fake hc 给终端表，临时 claude 目录给 pid 文件与会话文件
/// （文件由测试写，模拟它晚于上报落盘）。这里钉实时会话台本身：暂存与补处理、上限、子代理、多进程、终端结束、退订；
/// 进行中的块与光标、占位、落盘行的显示见 Projected*Tests。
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
    let agents: Bridge_V1_AgentsService.Client<HTTP2ClientTransport.Posix>
    let hc: HcClient
    let base: HcChatSourceTests
    let source: HcChatSource

    var jsonl: URL { claudeDir.appendingPathComponent("projects/-Users-demo/\(sessionId).jsonl") }

    /// 开一条没有期限的 OpenProjected 流（关流靠 `close()`）。
    func open(_ terminal: String = "t1") -> ProjectedLiveTests.Stream {
      ProjectedLiveTests.open(self, terminal: terminal)
    }

    /// 喂进去并等到它们都落地（ingest 只入队，处理是异步的——之后断言内部计数才是确定的）。
    func ingest(_ reports: [ModsReport]) async {
      for report in reports { await live.ingest(report) }
      await live.settle()
    }

    // 上报都经真正的解析器从线上格式造出来——主缝钉的也是报文格式。

    /// 报到。`blocks` = Mods 手上进行中的各块的全文（04 票：心跳与失败后的补报都带；02 票的 Mods 不带）。
    /// `pluginVersion` = hello 里 `plugin` 自报的版本（mods-outdated；nil = 不带）。
    func hello(
      sid: String? = nil, term: String? = "t1", agentId: String? = nil, blocks: [HcJSON] = [],
      pluginVersion: String? = nil
    ) -> ModsReport {
      var fields: [String: HcJSON] = [
        "v": 1, "ev": "hello", "sid": .string(sid ?? sessionId), "term": str(term), "agentId": str(agentId), "t": 1,
      ]
      if !blocks.isEmpty { fields["blocks"] = .array(blocks) }
      if let pluginVersion {
        fields["plugin"] = ["name": .string("herdr-chat-bridge"), "version": .string(pluginVersion)]
      }
      return report(.object(fields))
    }

    /// hello 里的一块进行中内容：哪一轮哪次请求的第几块、到目前为止的全文。
    /// `agentId`（Mods 0.11.0 起）：子代理的块带它；不给就不带这个键（0.10.0 的形状）。
    func liveBlock(
      _ text: String, step: ModsStep = ModsLiveChannelTests.step, block: Int = 1, kind: ModsBlockKind = .text,
      agentId: String? = nil
    ) -> HcJSON {
      var fields: [String: HcJSON] = [
        "step": ["turn": .string(step.turn), "index": .number(Double(step.index))],
        "block": .number(Double(block)), "kind": .string(kind.rawValue), "text": .string(text),
      ]
      if let agentId { fields["agentId"] = .string(agentId) }
      return .object(fields)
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
    func str(_ s: String?) -> HcJSON { s.map { .string($0) } ?? .null }

    func report(_ json: HcJSON) -> ModsReport {
      guard let report = ModsReport.parse(json) else {
        Issue.record("测试里的上报本身不合法：\(String(decoding: json.encoded(), as: UTF8.self))")
        return ModsReport(sessionId: "bad-report", event: .turnDone(aborted: false))
      }
      return report
    }

    func text(_ s: String) -> HcJSON { ["type": "text", "text": .string(s)] }
    func thinking(_ s: String) -> HcJSON { ["type": "thinking", "thinking": .string(s), "signature": "sig"] }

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
    compactionTailWaits: [Duration] = CompactionTailReader.defaultWaits,
    expectedModsVersion: String? = nil,
    switchLimit: Duration = HcChatSource.defaultSwitchLimit,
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
          claudeDir: claudeDir, log: { log.record($0) }, now: { clock.now }, parkTTL: .seconds(30),
          expectedModsVersion: expectedModsVersion))
        ref.value = live
        ref.hc = hc
        return live
      },
      followLive: true,
      compactionTailWaits: compactionTailWaits,
      switchLimit: switchLimit
    ) { server, claudeDir, sessionId, source, _ in
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
      ) { grpc in
        try await body(World(
          claudeDir: claudeDir, sessionId: sessionId, live: ref.value!, log: log, clock: clock,
          chat: Bridge_V1_ChatService.Client(wrapping: grpc),
          agents: Bridge_V1_AgentsService.Client(wrapping: grpc), hc: ref.hc!, base: base, source: source))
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

  /// 客户端镜像里的进行中块：`b1:text(…)`（与手机同一规则应用整串与之后的事件）。
  func liveBlocks(_ events: [Bridge_V1_ProjectedEvent]) -> [String] {
    ProjectedInProgressTests.ClientView.apply(events).liveBlocks.map(ProjectedInProgressTests.liveShape)
  }

  /// 等到这条流的进行中块满足条件（最多 5 秒），交出那一刻的进行中块。
  func liveBlocks(
    _ stream: ProjectedLiveTests.Stream, until done: @escaping @Sendable ([String]) -> Bool
  ) async -> [String] {
    _ = await awaitUntil { done(self.liveBlocks(await stream.box.events)) }
    return liveBlocks(await stream.box.events)
  }

  /// 客户端镜像里的整串：`user u000 …` / `ai a1 …`。
  func entries(_ events: [Bridge_V1_ProjectedEvent]) -> [String] {
    ProjectedInProgressTests.ClientView.apply(events).entries.map(ProjectedOpenTests.shape)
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

  // MARK: - 子代理

  /// Task 派出的子代理带着主会话号和 agentId 报上来：不混进主会话（报到、片段、原样转发的行、一轮结束都不算）。
  @Test func subagentReportsNeverReachTheStream() async throws {
    try await withWorld(lines: []) { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.hello(agentId: "agent-7"), w.delta("子代理的话", agentId: "agent-7"),
        ProjectedLiveTests.response(w, "s1", [w.text("子代理的话")], agentId: "agent-7"),
        w.turnDone(agentId: "agent-7"),
      ])
      try? await Task.sleep(for: .milliseconds(500))
      expectEqual(await stream.box.count, 1)
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 0, parked: 0))
      expectEqual(await w.live.modsConnected(sessionId: w.sessionId), false)
      // 正向对照：主会话的片段照常到这条流上——上面的「什么都没收到」不是流没通
      await w.ingest([w.hello(), w.delta("主会话的话")])
      expectEqual(await liveBlocks(stream) { !$0.isEmpty }, ["b1:text(主会话的话)"])
      stream.close()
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
      expectEqual(await w.live.inProgress(sessionId: "sess-other"), LiveSessions.Progress(blocks: 0, parked: 3))
      try w.makePidFile(pid: 999, sid: "sess-other")
      let stream = w.open("t2")
      expectEqual(liveBlocks(await stream.events(1)), [])
      await w.ingest([w.delta("C", sid: "sess-other", term: "t2")])
      // 暂存的两段按到达先后补上，接着才是新来的那段
      expectEqual(await liveBlocks(stream) { $0.first?.contains("C") == true }, ["b1:text(ABC)"])
      expectEqual(await w.live.inProgress(sessionId: "sess-other"), LiveSessions.Progress(blocks: 1, parked: 0))
      #expect(w.log.lines.contains { $0.contains("sess-other") && $0.contains("3 条") }, "\(w.log.lines)")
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
      expectEqual(await w.live.inProgress(sessionId: "sess-other"), LiveSessions.Progress(blocks: 0, parked: 2))
      gate.open()  // hc 表跟上了
      let flushed = await awaitUntil { await w.live.inProgress(sessionId: "sess-other").parked == 0 }
      expectTrue(flushed, "hc 表跟上后，暂存的上报应被补处理")
      // 之后打开：首条整串里就带着补处理出来的进行中块
      let stream = w.open("t2")
      expectEqual(liveBlocks(await stream.events(1)), ["b1:text(A)"])
      stream.close()
    }
  }

  /// 暂存超过保留时间仍对不上：丢弃并记日志（下一份上报到达时顺手清）。
  @Test func parkedReportsExpireWithALogLine() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(sid: "sess-nobody", term: nil), w.delta("A", sid: "sess-nobody", term: nil)])
      expectEqual(await w.live.inProgress(sessionId: "sess-nobody"), LiveSessions.Progress(blocks: 0, parked: 2))
      w.clock.advance(.seconds(31))
      await w.ingest([w.delta("B", sid: "sess-nobody", term: nil)])
      expectEqual(await w.live.inProgress(sessionId: "sess-nobody"), LiveSessions.Progress(blocks: 0, parked: 1))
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
      #expect(
        w.log.lines.contains { $0.contains("t9") && $0.contains("t1") && $0.contains("不一致") },
        "\(w.log.lines)")
      let stream = w.open("t1")
      _ = await stream.events(1)
      // 自带 t9 的片段照反查结果落到 t1 上
      await w.ingest([w.delta("你好", term: "t9")])
      expectEqual(await liveBlocks(stream) { !$0.isEmpty }, ["b1:text(你好)"])
      stream.close()
    }
  }

  /// 最近原样转发的行只留最近的一批（128 行）：内存不随会话长度涨；打开时补的是最近的那些，按先后。
  @Test func recentRowsAreCapped() async throws {
    try await withWorld(lines: []) { w in
      var reports: [ModsReport] = [w.hello()]
      for i in 0..<140 {
        reports.append(ProjectedLiveTests.userRow(w, "m\(i)", [w.text("第 \(i) 句")]))
      }
      await w.ingest(reports)
      // 整串条数上限放宽到比会话台留的更多：看到的就是会话台留下的全部
      let stream = ProjectedLiveTests.open(w, limit: 500)
      let ids = ProjectedInProgressTests.ClientView.apply(await stream.events(1)).entries.map(\.id)
      expectEqual(ids, (12..<140).map { "m\($0)" })
      stream.close()
    }
  }

  // MARK: - 报到与心跳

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
      expectEqual(await w.live.subscriberCount, 1)
      stream.close()
      let dropped = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(dropped, "关流后条目应清掉")
      expectEqual(await w.live.subscriberCount, 0)
    }
  }

  // MARK: - Mods 版本（mods-outdated）

  /// hello 报到的版本与配套版本不符：这个终端当前会话算「版本旧」，日志记一行（会话号、终端号、两个版本都在）。
  /// 心跳再报同一版本不重记。
  @Test func mismatchedModsVersionIsOutdatedAndLoggedOnce() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      let unreported = await w.live.modsOutdated(terminal: "t1")
      expectTrue(!unreported, "没报到不算旧")
      await w.ingest([w.hello(pluginVersion: "0.9.0")])
      let outdated = await w.live.modsOutdated(terminal: "t1")
      expectTrue(outdated, "版本与配套不符")
      let lines = w.log.lines.filter { $0.contains("不是本 bridge 配套的") }
      expectEqual(lines.count, 1)
      expectTrue(lines[0].contains(w.sessionId) && lines[0].contains("t1"), "\(lines[0])")
      expectTrue(lines[0].contains("0.9.0") && lines[0].contains("0.11.0"), "\(lines[0])")
      // 心跳（同一版本再报）：不重记
      await w.ingest([w.hello(pluginVersion: "0.9.0")])
      let again = w.log.lines.filter { $0.contains("不是本 bridge 配套的") }
      expectEqual(again.count, 1)
    }
  }

  /// 版本相同、或这边没接线（配套版本 nil）：都不算旧，日志也不记。
  @Test func matchingOrUnwiredVersionIsNotOutdated() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      await w.ingest([w.hello(pluginVersion: "0.11.0")])
      let matching = await w.live.modsOutdated(terminal: "t1")
      expectTrue(!matching, "版本相同")
    }
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(pluginVersion: "0.6.0")])
      let unwired = await w.live.modsOutdated(terminal: "t1")
      expectTrue(!unwired, "配套版本 nil 一律当正常")
      expectTrue(!w.log.lines.contains { $0.contains("不是本 bridge 配套的") }, "没接线不记版本日志：\(w.log.lines)")
    }
  }

  /// 同一会话先报旧版、再报配套版（用户 /reload-plugins 之后）：不再算旧，版本变化只各记一行。
  @Test func upgradedHelloClearsOutdated() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      await w.ingest([w.hello(pluginVersion: "0.9.0")])
      let before = await w.live.modsOutdated(terminal: "t1")
      expectTrue(before, "旧版应算旧")
      await w.ingest([w.hello(pluginVersion: "0.11.0")])
      let after = await w.live.modsOutdated(terminal: "t1")
      expectTrue(!after, "换上新版后不再算旧")
      let lines = w.log.lines.filter { $0.contains("不是本 bridge 配套的") }
      expectEqual(lines.count, 1)
    }
  }

  /// 报到时没带版本（plugin 里没有版本）：不知道就不断言——不算旧，日志也不记。
  @Test func unversionedHelloIsNotOutdated() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      await w.ingest([w.hello()])
      let outdated = await w.live.modsOutdated(terminal: "t1")
      expectTrue(!outdated, "没报版本不算旧")
      expectTrue(!w.log.lines.contains { $0.contains("不是本 bridge 配套的") }, "没报版本不记版本日志：\(w.log.lines)")
    }
  }

  /// 开着的流是按「正常」发过整串的（bridge 刚重启、手机先开流、Mods 的心跳后到）：心跳报来的版本与配套不符时，
  /// 这条流以 `session_switched` 结束，手机重开拿到的整串带「版本旧」；之后的心跳版本不变，重开的流不再被打断。
  /// 对照：版本相同的心跳到达时不结束开着的流。
  @Test func streamOpenedBeforeTheVersionIsKnownEndsOnceItIs() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.hello(pluginVersion: "0.6.0")])
      expectTrue(await awaitUntil { stream.ended.value != nil }, "版本不符记下后开着的流应结束")
      expectEqual(stream.ended.value?.code, .unavailable)
      expectTrue(stream.ended.value?.message.hasPrefix("session_switched") == true, "\(String(describing: stream.ended.value))")
      let reopened = w.open()
      let first = await reopened.events(1).first
      guard case .list(let list)? = first?.kind else {
        Issue.record("重开的首条应为整串，实际：\(first.map { String(describing: $0.kind) } ?? "无")")
        return
      }
      expectEqual(list.adapterState, Bridge_V1_AdapterState.outdated)
      await w.ingest([w.hello(pluginVersion: "0.6.0")])
      try? await Task.sleep(for: .milliseconds(500))
      expectTrue(reopened.ended.value == nil, "心跳版本不变，重开的流不该被打断：\(String(describing: reopened.ended.value))")
      reopened.close()
      stream.close()
    }
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.hello(pluginVersion: "0.11.0")])
      try? await Task.sleep(for: .milliseconds(500))
      expectTrue(stream.ended.value == nil, "版本相同的心跳不该结束开着的流：\(String(describing: stream.ended.value))")
      stream.close()
    }
  }

  /// 版本旧的会话首条整串报「版本旧」；配套版本相同与没接线的会话照旧「正常」。
  @Test func openListCarriesOutdatedAdapterState() async throws {
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      await w.ingest([w.hello(pluginVersion: "0.9.0")])
      let stream = w.open()
      let events = await stream.events(1)
      guard case .list(let list)? = events.first?.kind else {
        Issue.record("首条应为整串，实际：\(events.first.map { String(describing: $0.kind) } ?? "无")")
        return
      }
      expectEqual(list.adapterState, Bridge_V1_AdapterState.outdated)
      stream.close()
    }
    try await withWorld(lines: [], expectedModsVersion: "0.11.0") { w in
      await w.ingest([w.hello(pluginVersion: "0.11.0")])
      let stream = w.open()
      let events = await stream.events(1)
      guard case .list(let list)? = events.first?.kind else {
        Issue.record("首条应为整串，实际：\(events.first.map { String(describing: $0.kind) } ?? "无")")
        return
      }
      expectEqual(list.adapterState, Bridge_V1_AdapterState.ok)
      stream.close()
    }
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(pluginVersion: "0.9.0")])
      let stream = w.open()
      let events = await stream.events(1)
      guard case .list(let list)? = events.first?.kind else {
        Issue.record("首条应为整串，实际：\(events.first.map { String(describing: $0.kind) } ?? "无")")
        return
      }
      expectEqual(list.adapterState, Bridge_V1_AdapterState.ok)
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

  // MARK: - 同一会话的两个进程

  /// 一行助手回复（response 门），落在指定终端上。
  func response(_ w: World, _ uuid: String, _ text: String, term: String) -> ModsReport {
    w.report([
      "v": 1, "ev": "row", "sid": .string(w.sessionId), "term": .string(term), "t": 1_764_666_000_000,
      "agentId": .null, "door": "response", "origin": ["model": "claude-opus-5-5"], "uuid": .string(uuid),
      "step": ["turn": .string(Self.step.turn), "index": .number(Double(Self.step.index))],
      "message": ["type": "assistant", "role": "assistant", "content": [w.text(text)]],
    ])
  }

  /// 同一会话被两个进程打开（`claude --resume`）：两个终端上的 Mods 各报各的，进行中的块、落盘、一轮结束
  /// 互不干扰——每份上报只动它自带终端的那一份。
  @Test func twoProcessesOnOneSessionKeepSeparateTurns() async throws {
    try await withWorld(lines: [], extraTerminals: [hcTerm("t2", pid: 60456)]) { w in
      try w.makePidFile(pid: 60456, sid: w.sessionId)  // 第二个进程：同一个会话号，另一个 pid
      let a = w.open("t1")
      let b = w.open("t2")
      _ = await a.events(1)
      _ = await b.events(1)
      await w.ingest([w.hello(term: "t1"), w.hello(term: "t2"), w.delta("甲的话", term: "t1"), w.delta("乙的话", term: "t2")])
      expectEqual(await liveBlocks(a) { !$0.isEmpty }, ["b1:text(甲的话)"])
      expectEqual(await liveBlocks(b) { !$0.isEmpty }, ["b1:text(乙的话)"])
      // 甲这一轮落盘、结束：只动甲那一份，乙还在说的那块不受影响
      await w.ingest([response(w, "a1", "甲的话", term: "t1"), w.turnDone(term: "t1")])
      _ = await awaitUntil { self.entries(await a.box.events) == ["ai a1 甲的话"] }
      expectEqual(entries(await a.box.events), ["ai a1 甲的话"])
      expectEqual(liveBlocks(await a.box.events), [])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(entries(await b.box.events), [])
      expectEqual(liveBlocks(await b.box.events), ["b1:text(乙的话)"])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId), LiveSessions.Progress(blocks: 1, parked: 0))
      await w.ingest([response(w, "b1", "乙的话", term: "t2"), w.turnDone(term: "t2")])
      _ = await awaitUntil { self.entries(await b.box.events) == ["ai b1 乙的话"] }
      expectEqual(entries(await b.box.events), ["ai b1 乙的话"])
      expectEqual(liveBlocks(await b.box.events), [])
      expectEqual(entries(await a.box.events), ["ai a1 甲的话"])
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
        expectEqual(await liveBlocks(stream) { !$0.isEmpty }, ["b1:text(两个进程都像在说这句话)"])
      }
      a.close()
      b.close()
    }
  }

  // MARK: - 暂存区的上限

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
      // 留下的是最近的 256 段（第 44 段起）按先后接上，再接最后一段
      let expected = (44..<300).map { "第\($0)段" }.joined() + "最后一段"
      expectEqual(await liveBlocks(stream) { $0.first?.hasSuffix("最后一段)") == true }, ["b1:text(\(expected))"])
      stream.close()
    }
  }

  // MARK: - 终端结束

  /// 终端在一轮说到一半时结束了：条目跟着清掉（内存不随开过的会话数涨）；还开着这条流的手机
  /// 收到「终端没了」——进行中的块撤掉、光标灭。
  @Test func entryIsDroppedWhenItsTerminalIsGone() async throws {
    let (framesPath, gate) = try writeFrames([
      ["jsonrpc": "2.0", "method": "event", "params": [
        "seq": 101, "terminal": "t1", "type": "finished", "data": ["exit_code": 0, "reason": "exit"],
      ]],
    ])
    try await withWorld(lines: [], hcEnv: gate.env(frames: framesPath)) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("说到一半")])
      expectEqual(await liveBlocks(stream) { !$0.isEmpty }, ["b1:text(说到一半)"])
      gate.open()  // t1 结束
      let dropped = await awaitUntil { await w.live.sessionCount == 0 }
      expectTrue(dropped, "终端没了，条目应清掉")
      expectEqual(await liveBlocks(stream) { $0.isEmpty }, [])
      let view = ProjectedInProgressTests.ClientView.apply(await stream.box.events)
      expectEqual(ProjectedInProgressTests.cursorShape(view.cursor), "idle")
      stream.close()
    }
  }
}
