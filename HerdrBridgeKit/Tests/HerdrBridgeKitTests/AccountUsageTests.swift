import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 账户用量（session-info 03）：Mods `usage` 上报 → `ModsReport.parse` → `AccountUsageBoard`（只留最新一份）。
@Suite
struct AccountUsageTests {

  func usageJSON(_ limits: HcJSON, t: Double = 1_796_278_000_000) -> HcJSON {
    .object([
      "v": .number(1), "ev": .string("usage"), "sid": .string("sid-1"), "term": .string("t1"),
      "t": .number(t), "limits": limits,
    ])
  }

  static let resets5h = Date(timeIntervalSince1970: 1_796_281_800)  // 2026-12-03T07:10:00Z

  // MARK: - 解析

  @Test func parsesWindowsInOrderWithOptionalResetTime() throws {
    let report = try #require(ModsReport.parse(usageJSON(.array([
      .object(["kind": .string("five_hour"), "percentUsed": .number(47.5), "resetsAt": .string("2026-12-03T07:10:00.000Z")]),
      .object(["kind": .string("seven_day"), "percentUsed": .number(64), "resetsAt": .string("2026-12-05T17:00:00Z")]),
      .object(["kind": .string("spend_limit"), "percentUsed": .number(103)]),
    ]))))
    #expect(report.time == Date(timeIntervalSince1970: 1_796_278_000))
    #expect(report.event == .usage([
      UsageWindow(kind: "five_hour", percentUsed: 47.5, resetsAt: Self.resets5h),
      UsageWindow(kind: "seven_day", percentUsed: 64, resetsAt: Date(timeIntervalSince1970: 1_796_490_000)),
      UsageWindow(kind: "spend_limit", percentUsed: 103, resetsAt: nil),
    ]))
  }

  @Test func rejectsMalformedUsageReports() {
    #expect(ModsReport.parse(usageJSON(.string("oops"))) == nil)
    #expect(ModsReport.parse(usageJSON(.array([.object(["percentUsed": .number(1)])]))) == nil)
    #expect(ModsReport.parse(usageJSON(.array([.object(["kind": .string(""), "percentUsed": .number(1)])]))) == nil)
    #expect(ModsReport.parse(usageJSON(.array([.object(["kind": .string("five_hour")])]))) == nil)
    #expect(ModsReport.parse(usageJSON(.array([
      .object(["kind": .string("five_hour"), "percentUsed": .number(1), "resetsAt": .string("昨天")]),
    ]))) == nil)
  }

  // MARK: - 用量板

  func window(_ kind: String, _ percent: Double) -> UsageWindow {
    UsageWindow(kind: kind, percentUsed: percent, resetsAt: Self.resets5h)
  }

  @Test func boardKeepsTheNewestReadingAndIgnoresOlderOrEmptyOnes() async {
    let board = AccountUsageBoard()
    #expect(await board.current() == nil)
    let t0 = Date(timeIntervalSince1970: 1000)
    await board.record([window("five_hour", 40)], at: t0)
    // 别的会话晚到的旧读数不盖新的
    await board.record([window("five_hour", 30)], at: t0.addingTimeInterval(-5))
    // 空读数（非订阅会话）不清掉已有的
    await board.record([], at: t0.addingTimeInterval(5))
    #expect(await board.current() == AccountUsageReading(windows: [window("five_hour", 40)], measuredAt: t0))
    await board.record([window("five_hour", 41)], at: t0.addingTimeInterval(10))
    #expect(await board.current()?.windows == [window("five_hour", 41)])
  }

  @Test func boardPushesEachAcceptedReadingToSubscribers() async {
    let board = AccountUsageBoard()
    let updates = await board.subscribe()
    let t0 = Date(timeIntervalSince1970: 1000)
    await board.record([window("five_hour", 40)], at: t0)
    await board.record([window("five_hour", 10)], at: t0.addingTimeInterval(-1))  // 旧的：不推
    await board.record([window("seven_day", 64)], at: t0.addingTimeInterval(1))
    // 推送在 record 里同步入缓冲：先结束流再读，读完缓冲就退出（推漏了也不会挂住）
    updates.cancel()
    var got: [AccountUsageReading] = []
    for await reading in updates.stream { got.append(reading) }
    #expect(got.map(\.windows) == [[window("five_hour", 40)], [window("seven_day", 64)]])
  }

  // MARK: - 上报分流

  @Test func sinkRoutesUsageToTheBoardAndEverythingElseToLiveSessions() async {
    let board = AccountUsageBoard()
    let seen = Recorder()
    let sink = ModsRouting.sink(usage: board) { await seen.add($0) }
    let usage = ModsReport(sessionId: "s", time: Date(timeIntervalSince1970: 5), event: .usage([window("five_hour", 12)]))
    let other = ModsReport(sessionId: "s", event: .turnDone(aborted: false))
    await sink(usage)
    await sink(other)
    #expect(await board.current()?.windows == [window("five_hour", 12)])
    #expect(await seen.items == [other])
  }

  actor Recorder {
    var items: [ModsReport] = []
    func add(_ r: ModsReport) { items.append(r) }
  }

  // MARK: - Watch 流（gRPC 回环）

  /// 起真服务端、开 Watch 流，读前 `count` 条事件的种类；`during` 在读到第 `after` 条之后执行（驱动新读数 / 增量）。
  func watchKinds(
    agents: InMemoryAgentSource, board: AccountUsageBoard, count: Int, after: Int,
    during: @escaping @Sendable () async -> Void
  ) async throws -> [Bridge_V1_AgentEvent.OneOf_Kind] {
    let server = try await BridgeServer.start(agents: agents, chat: InMemoryChatSource(), usage: board)
    defer { server.stop() }
    return try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(address: server.host, port: server.port), transportSecurity: .plaintext)
    ) { client in
      var options = CallOptions.defaults
      options.timeout = .seconds(10)
      return try await Bridge_V1_AgentsService.Client(wrapping: client).watch(.init(), options: options) { stream in
        var kinds: [Bridge_V1_AgentEvent.OneOf_Kind] = []
        for try await event in stream.messages {
          if let kind = event.kind { kinds.append(kind) }
          if kinds.count == after { await during() }
          if kinds.count == count { break }
        }
        return kinds
      }
    }
  }

  @Test func watchSendsTheCurrentReadingThirdAndPushesNewOnes() async throws {
    let board = AccountUsageBoard()
    let t0 = Date(timeIntervalSince1970: 1_796_278_000)
    await board.record([window("five_hour", 47.5), UsageWindow(kind: "seven_day", percentUsed: 64, resetsAt: nil)], at: t0)
    let kinds = try await watchKinds(agents: InMemoryAgentSource(), board: board, count: 4, after: 3) {
      await board.record([window("five_hour", 100)], at: t0.addingTimeInterval(60))
    }
    guard kinds.count == 4, case .snapshot = kinds[0], case .status = kinds[1],
      case .usage(let first) = kinds[2], case .usage(let pushed) = kinds[3]
    else {
      Issue.record("事件顺序不对：\(kinds)")
      return
    }
    #expect(first.measuredAtMs == 1_796_278_000_000)
    #expect(first.windows.map(\.kind) == ["five_hour", "seven_day"])
    #expect(first.windows.map(\.percentUsed) == [47.5, 64])
    #expect(first.windows.map(\.resetsAtMs) == [1_796_281_800_000, 0])
    #expect(pushed.windows.map(\.percentUsed) == [100])
    #expect(pushed.measuredAtMs == 1_796_278_060_000)
  }

  @Test func watchSendsNoUsageWithoutAReading() async throws {
    let agents = InMemoryAgentSource()
    let kinds = try await watchKinds(agents: agents, board: AccountUsageBoard(), count: 3, after: 2) {
      await agents.remove("t9")
    }
    guard kinds.count == 3, case .snapshot = kinds[0], case .status = kinds[1], case .gone = kinds[2] else {
      Issue.record("没有读数时不该有 usage：\(kinds)")
      return
    }
  }

  /// 中途重推的快照（hc 重建、空间聚合变化）之后紧跟当时手上的读数。客户端把每条快照当全量替换、
  /// 会清掉读数（Android `ChatStore`）：bridge 不补发的话小条要到下一次 Mods 上报才回来，
  /// 快照晚于那次上报就一直没有（2026-12-20 用户报「首页额度时有时无」）。重推后补一条 gone 收尾：
  /// 读数没跟在快照后面时第 5 条就是它，不用等超时。
  @Test func watchResendsTheReadingAfterEveryResnapshot() async throws {
    let board = AccountUsageBoard()
    let t0 = Date(timeIntervalSince1970: 1_796_278_000)
    await board.record([window("five_hour", 47.5)], at: t0)
    let agents = InMemoryAgentSource()
    let kinds = try await watchKinds(agents: agents, board: board, count: 5, after: 3) {
      await agents.resnapshot(agents: [], spaces: [])
      await agents.remove("t9")
    }
    guard kinds.count == 5, case .snapshot = kinds[0], case .status = kinds[1], case .usage = kinds[2],
      case .snapshot = kinds[3], case .usage(let resent) = kinds[4]
    else {
      Issue.record("重推的快照后要紧跟手上的读数：\(kinds)")
      return
    }
    #expect(resent.measuredAtMs == 1_796_278_000_000)
    #expect(resent.windows.map(\.percentUsed) == [47.5])
  }

  @Test func watchResnapshotWithoutAReadingSendsNoUsage() async throws {
    let agents = InMemoryAgentSource()
    let kinds = try await watchKinds(agents: agents, board: AccountUsageBoard(), count: 4, after: 2) {
      await agents.resnapshot(agents: [], spaces: [])
      await agents.remove("t9")
    }
    guard kinds.count == 4, case .snapshot = kinds[0], case .status = kinds[1], case .snapshot = kinds[2],
      case .gone = kinds[3]
    else {
      Issue.record("没有读数时重推的快照后不该有 usage：\(kinds)")
      return
    }
  }

  /// 只有快照之后与新读数才发 usage：普通增量（updated / gone）后面不重发。
  @Test func watchDoesNotResendTheReadingAfterPlainIncrements() async throws {
    let board = AccountUsageBoard()
    await board.record([window("five_hour", 47.5)], at: Date(timeIntervalSince1970: 1_796_278_000))
    let agents = InMemoryAgentSource()
    let kinds = try await watchKinds(agents: agents, board: board, count: 5, after: 3) {
      await agents.update(.with { $0.terminal = "t9"; $0.title = "改题" })
      await agents.remove("t9")
    }
    guard kinds.count == 5, case .snapshot = kinds[0], case .status = kinds[1], case .usage = kinds[2],
      case .updated = kinds[3], case .gone = kinds[4]
    else {
      Issue.record("普通增量后面不该重发 usage：\(kinds)")
      return
    }
  }
}
