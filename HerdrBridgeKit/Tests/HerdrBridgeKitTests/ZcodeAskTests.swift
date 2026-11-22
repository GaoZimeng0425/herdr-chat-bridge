import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 05 票只通知链路：tool_usage 观测镜像（approval_status='requested' 且
/// status='running'）→ blocked 派生 + prompt 卡（options 恒空、内容来自等待期
/// part 的 input）。fixture 驱动，pollOnce 手动推进（同 ZcodeIncrementalTests）。
@Suite
struct ZcodeAskTests {

  private let nowMs: Int64 = 1_795_258_600_000

  /// 基础库：开着且回合在途的会话（presence 活 = 测试进程 pid）。
  private func buildFixture() -> ZcodeFixtureDb {
    let db = ZcodeFixtureDb.create()
    db.insertSession(
      id: "sess_a", directory: "/Users/x/work/alpha", title: "会话 A",
      timeCreated: nowMs - 3_600_000, timeUpdated: nowMs - 30_000, lastOutcome: "completed"
    )
    db.insertPresence(sessionId: "sess_a")
    db.insertMessage(id: "m1", sessionId: "sess_a", role: "user", timeCreated: 1, sequence: 1)
    db.insertMessage(
      id: "m2", sessionId: "sess_a", role: "assistant", timeCreated: 2, sequence: 2,
      finish: "tool-calls"
    )
    return db
  }

  /// 等待期 part（真库实测形状：AskUserQuestion 的 state.input.questions[]）
  private let askPart = """
    {"type":"tool","callID":"call_ask","tool":"AskUserQuestion","state":{"status":"running",
    "input":{"questions":[{"header":"Approval","question":"接下来怎么做？",
    "options":[{"label":"Approve"},{"label":"Request Changes"}]}]},"title":"AskUserQuestion"}}
    """

  private func seedAsk(_ db: ZcodeFixtureDb) {
    db.insertToolUsage(
      sessionId: "sess_a", callId: "call_ask", tool: "AskUserQuestion", startedAt: 100
    )
    db.insertPart(
      id: "p_ask", messageId: "m2", sessionId: "sess_a", sequence: 20, data: askPart
    )
  }

  // MARK: - 列表态（blocked 派生）

