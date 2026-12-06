import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 07 的录制回放：仓里这份探头在真 omp 上跑一遍录下来的两样东西——omp 的会话文件、探头发出的全部上报
/// （`.scratch/agent-adapters/bench/record.py` 录的，`Tests/Fixtures/omp/live-{session,reports}.jsonl`；一段里有正文、思考、
/// 工具调用、被打断的一轮、子代理、压缩）——原样回放：上报按先后 POST 进真的上报入口，开着的流上接出来的整串，与重开会话时从文件
/// 算出的整串逐条一致（落盘取代成立、不出两条）。夹具缺失 = 构建破损，大声死。
@Suite
struct OmpLiveReplayTests {

  let live = OmpLiveLoopbackTests()
  var base: OmpProbeLoopbackTests { live.base }

  // MARK: - 夹具

  /// 录下来的两样东西。
  struct Recording {
    /// omp 的会话文件，一行一条记录，按先后。
    var file: [String]
    /// 探头发出的上报（线上格式原样），按先后；第一条是报到。
    var reports: [HcJSON]

    /// 到第 `count` 条上报为止、探头报上来的记录编号，最后 `lag` 条除外（omp 把记录记进内存就报，写进文件晚一步）。
    func landedIds(count: Int, lag: Int) -> Set<String> {
      var ids: [String] = []
      for report in reports.prefix(count) where report["ev"]?.string == "live" {
        for item in report["items"]?.array ?? [] where item["ev"]?.string == "rows" {
          for row in item["rows"]?.array ?? [] {
            if let id = row["entry"]?["id"]?.string { ids.append(id) }
          }
        }
      }
      return Set(ids.dropLast(lag))
    }

    /// 会话文件写到第 `count` 条上报为止的样子：没有编号的行（会话头…）都留，有编号的只留已经落盘的。
    func fileLines(count: Int, lag: Int) -> [String] {
      let landed = landedIds(count: count, lag: lag)
      return file.filter { line in
        guard let id = HcJSON.parse(Data(line.utf8))?["id"]?.string else { return true }
        return landed.contains(id)
      }
    }
  }

  static func recording() -> Recording {
    Recording(
      file: OmpFixture.load("live-session"),
      reports: OmpFixture.load("live-reports").compactMap { HcJSON.parse(Data($0.utf8)) })
  }

  /// 回放一遍：先送 `openAfter` 条上报（nil = 录到一半）再打开会话——那时会话文件里是到那一刻已经落盘的记录，最后 `lag`
  /// 条还在 omp 的内存里——之后的上报照录制的先后到齐。交出这条流最终的画面、重开会话时从完整的会话文件算出的画面。
  func replay(openAfter: Int?, lag: Int) async throws -> (fed: ProjectedInProgressTests.ClientView, reopened: ProjectedInProgressTests.ClientView, events: [Bridge_V1_ProjectedEvent]) {
    let recording = Self.recording()
    let openAt = openAfter ?? recording.reports.count / 2
    let sessionFile = FileManager.default.temporaryDirectory.appendingPathComponent("omp-replay-\(UUID().uuidString).jsonl")
    defer { try? FileManager.default.removeItem(at: sessionFile) }
    try recording.fileLines(count: openAt, lag: lag).joined(separator: "\n")
      .write(to: sessionFile, atomically: true, encoding: .utf8)
    // 录制时 omp 的进程号与假 hc 的对不上：假 hc 不给前台进程号
    var result: (fed: ProjectedInProgressTests.ClientView, reopened: ProjectedInProgressTests.ClientView, events: [Bridge_V1_ProjectedEvent])?
    try await base.withWorld(terminals: [base.ompTerm("t2", pid: nil)], makeOmp: { hc, log in
      OmpAdapter(hc: hc, log: log, read: { _ in try readOmpProjectionRead(path: sessionFile.path) })
    }) { world, _ in
      try await base.client(world) { chat, _ in
        var statuses: [Int] = []
        for report in recording.reports.prefix(openAt) { statuses.append(await base.posted(world, report)) }

        let stream = live.open(world, chat, "t2")
        _ = await stream.view(1)
        for report in recording.reports.dropFirst(openAt) { statuses.append(await base.posted(world, report)) }
        live.expectEqual(statuses, Array(repeating: 200, count: recording.reports.count), "每一份上报都被认下")

        // 重开：从完整的会话文件算出的整串
        try recording.file.joined(separator: "\n").write(to: sessionFile, atomically: true, encoding: .utf8)
        let reopened = live.open(world, chat, "t2")
        let fresh = await reopened.view(1)
        // 等实时这条流追平（条数一样、进行中的区域空了、光标灭）；一直追不上就照实比，让差异自己说话
        let settled = await awaitUntil {
          let view = ProjectedInProgressTests.ClientView.apply(await stream.log.all)
          return view.entries.count == fresh.entries.count && view.liveBlocks.isEmpty && !view.cursor.replying
        }
        #expect(settled, "实时这条流追上了重开后从文件算出的整串")
        let events = await stream.events(1)
        result = (ProjectedInProgressTests.ClientView.apply(events), fresh, events)
      }
    }
    return try #require(result)
  }

