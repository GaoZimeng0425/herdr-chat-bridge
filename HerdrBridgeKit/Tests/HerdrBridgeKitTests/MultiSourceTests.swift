import Foundation
import GRPCCore
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 复合层：snapshot 合并、子源 snapshot 事件的「防洗牌」重合并、写路由、
/// hc notAnAgent 不误落到 zcode。zcode 侧用 fixture 库真源，hc 侧用内存假源。
@Suite
struct MultiSourceTests {

  private let nowMs: Int64 = 1_795_258_600_000

  private func hcAgent(_ terminal: String, state: Herdr_Chat_V1_AgentState = .idle) -> Herdr_Chat_V1_Agent {
    .with {
      $0.terminal = terminal
      $0.title = "hc \(terminal)"
      $0.where = "alpha"
      $0.space = "alpha"
      $0.state = state
      $0.source = .claudeCode
    }
  }

  private func zcodeFixture() -> ZcodeFixtureDb {
    let db = ZcodeFixtureDb.create()
    let day: Int64 = 24 * 3600 * 1000
    db.insertSession(
      id: "sess_z1", directory: "/Users/x/work/alpha", title: "zcode 会话",
      timeCreated: nowMs - day, timeUpdated: nowMs - 30_000, lastOutcome: nil
    )
    db.insertPresence(sessionId: "sess_z1")
    db.insertSession(
      id: "sess_z2", directory: "/Users/x/work/zonly", title: "zcode 独有空间",
      timeCreated: nowMs - day, timeUpdated: nowMs - 60_000, lastOutcome: "completed"
    )
    db.insertMessage(id: "msg_z1", sessionId: "sess_z1", role: "user", timeCreated: 1, sequence: 1)
    db.insertPart(id: "p_z1", messageId: "msg_z1", sessionId: "sess_z1", sequence: 1,
      data: jobj(("type", "text"), ("text", "zcode 你好")))
    return db
  }

  private func hcSpace(
    _ name: String, terminals: Int32 = 1, agents: Int32 = 1,
    hottest: Herdr_Chat_V1_AgentState = .idle
  ) -> Herdr_Chat_V1_Space {
    .with { $0.name = name; $0.terminals = terminals; $0.agents = agents; $0.hottest = hottest }
  }

  @Test func snapshotMergesAgentsAndSpaces() async {
    let fixture = zcodeFixture()
    defer { fixture.remove() }
    let hc = InMemoryAgentSource(
      agents: [hcAgent("t16y", state: .blocked)],
      spaces: [hcSpace("alpha", hottest: .blocked), hcSpace("pulse", terminals: 2)]
    )
    let zc = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let multi = MultiAgentSource(primary: hc, secondary: zc)

    let view = await multi.snapshot()
    #expect(view.agents.map(\.terminal) == ["t16y", "sess_z1", "sess_z2"])
    // alpha 同名归并（计数相加、hottest 取更热），zcode 独有空间追加在后
    let spaces = view.spaces
    #expect(spaces.map(\.name) == ["alpha", "pulse", "zonly"])
    #expect(spaces[0].agents == 2)
    #expect(spaces[0].hottest == .blocked)
  }

  @Test func childSnapshotEventIsReMergedNotForwardedRaw() async {
    // 核心回归：hc 的 snapshot 事件是整表替换语义，直转会把手机端的 zcode 行洗掉。
    let fixture = zcodeFixture()
    defer { fixture.remove() }
    let hc = InMemoryAgentSource(agents: [hcAgent("t16y")], spaces: [hcSpace("alpha")])
    let zc = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let multi = MultiAgentSource(primary: hc, secondary: zc)

    let updates = await multi.subscribe()
    let collected = EventCollector()
    await collected.run(updates.stream)
    _ = await multi.snapshot()  // 服务层语义：订阅后取首条

    // hc 侧重构快照（space 计数变化触发）：只有 hc 自己的行
    await hc.resnapshot(agents: [hcAgent("t16y")], spaces: [hcSpace("alpha", terminals: 5)])
    try? await Task.sleep(for: .milliseconds(300))

    let snapshots = await collected.agentSnapshots()
    #expect(!snapshots.isEmpty)
    for snap in snapshots {
      // 每一条 merged snapshot 都必须保住 zcode 行与空间
      #expect(snap.agents.map(\.terminal).contains("sess_z1"))
      #expect(snap.spaces.map(\.name).contains("zonly"))
      #expect(snap.spaces.first { $0.name == "alpha" }?.terminals == 6)  // hc 5 + zcode 1
    }
    // updated/gone 原样转发且不碰另一侧
    await hc.update(hcAgent("t16y", state: .working))
    await hc.remove("t16y")
    try? await Task.sleep(for: .milliseconds(300))
    let gone = await collected.containsGone("t16y")
    #expect(gone)
  }

