import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 03 票增量：poller 批次（rowid 游标 + UPDATE 盯梢）→ Agent/Chat 源事件。
/// fixture 驱动，pollOnce 手动推进（interval 配 1h 让自转循环实质休眠）。
@Suite
struct ZcodeIncrementalTests {

  private let nowMs: Int64 = 1_795_258_600_000

  /// 基础库：一个已收尾会话 + 一条完整消息（text part）。
  private func buildFixture() -> ZcodeFixtureDb {
    let db = ZcodeFixtureDb.create()
    db.insertSession(
      id: "sess_a", directory: "/Users/x/work/alpha", title: "会话 A",
      timeCreated: nowMs - 3_600_000, timeUpdated: nowMs - 3_600_000, lastOutcome: nil
    )
    db.insertPresence(sessionId: "sess_a")
    db.insertMessage(id: "m1", sessionId: "sess_a", role: "user", timeCreated: 1, sequence: 1)
    db.insertPart(id: "p1", messageId: "m1", sessionId: "sess_a", sequence: 10,
      data: jobj(("type", "text"), ("text", "第一句")))
    db.insertMessage(id: "m2", sessionId: "sess_a", role: "assistant", timeCreated: 2, sequence: 2, finish: "stop")
    db.insertPart(id: "p2", messageId: "m2", sessionId: "sess_a", sequence: 11,
      data: jobj(("type", "text"), ("text", "答完了")))
    return db
  }

  // MARK: - Poller 批次

  @Test func pollerBatchesInsertsThenQuiet() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let sink = BatchSink()
    _ = await poller.addListener(sink)
    await poller.pollOnce()  // 基线拍

    fixture.insertMessage(id: "m3", sessionId: "sess_a", role: "user", timeCreated: 3, sequence: 3)
    fixture.insertPart(id: "p3", messageId: "m3", sessionId: "sess_a", sequence: 12,
      data: jobj(("type", "text"), ("text", "新一句")))
    await poller.pollOnce()
    var batch = await sink.last
    #expect(batch?.newMessages.map { $0.row.id } == ["m3"])
    #expect(batch?.newParts.map { $0.row.id } == ["p3"])
    #expect(batch?.newParts.first?.row.sessionId == "sess_a")

