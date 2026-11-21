import Foundation
import GRPCCore
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// ZcodeAgentSource / ZcodeChatSource：fixture 库（真 schema 虚构内容）驱动
/// 列表过滤、状态派生、快照/翻页、写路径占位，以及 schema 守卫（US12）。
@Suite
struct ZcodeSourceTests {

  private let nowMs: Int64 = 1_795_258_600_000

  private func buildFixture() -> ZcodeFixtureDb {
    let db = ZcodeFixtureDb.create()
    let day: Int64 = 24 * 3600 * 1000
    // working：presence + 最后一条 assistant 流式中（finish 未落）——在途消息由
    // 快照测试自种（chat 测试对 sess_working 另种对话，别混）
    db.insertSession(
      id: "sess_working", directory: "/Users/x/work/alpha", title: "正在跑",
      timeCreated: nowMs - day, timeUpdated: nowMs - 30_000, lastOutcome: "completed"
    )
    db.insertPresence(sessionId: "sess_working")
    // queued（也判 working）：presence + 最后一条是 user（并发写排队，spike 04）
    db.insertSession(
      id: "sess_queued", directory: "/Users/x/work/alpha", title: "排队的",
      timeCreated: nowMs - 60_000, timeUpdated: nowMs - 30_000, lastOutcome: nil
    )
    db.insertPresence(sessionId: "sess_queued")
    // idle：presence + 回合已收尾（finish=stop）
    db.insertSession(
      id: "sess_idle", directory: "/Users/x/work/alpha", title: "开着没动",
      timeCreated: nowMs - day, timeUpdated: nowMs - 30_000, lastOutcome: nil
    )
    db.insertPresence(sessionId: "sess_idle")
    // done：无 presence，3 天前完成
    db.insertSession(
      id: "sess_done", directory: "/Users/x/work/beta", title: "收尾的",
      timeCreated: nowMs - 3 * day, timeUpdated: nowMs - 3 * day, lastOutcome: "completed"
    )
    // error：无 presence，昨天报错
    db.insertSession(
      id: "sess_error", directory: "/Users/x/work/beta", title: "炸了的",
      timeCreated: nowMs - day, timeUpdated: nowMs - day, lastOutcome: "error"
    )
    // 过滤：8 天前更新且无 presence
    db.insertSession(
      id: "sess_stale", directory: "/Users/x/work/alpha", title: "一周多前的",
      timeCreated: nowMs - 8 * day, timeUpdated: nowMs - 8 * day, lastOutcome: "completed"
    )
    // 过滤：subagent_child（虽 1 分钟前更新）
    db.insertSession(
      id: "sess_sub", directory: "/Users/x/work/alpha", title: "子代理",
      taskType: "subagent_child", timeCreated: nowMs - 60_000, timeUpdated: nowMs - 60_000
    )
    // 过滤：已删除 / 已归档
    db.insertSession(
      id: "sess_deleted", directory: "/Users/x/work/alpha", title: "删了的",
      timeCreated: nowMs - 60_000, timeUpdated: nowMs - 60_000, timeDeleted: nowMs - 30_000
    )
    db.insertSession(
      id: "sess_archived", directory: "/Users/x/work/alpha", title: "归档的",
      timeCreated: nowMs - 60_000, timeUpdated: nowMs - 60_000, timeArchived: nowMs - 30_000
    )
    // 留存：presence 在但 10 天没更新（活跃优先于时间窗）
    db.insertSession(
      id: "sess_presence_old", directory: "/Users/x/work/gamma", title: "长期开着",
      timeCreated: nowMs - 10 * day, timeUpdated: nowMs - 10 * day, lastOutcome: nil
    )
    db.insertPresence(sessionId: "sess_presence_old")
    return db
  }

  // MARK: - agents 快照