  @Test func subscribeSharesChildSubscriptionAndRebuildsAfterTeardown() async throws {
    // 订阅生命周期（评审 P3 补钉）：N 个订阅者共享一份子订阅（事件各到一次不放大）；
    // 第一个退订不影响其余；全部退订拆子订阅；再订阅重建。
    let fixture = zcodeFixture()
    defer { fixture.remove() }
    let hc = InMemoryAgentSource(agents: [hcAgent("t16y")], spaces: [hcSpace("alpha")])
    let zc = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let multi = MultiAgentSource(primary: hc, secondary: zc)

    let firstSub = await multi.subscribe()
    let first = EventCollector()
    await first.run(firstSub.stream)
    let secondSub = await multi.subscribe()
    let second = EventCollector()
    await second.run(secondSub.stream)
    try? await Task.sleep(for: .milliseconds(100))

    await hc.update(hcAgent("t16y", state: .working))
    try? await Task.sleep(for: .milliseconds(300))
    // 两个订阅者各恰一次（第二个订阅者加入不重复挂子订阅）
    #expect(await first.updatedTerminals().filter { $0 == "t16y" }.count == 1)
    #expect(await second.updatedTerminals().filter { $0 == "t16y" }.count == 1)

    // 第一个退订后第二个仍收事件
    firstSub.cancel()
    try? await Task.sleep(for: .milliseconds(200))
    await hc.update(hcAgent("t16y", state: .done))
    try? await Task.sleep(for: .milliseconds(300))
    #expect(await first.updatedTerminals().count == 1)  // 退订后不再收
    #expect(await second.updatedTerminals().filter { $0 == "t16y" }.count == 2)

    // 全部退订 → 子订阅拆除 → 新订阅者重建后照常收事件
    secondSub.cancel()
    try? await Task.sleep(for: .milliseconds(300))
    let thirdSub = await multi.subscribe()
    let third = EventCollector()
    await third.run(thirdSub.stream)
    try? await Task.sleep(for: .milliseconds(100))
    await hc.update(hcAgent("t16y", state: .error))
    try? await Task.sleep(for: .milliseconds(300))
    #expect(await third.updatedTerminals().filter { $0 == "t16y" }.count == 1)
    thirdSub.cancel()
  }

  @Test func setLabelRoutesPrimaryFirstThenSecondary() async throws {
    let fixture = zcodeFixture()
    defer { fixture.remove() }
    let hc = InMemoryAgentSource(agents: [hcAgent("t16y")])
    let zc = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let multi = MultiAgentSource(primary: hc, secondary: zc)

    // hc 终端打到 hc（内存源物化 index）
    let labeled = try await multi.setLabel(terminal: "t16y", labels: ["index": "看板A"])
    #expect(labeled?.index == "看板A")
    // zcode 终端：hc 答 nil → zcode 也 nil（02 无 label 持久化）→ 服务层 NOT_FOUND
    #expect(try await multi.setLabel(terminal: "sess_z1", labels: ["index": "x"]) == nil)
  }

  // MARK: - Chat 路由