  // MARK: - 回放

  /// 会话一启动（会话文件还是空的）就打开：整串全部靠探头的实时上报长出来。
  @Test func aSessionOpenedAtItsStartGrowsEntirelyFromLiveReports() async throws {
    let (fed, reopened, events) = try await replay(openAfter: 1, lag: 0)
    expectSameScreen(fed, reopened)
    #expect(reopened.entries.count > 10, "这一段录得不短：\(reopened.entries.count) 条")

    // 确实是逐段长出来的：流式片段在光标处接字、落盘的行末尾加条、工具结果回填进卡
    var deltas = 0, appended = 0, updated = 0, resets = 0
    for event in events {
      switch event.kind {
      case .liveDelta: deltas += 1
      case .appended: appended += 1
      case .updated: updated += 1
      case .liveReset: resets += 1
      default: break
      }
    }
    #expect(deltas > 20 && appended > 10, "片段 \(deltas)、加条 \(appended)、回填 \(updated)、重设 \(resets)")
    #expect(updated >= 2, "两次工具调用的结果各回填一次：\(updated)")

    let screen = reopened.entries.map(ProjectedOpenTests.shape).joined(separator: "\n")
    for expected in ["[think ", "[bash ", "[task ", "interrupted", "compacted"] {
      #expect(screen.contains(expected), "录的这一段里有「\(expected)」：\n\(screen)")
    }
  }

  /// 录到一半打开：文件里是到那一刻已经落盘的记录（最后两条还在 omp 的内存里，靠实时状态当种子补上），之后的上报照先后到齐。
  /// 这条流上接出来的整串与重开后从文件算出的整串逐条相同，进行中的区域是空的。
  @Test func aSessionOpenedHalfwayEndsWhereReopeningFromTheFileStarts() async throws {
    let (fed, reopened, _) = try await replay(openAfter: nil, lag: 2)
    expectSameScreen(fed, reopened)
  }

  func expectSameScreen(_ fed: ProjectedInProgressTests.ClientView, _ reopened: ProjectedInProgressTests.ClientView) {
    live.expectEqual(fed.entries.map(ProjectedOpenTests.shape), reopened.entries.map(ProjectedOpenTests.shape), "实时接出来的 / 重开后从文件算出的")
    #expect(fed.entries == reopened.entries, "不只内容：时间戳等其余字段也相同")
    live.expectEqual(
      fed.liveBlocks.map(ProjectedInProgressTests.liveShape), reopened.liveBlocks.map(ProjectedInProgressTests.liveShape), "进行中的区域")
    #expect(fed.cursor == reopened.cursor)
    let ids = fed.entries.map(\.id)
    live.expectEqual(Set(ids).count, ids.count, "同一个编号只出一条")
  }
}