  @Test func snapshotListsActiveSessionsWithDerivedStates() async {
    let fixture = buildFixture()
    defer { fixture.remove() }
    // 在途信号消息：working=assistant 流式中、queued=最后一条 user、idle=已收尾
    fixture.insertMessage(id: "msg_w1", sessionId: "sess_working", role: "user", timeCreated: 1, sequence: 1)
    fixture.insertMessage(id: "msg_w2", sessionId: "sess_working", role: "assistant", timeCreated: 2, sequence: 2, finish: nil)
    fixture.insertMessage(id: "msg_q1", sessionId: "sess_queued", role: "user", timeCreated: 1, sequence: 1)
    fixture.insertMessage(id: "msg_i1", sessionId: "sess_idle", role: "user", timeCreated: 1, sequence: 1)
    fixture.insertMessage(id: "msg_i2", sessionId: "sess_idle", role: "assistant", timeCreated: 2, sequence: 2, finish: "stop")
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let view = await source.snapshot()

    let byId = Dictionary(uniqueKeysWithValues: view.agents.map { ($0.terminal, $0) })
    #expect(Set(byId.keys) == [
      "sess_working", "sess_queued", "sess_idle", "sess_done", "sess_error", "sess_presence_old",
    ])
    #expect(byId["sess_working"]?.state == .working)   // assistant 流式中（finish 未落）
    #expect(byId["sess_queued"]?.state == .working)    // 最后一条 user = 排队在途
    #expect(byId["sess_idle"]?.state == .idle)         // presence 在但回合已收尾
    #expect(byId["sess_done"]?.state == .done)
    #expect(byId["sess_error"]?.state == .error)
    #expect(byId["sess_presence_old"]?.state == .idle) // 无消息 = 不在途
    #expect(byId["sess_working"]?.source == .zcode)
    #expect(byId["sess_working"]?.where == "alpha")

    let spaces = Dictionary(uniqueKeysWithValues: view.spaces.map { ($0.name, $0) })
    #expect(Set(spaces.keys) == ["alpha", "beta", "gamma"])
    #expect(spaces["alpha"]?.hottest == .working)   // working×2/idle 同目录，取更热
    #expect(spaces["alpha"]?.terminals == 3)        // working+queued+idle
    #expect(spaces["alpha"]?.agents == 3)
    // done 先于 error（hc hotOrder 同序：blocked>working>idle>done>error）
    #expect(spaces["beta"]?.hottest == .done)
    #expect(spaces["beta"]?.terminals == 2)         // done+error 两个
    #expect(spaces["gamma"]?.hottest == .idle)
    #expect(await source.disabledReason == nil)
  }

  @Test func snapshotIsEmptyStreamAndLabelNil() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let stream = await source.subscribe()
    var seen = 0
    for await _ in stream.stream { seen += 1 }
    #expect(seen == 0)
    #expect(try await source.setLabel(terminal: "sess_working", labels: ["index": "x"]) == nil)
  }

  // MARK: - chat 快照与翻页

  @Test func chatOpenFullSnapshotWithLimitAndSource() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedConversation(fixture)

    let chat = ZcodeChatSource(dbPath: fixture.path)
    let opened = try await chat.open(terminal: "sess_working", limit: 2)
    let snapshot = try #require(opened).snapshot
    // 3 条消息 limit=2：保留尾部 [assistant(tool+text), user2]
    #expect(snapshot.messages.count == 2)
    #expect(snapshot.more)
    #expect(snapshot.messages.last?.source == .zcode)
    #expect(snapshot.messages.last?.role == .user)
    #expect(snapshot.messages.last?.parts.first?.text == "第二句")
    // 工具块带回填
    let firstParts = snapshot.messages.first?.parts ?? []
    #expect(firstParts.contains { part in
      if case .tool(let call) = part.kind { return call.name == "Bash" && call.result.ok }
      return false
    })
    // 事件流为空（03 票增量）
    var events = 0
    for await _ in try #require(opened).events.stream { events += 1 }
    #expect(events == 0)
  }

  @Test func chatHistoryPagesByCursorAndStaleCursorIsEmpty() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedConversation(fixture)

    let chat = ZcodeChatSource(dbPath: fixture.path)
    let firstPage = try await chat.open(terminal: "sess_working", limit: 1)
    let oldest = try #require(firstPage).snapshot.messages.first?.id ?? ""
    let older = try await chat.history(terminal: "sess_working", before: oldest, limit: 10)
    #expect(try #require(older).messages.count == 2)  // 前面还有 user1 + assistant1
    #expect(older?.more == false)
    #expect(older?.messages.first?.parts.first?.text == "第一句")
    // 过期游标（别库的 id）→ 空页，客户端以快照重建
    let stale = try await chat.history(terminal: "sess_working", before: "msg_nope", limit: 10)
    #expect(stale?.messages.isEmpty == true)
    // 未知终端 → nil（服务层 NOT_FOUND）
    #expect(try await chat.open(terminal: "sess_unknown", limit: 10) == nil)
    #expect(try await chat.history(terminal: "sess_unknown", before: "", limit: 10) == nil)
  }

  @Test func chatWritePathUnimplemented() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let chat = ZcodeChatSource(dbPath: fixture.path)
    await #expect(throws: RPCError.self) { try await chat.send(terminal: "sess_working", text: "hi") }
    await #expect(throws: RPCError.self) { try await chat.interrupt(terminal: "sess_working") }
  }

  private func seedConversation(_ db: ZcodeFixtureDb) {
    db.insertMessage(id: "msg_u1", sessionId: "sess_working", role: "user", timeCreated: 1, sequence: 1)
    db.insertPart(id: "p_u1", messageId: "msg_u1", sessionId: "sess_working", sequence: 10,
      data: jobj(("type", "text"), ("text", "第一句")))
    db.insertMessage(id: "msg_a1", sessionId: "sess_working", role: "assistant", timeCreated: 2, sequence: 2)
    db.insertPart(id: "p_a1", messageId: "msg_a1", sessionId: "sess_working", sequence: 11,
      data: "{\"type\":\"tool\",\"callID\":\"call_1\",\"tool\":\"Bash\",\"state\":{\"status\":\"completed\",\"output\":\"ok\",\"title\":\"Bash\"}}")
    db.insertPart(id: "p_a2", messageId: "msg_a1", sessionId: "sess_working", sequence: 12,
      data: jobj(("type", "text"), ("text", "改好了")))
    db.insertMessage(id: "msg_u2", sessionId: "sess_working", role: "user", timeCreated: 3, sequence: 3)
    db.insertPart(id: "p_u2", messageId: "msg_u2", sessionId: "sess_working", sequence: 13,
      data: jobj(("type", "text"), ("text", "第二句")))
  }

  // MARK: - schema 守卫（US12）

  @Test func futureSchemaDisablesSourceAndNotifiesOnce() async {
    let fixture = ZcodeFixtureDb.createFutureSchema()
    defer { fixture.remove() }
    let logs = LogBox()
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs }, log: { logs.append($0) })
    let view = await source.snapshot()
    #expect(view.agents.isEmpty)
    let reason = await source.disabledReason
    #expect(reason?.contains("结构不认识") == true)
    // 再查不重复通知，禁用状态保持
    _ = await source.snapshot()
    _ = await source.snapshot()
    #expect(logs.all.count == 1)
  }

  @Test func missingDbFileDisablesSource() async {
    let source = ZcodeAgentSource(
      dbPath: "/nonexistent/zcode-db/db.sqlite", now: { nowMs }
    )
    let view = await source.snapshot()
    #expect(view.agents.isEmpty)
    let reason = await source.disabledReason
    #expect(reason?.contains("db 文件不存在") == true)
  }

  @Test func recoveryClearsDisabledState() async {
    // 库不可用 → 文件就位 → 同一源实例恢复：disabledReason 清空
    //（ZCode 升级/重启后自动恢复的观测点）
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("zcode-fixture-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let path = dir.appendingPathComponent("db.sqlite").path
    defer { try? FileManager.default.removeItem(at: dir) }

    let source = ZcodeAgentSource(dbPath: path, now: { nowMs })
    _ = await source.snapshot()
    #expect(await source.disabledReason != nil)

    let fixture = buildFixture()
    try! FileManager.default.copyItem(atPath: fixture.path, toPath: path)
    defer { fixture.remove() }
    let view = await source.snapshot()
    #expect(!view.agents.isEmpty)
    #expect(await source.disabledReason == nil)
  }
}