  @Test func agentBlockedWhenAskPending() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedAsk(fixture)
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let view = await source.snapshot()
    #expect(view.agents.first { $0.terminal == "sess_a" }?.state == .blocked)
  }

  @Test func zombieAskWithoutPresenceNotBlocked() async throws {
    // runtime 死于等待：presence 退场，requested 行永不落 resolution → 不算 blocked
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedAsk(fixture)
    fixture.removePresence(sessionId: "sess_a")
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let view = await source.snapshot()
    #expect(view.agents.first { $0.terminal == "sess_a" }?.state == .done)
  }

  // MARK: - 会话侧（只通知卡）

  @Test func openEmitsNotifyPromptWhenAskPending() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedAsk(fixture)
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await source.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await events.expect("打开即在等 → 首事件只通知卡") { kinds in
      kinds.contains { kind in
        if case .prompt(let prompt) = kind {
          return prompt.screen.contains("接下来怎么做？")
            && prompt.screen.contains("不能代答")
            && prompt.options.isEmpty
        }
        return false
      }
    }
  }

  @Test func openQuietWhenNoAsk() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await source.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    try? await Task.sleep(for: .milliseconds(300))
    let count = await events.count()
    #expect(count == 0)
  }

  @Test func batchDiffPromptsOnAskAndSilentOnResolve() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await source.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await poller.pollOnce()  // 基线（无 ask）

    seedAsk(fixture)
    await poller.pollOnce()
    await events.expect("新 ask → prompt 事件") { kinds in
      kinds.contains { kind in
        if case .prompt(let prompt) = kind { return prompt.screen.contains("接下来怎么做？") }
        return false
      }
    }
    let promptCount = await events.count()

    fixture.resolveAsk(sessionId: "sess_a", callId: "call_ask", approval: "allowed")
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(300))
    // 解除不推卡（客户端由 blocked 态翻走自动藏卡）——事件数不增
    #expect(await events.count() == promptCount)
  }

  @Test func agentLeavesBlockedWhenAskResolves() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs }, poller: poller)
    let events = AgentEventCollector()
    await events.run((await source.subscribe()).stream)
    await poller.pollOnce()  // 基线

    seedAsk(fixture)
    await poller.pollOnce()
    // 进入 blocked（按序断言：基线拍洪泛的 working 在前，其后必须出现 blocked）
    for _ in 0..<3 {
      try? await Task.sleep(for: .milliseconds(150))
      let states = await events.updatedTerminals().filter { $0.0 == "sess_a" }.map(\.1)
      if states.contains(.blocked) { break }
    }
    let midStates = await events.updatedTerminals().filter { $0.0 == "sess_a" }.map(\.1)
    #expect(midStates.contains(.blocked), "进入 blocked")

    fixture.resolveAsk(sessionId: "sess_a", callId: "call_ask", approval: "allowed")
    await poller.pollOnce()
    // 解除：sess_a 的最后一个状态回到 working（末位断言，早前洪泛不算数）
    for _ in 0..<3 {
      try? await Task.sleep(for: .milliseconds(150))
      let states = await events.updatedTerminals().filter { $0.0 == "sess_a" }.map(\.1)
      if states.last == .working && states.contains(.blocked) { break }
    }
    let endStates = await events.updatedTerminals().filter { $0.0 == "sess_a" }.map(\.1)
    #expect(endStates.contains(.blocked) && endStates.last == .working, "解除回到 working")
  }

  @Test func latePartRefreshesCardContent() async throws {
    // 同 callId、part 迟落库：工具名 fallback 行要刷新成问题文本（评审 P3）
    let fixture = buildFixture()
    defer { fixture.remove() }
    // 先只种镜像行（无 part）——card 退化为工具名行
    fixture.insertToolUsage(
      sessionId: "sess_a", callId: "call_ask", tool: "AskUserQuestion", startedAt: 100
    )
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let opened = try await source.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await poller.pollOnce()  // 基线

    await poller.pollOnce()  // ask 已在 open 时种好 → 出卡（fallback 行）
    await events.expect("工具名 fallback") { kinds in
      kinds.contains { kind in
        if case .prompt(let p) = kind { return p.screen.contains("工具：AskUserQuestion") }
        return false
      }
    }

    fixture.insertPart(
      id: "p_late", messageId: "m2", sessionId: "sess_a", sequence: 21, data: askPart
    )
    await poller.pollOnce()
    await events.expect("part 迟到 → 文案刷新成问题文本") { kinds in
      let prompts = kinds.compactMap { kind -> String? in
        if case .prompt(let p) = kind { return p.screen } else { return nil }
      }
      return prompts.last?.contains("接下来怎么做？") == true
    }
  }

  @Test func resubscribeRecomputesAskState() async throws {
    // 订阅全走 → 状态清理；重开按 open 时刻现算——卡不被旧订阅的残余状态吞
    let fixture = buildFixture()
    defer { fixture.remove() }
    seedAsk(fixture)
    let poller = ZcodePoller(dbPath: fixture.path, interval: .seconds(3600))
    let source = ZcodeChatSource(dbPath: fixture.path, poller: poller)
    let first = try await source.open(terminal: "sess_a", limit: 50)
    let events1 = ChatEventCollector()
    await events1.run(try #require(first).events.stream)
    await events1.expect("首开出卡") { kinds in
      kinds.contains { if case .prompt = $0 { return true } else { return false } }
    }
    try #require(first).events.cancel()
    try? await Task.sleep(for: .milliseconds(200))  // onTermination → dropWatch 清态

    let second = try await source.open(terminal: "sess_a", limit: 50)
    let events2 = ChatEventCollector()
    await events2.run(try #require(second).events.stream)
    await events2.expect("重开再现卡") { kinds in
      kinds.contains { kind in
        if case .prompt(let p) = kind { return p.screen.contains("接下来怎么做？") }
        return false
      }
    }
  }

  // MARK: - 镜像降级（US12 精神：观测表没了只降级只通知，不牵连读写路径）

  @Test func mirrorGoneLeavesReadPathIntact() async throws {
    let fixture = buildFixture()
    defer { fixture.remove() }
    fixture.dropToolUsage()
    let agent = ZcodeAgentSource(dbPath: fixture.path, now: { nowMs })
    let view = await agent.snapshot()
    #expect(view.agents.first { $0.terminal == "sess_a" }?.state == .working)

    let logs = LogBox()
    let poller = ZcodePoller(
      dbPath: fixture.path, interval: .seconds(3600), log: { logs.append($0) }
    )
    let chat = ZcodeChatSource(
      dbPath: fixture.path, log: { logs.append($0) }, poller: poller
    )
    let opened = try await chat.open(terminal: "sess_a", limit: 50)
    let events = ChatEventCollector()
    await events.run(try #require(opened).events.stream)
    await poller.pollOnce()
    try? await Task.sleep(for: .milliseconds(300))
    #expect(await events.count() == 0)
    // 降级可见：一次性记录镜像不可用（不刷屏由 asksGoneLogged 保证）
    #expect(logs.all.contains { $0.contains("待确认镜像不可用") })
  }
}