    await poller.pollOnce()  // 无变化 → 空批次
    batch = await sink.last
    #expect(batch?.newMessages.isEmpty == true)
    #expect(batch?.newParts.isEmpty == true)
  }

  @Test func pollerDetectsFinishTransition() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    fixture.insertMessage(id: "m4", sessionId: "sess_a", role: "assistant", timeCreated: 4, sequence: 4, finish: nil)
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    _ = poller
    let sink = BatchSink()
    _ = await poller.addListener(sink)
    await poller.pollOnce()  // 基线：m4 在途进 signals

    fixture.updateMessageData(id: "m4", role: "assistant", finish: "stop")
    await poller.pollOnce()
    let batch = await sink.last
    #expect(batch?.finishTransitions.first?.session == "sess_a")
    #expect(batch?.finishTransitions.first?.finish == "stop")
    // signals 已收敛：下拍不再报
    await poller.pollOnce()
    let quiet = await sink.last
    #expect(quiet?.finishTransitions.isEmpty == true)
  }

  @Test func pollerWatchedPartBackfill() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    fixture.insertMessage(id: "m5", sessionId: "sess_a", role: "assistant", timeCreated: 5, sequence: 5, finish: "stop")
    let runningTool = "{\"type\":\"tool\",\"callID\":\"c1\",\"tool\":\"Bash\",\"state\":{\"status\":\"running\",\"title\":\"Bash\"}}"
    fixture.insertPart(id: "p5", messageId: "m5", sessionId: "sess_a", sequence: 13, data: runningTool)
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let sink = BatchSink()
    _ = await poller.addListener(sink)
    await poller.watchParts([try await rowidOfPart(poller: poller, fixture: fixture, id: "p5")], owner: UUID())
    await poller.pollOnce()  // 基线（含 watched 行的 data 基线）

    let done = "{\"type\":\"tool\",\"callID\":\"c1\",\"tool\":\"Bash\",\"state\":{\"status\":\"completed\",\"output\":\"ok\",\"title\":\"Bash\"}}"
    fixture.updatePartData(id: "p5", data: done)
    await poller.pollOnce()
    let batch = await sink.last
    #expect(batch?.updatedParts.first?.row.id == "p5")
  }

  @Test func primedWatchRegistrationDoesNotFalseReport() async throws {
    // 评审 P2-2：primed 后登记盯梢（生产主路径=点开在途会话）——watchParts 同步
    // 补基线，零 DB 变更的下一拍不得报 updatedParts
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let sink = BatchSink()
    _ = await poller.addListener(sink)
    await poller.pollOnce()  // 基线

    let runningTool = "{\"type\":\"tool\",\"callID\":\"c9\",\"tool\":\"Bash\",\"state\":{\"status\":\"running\",\"title\":\"Bash\"}}"
    fixture.insertMessage(id: "m9", sessionId: "sess_a", role: "assistant", timeCreated: 9, sequence: 9, finish: nil)
    fixture.insertPart(id: "p9", messageId: "m9", sessionId: "sess_a", sequence: 17, data: runningTool)
    await poller.pollOnce()  // m9/p9 已入批次
    let rowid = try await rowidOfPart(poller: poller, fixture: fixture, id: "p9")
    await poller.watchParts([rowid], owner: UUID())  // primed 状态下登记
    await poller.pollOnce()  // 无 DB 变更
    let batch = await sink.last
    #expect(batch?.updatedParts.isEmpty == true, "登记行带基线，静默拍不得假报 update")
  }

  @Test func openSnapshotBaselineSeamDeliversInsertsBetween() async throws {
    // 评审 P1：open() 是 poller 首个监听者（chat 先于 agent 订阅）——快照之后、
    // 起拍之前插入的行必须以增量送达，不得被基线吞掉
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let chat = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await chat.open(terminal: "sess_a", limit: 50)
    // open 返回前 primeNow(upTo: 快照时刻 max) 已做——模拟快照↔基线间隙的写入
    fixture.insertMessage(id: "m_gap", sessionId: "sess_a", role: "user", timeCreated: 10, sequence: 10)
    fixture.insertPart(id: "p_gap", messageId: "m_gap", sessionId: "sess_a", sequence: 18,
      data: jobj(("type", "text"), ("text", "间隙行")))
    await poller.pollOnce()
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await events.expect("gap 行送达") { kinds in
      kinds.contains { kind in
        if case .append(let m) = kind, m.id == "m_gap" { return m.parts.first?.text == "间隙行" }
        return false
      }
    }
  }

  @Test func presenceExitTransitionsState() async throws {
    // presence 退场（Desktop 关会话）→ 按 last_outcome 派生 done/idle
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs }, poller: poller)
    let events = AgentEventCollector()
    await events.run((await source.subscribe()).stream)
    await poller.pollOnce()  // 基线

    fixture.removePresence(sessionId: "sess_a")
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(200))
    let updated = await events.updatedTerminals()
    // lastOutcome=nil 的 fixture 会话 → 退场后 idle（不 in-flight、无 outcome）
    #expect(updated.contains { $0.0 == "sess_a" && $0.1 == .idle })
  }

  @Test func newSessionBurstCountsTurnOnce() async throws {
    // 评审 P2-3 回归钉：session 行与首条 user 消息同拍到达 → turn 恒 1，
    // 追加一拍不得多推 updated（防「+1 与全量补数」的顺序被倒回去）
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs }, poller: poller)
    let events = AgentEventCollector()
    await events.run((await source.subscribe()).stream)
    await poller.pollOnce()  // 基线

    // burst：新会话 + 首条 user 消息同拍
    fixture.insertSession(
      id: "sess_new", directory: "/Users/x/work/delta", title: "新会话",
      timeCreated: nowMs - 30_000, timeUpdated: nowMs - 30_000, lastOutcome: nil
    )
    fixture.insertPresence(sessionId: "sess_new")
    fixture.insertMessage(id: "mn1", sessionId: "sess_new", role: "user", timeCreated: 20, sequence: 1)
    await poller.pollOnce()
    // 静默拍：状态不变（turn 计数若双计会在此拍多推 updated(sess_new, turn=2)）
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(200))
    let agents = await events.updatedAgents().filter { $0.terminal == "sess_new" }
    #expect(!agents.isEmpty)
    #expect(agents.allSatisfy { $0.turn == 1 })
  }

  @Test func pollerCarriesBadJsonPartWithoutCrash() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let sink = BatchSink()
    _ = await poller.addListener(sink)
    await poller.pollOnce()

    fixture.insertPart(id: "pbad", messageId: "m1", sessionId: "sess_a", sequence: 14, data: "not-json{[")
    await poller.pollOnce()  // 不炸即过；poller 原样搬运，解析在归一化层跳过
    let batch = await sink.last
    #expect(batch?.newParts.map { $0.row.id } == ["pbad"])
  }

  private func rowidOfPart(poller: ZcodePoller, fixture: ZcodeFixtureDb, id: String) async throws -> Int64 {
    _ = poller
    let db = ZcodeDb(path: fixture.path)
    var cursor: Int64 = 0
    var found: Int64 = 0
    while true {
      let page = try db.partsAfter(rowid: cursor, limit: 1000)
      guard let last = page.last else { break }
      for entry in page where entry.row.id == id { found = entry.rowid }
      cursor = last.rowid
    }
    return found
  }

  // MARK: - Agent 增量

  @Test func agentEmitsUpdatedWhenTurnStartsAndGoneWhenDeleted() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs }, poller: poller)
    let events = AgentEventCollector()
    await events.run((await source.subscribe()).stream)
    await poller.pollOnce()  // 基线

    // 新回合（最后一条变 user）→ working
    fixture.insertMessage(id: "m6", sessionId: "sess_a", role: "user", timeCreated: 6, sequence: 6)
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(200))
    let updated = await events.updatedTerminals()
    #expect(updated.contains { $0.0 == "sess_a" && $0.1 == .working })

    // 会话删除 → gone
    fixture.markSessionDeleted(id: "sess_a")
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(200))
    let gone = await events.containsGone("sess_a")
    #expect(gone)
  }

  // MARK: - Chat 增量

  @Test func chatReceivesAppendUpdateAndToolBackfill() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let chat = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await chat.open(terminal: "sess_a", limit: 50)
    #expect(try #require(opened).snapshot.messages.count == 2)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await poller.pollOnce()  // 基线（open 缓存已含窗口）

    // 新 user 消息 + part → append
    fixture.insertMessage(id: "m7", sessionId: "sess_a", role: "user", timeCreated: 7, sequence: 7)
    fixture.insertPart(id: "p7", messageId: "m7", sessionId: "sess_a", sequence: 15,
      data: jobj(("type", "text"), ("text", "追问")))
    await poller.pollOnce()
    await events.expect("append user") { kinds in
      kinds.contains { kind in
        if case .append(let m) = kind, m.id == "m7" { return m.parts.first?.text == "追问" }
        return false
      }
    }

    // assistant 新消息带 running 工具 → append（result 未回填）
    fixture.insertMessage(id: "m8", sessionId: "sess_a", role: "assistant", timeCreated: 8, sequence: 8, finish: nil)
    fixture.insertPart(id: "p8", messageId: "m8", sessionId: "sess_a", sequence: 16,
      data: "{\"type\":\"tool\",\"callID\":\"c2\",\"tool\":\"Read\",\"state\":{\"status\":\"running\",\"title\":\"Read\"}}")
    await poller.pollOnce()
    await events.expect("append tool") { kinds in
      kinds.contains { kind in
        guard case .append(let m) = kind, m.id == "m8" else { return false }
        guard case .some(.tool(let call)) = m.parts.first?.kind else { return false }
        return !call.hasResult
      }
    }

    // 工具结果落定（UPDATE）→ update（result.ok 回填）
    fixture.updatePartData(id: "p8",
      data: "{\"type\":\"tool\",\"callID\":\"c2\",\"tool\":\"Read\",\"state\":{\"status\":\"completed\",\"output\":\"内容\",\"title\":\"Read\"}}")
    await poller.pollOnce()
    await events.expect("update backfill") { kinds in
      kinds.contains { kind in
        guard case .update(let m) = kind, m.id == "m8" else { return false }
        guard case .some(.tool(let call)) = m.parts.first?.kind else { return false }
        return call.hasResult && call.result.ok
      }
    }
  }

  @Test func chatIgnoresOtherSessionsTraffic() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    fixture.insertSession(
      id: "sess_b", directory: "/Users/x/work/beta", title: "会话 B",
      timeCreated: nowMs - 60_000, timeUpdated: nowMs - 60_000, lastOutcome: nil
    )
    fixture.insertPresence(sessionId: "sess_b")
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let chat = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await chat.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await poller.pollOnce()  // 基线

    fixture.insertMessage(id: "mb", sessionId: "sess_b", role: "user", timeCreated: 9, sequence: 1)
    fixture.insertPart(id: "pb", messageId: "mb", sessionId: "sess_b", sequence: 2,
      data: jobj(("type", "text"), ("text", "B 的事")))
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(200))
    let count = await events.count()
    #expect(count == 0)
  }
}