  @Test func chatOpenRoutesByTerminal() async throws {
    let fixture = zcodeFixture()
    defer { fixture.remove() }
    let hc = InMemoryChatSource()
    await hc.seed(terminal: "t16y", messages: [
      .with { $0.id = "m1"; $0.terminal = "t16y"; $0.role = .user; $0.ts = "t" }
    ])
    let zc = ZcodeChatSource(dbPath: fixture.path)
    let multi = MultiChatSource(primary: hc, secondary: zc)

    // hc 终端 → hc 快照
    let hcOpened = try await multi.open(terminal: "t16y", limit: 10)
    #expect(hcOpened?.snapshot.messages.first?.id == "m1")
    // hc 不认识 → zcode 会话
    let zcOpened = try await multi.open(terminal: "sess_z1", limit: 10)
    #expect(zcOpened?.snapshot.messages.first?.parts.first?.text == "zcode 你好")
    #expect(zcOpened?.snapshot.messages.first?.source == .zcode)
    // 两边都不认识 → nil（NOT_FOUND）
    #expect(try await multi.open(terminal: "nope", limit: 10) == nil)
    // history 同路由
    let page = try await multi.history(terminal: "sess_z1", before: "msg_z1", limit: 10)
    #expect(page?.messages.isEmpty == true)
  }

  @Test func chatHcNotAnAgentPropagatesWithoutFallingThrough() async throws {
    let hc = RejectingChatSource()
    let zc = ZcodeChatSource(dbPath: "/nonexistent/zcode-db/db.sqlite")
    let multi = MultiChatSource(primary: hc, secondary: zc)
    // hc 明确说「在表但非 agent」→ 原样上抛，不能落到 zcode（终端 id 不相交，
    // 落下去只会得到 NOT_FOUND，把真实错误吞掉）
    await #expect(throws: ChatSourceError.notAnAgent("tx")) {
      _ = try await multi.open(terminal: "tx", limit: 10)
    }
  }

  @Test func chatSendRoutesOnNoSuchTerminal() async throws {
    let hc = InMemoryChatSource()
    await hc.seed(terminal: "t16y", messages: [])
    let zc = ZcodeChatSource(dbPath: "/nonexistent/zcode-db/db.sqlite")
    let multi = MultiChatSource(primary: hc, secondary: zc)

    try await multi.send(terminal: "t16y", text: "hi")
    let sent = await hc.sentTexts["t16y"]
    #expect(sent == ["hi"])
    // hc 不认识 → 转 zcode → 02 票写路径 UNIMPLEMENTED
    await #expect(throws: RPCError.self) {
      try await multi.send(terminal: "sess_x", text: "hi")
    }
  }
}

/// hc 侧对任何终端都报 notAnAgent 的桩（钉「不误落 zcode」的路由语义）。
private struct RejectingChatSource: ChatSource {
  func open(terminal: String, limit: Int) async throws -> ChatSubscription? {
    throw ChatSourceError.notAnAgent(terminal)
  }

  func history(terminal: String, before: String, limit: Int) async throws -> Herdr_Chat_V1_HistoryReply? {
    throw ChatSourceError.notAnAgent(terminal)
  }

  func send(terminal: String, text: String) async throws {
    throw ChatSourceError.notAnAgent(terminal)
  }

  func interrupt(terminal: String) async throws {
    throw ChatSourceError.notAnAgent(terminal)
  }

  func answerPrompt(terminal: String, keys: [String]) async throws {
    throw ChatSourceError.notAnAgent(terminal)
  }
}

/// 异步事件收集（快照合并断言用；300ms 停顿等扇出落定）。
actor EventCollector {
  private var kinds: [Herdr_Chat_V1_AgentEvent.OneOf_Kind] = []

  func run(_ stream: AsyncStream<Herdr_Chat_V1_AgentEvent.OneOf_Kind>) {
    Task {
      for await kind in stream {
        await self.record(kind)
      }
    }
  }

  private func record(_ kind: Herdr_Chat_V1_AgentEvent.OneOf_Kind) {
    kinds.append(kind)
  }

  func agentSnapshots() -> [Herdr_Chat_V1_AgentSnapshot] {
    kinds.compactMap {
      if case .snapshot(let snap) = $0 { return snap }
      return nil
    }
  }

  func updatedTerminals() -> [String] {
    kinds.compactMap {
      if case .updated(let agent) = $0 { return agent.terminal }
      return nil
    }
  }

  func containsGone(_ terminal: String) -> Bool {
    kinds.contains {
      if case .gone(let t) = $0 { return t == terminal }
      return false
    }
  }
}