// MARK: - 测试收集器

actor BatchSink: ZcodePollListener {
  var last: ZcodeChangeBatch?

  func handleZcodeChanges(_ batch: ZcodeChangeBatch) async {
    last = batch
  }
}

actor AgentEventCollector {
  private var kinds: [Herdr_Chat_V1_AgentEvent.OneOf_Kind] = []

  func run(_ stream: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>) {
    Task {
      for await kind in stream {
        kinds.append(kind)
      }
    }
  }

  /// (terminal, state) 对
  func updatedTerminals() async -> [(String, Herdr_Chat_V1_AgentState)] {
    kinds.compactMap {
      if case .updated(let agent) = $0 { return (agent.terminal, agent.state) }
      return nil
    }
  }

  func updatedAgents() async -> [Herdr_Chat_V1_Agent] {
    kinds.compactMap {
      if case .updated(let agent) = $0 { return agent }
      return nil
    }
  }

  func containsGone(_ terminal: String) async -> Bool {
    kinds.contains {
      if case .gone(let t) = $0 { return t == terminal }
      return false
    }
  }
}

actor ChatEventCollector {
  private var kinds: [Herdr_Chat_V1_ChatEvent.OneOf_Kind] = []

  func run(_ stream: AsyncStream<Herdr_Chat_V1_ChatEvent.OneOf_Kind>) {
    Task {
      for await kind in stream {
        kinds.append(kind)
      }
    }
  }

  func count() async -> Int { kinds.count }

  func expect(
    _ label: String,
    _ check: @Sendable ([Herdr_Chat_V1_ChatEvent.OneOf_Kind]) -> Bool
  ) async {
    // 三段重试：收集协程调度慢的环境下不至于 flake
    for _ in 0..<3 {
      try? await Task.sleep(for: .milliseconds(150))
      let snapshot = kinds
      if check(snapshot) { return }
    }
    let snapshot = kinds
    #expect(check(snapshot), "未满足: \(label)")
  }
}
