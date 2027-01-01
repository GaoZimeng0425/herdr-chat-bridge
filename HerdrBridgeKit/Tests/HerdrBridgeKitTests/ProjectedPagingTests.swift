import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 07 主缝：往上翻历史。会话文件 + Mods 上报 → 进程内 bridge → 真实 gRPC 客户端：开着 OpenProjected 流，
/// 拿手机上最上面那条的编号调 HistoryProjected，一页页往前接。只看客户端拼出来的整串。
@Suite
struct ProjectedPagingTests {

  let mods = ModsLiveChannelTests()
  let base = HcChatSourceTests()

  /// 一段长会话：夹具（各种行形状）后面接 n 轮「你一句、Claude 一句」。
  func longSession(_ rounds: Int) -> [String] {
    ProjectionFixture.lines + (0..<rounds).flatMap { i in
      [
        base.userMsg("第\(i)句", String(format: "1%03d", i)),
        ProjectedOpenTests.assistant(uuid: "a\(i)", text: "答\(i)"),
      ]
    }
  }

  /// 开一条带 limit 的 OpenProjected 流。
  func open(_ world: ModsLiveChannelTests.World, limit: Int32) -> ProjectedLiveTests.Stream {
    let box = ProjectedLiveTests.Box()
    let ended = ProjectedLiveTests.EndBox()
    let chat = world.chat
    let task = Task {
      do {
        try await chat.openProjected(
          request: .init(message: .with { $0.terminal = "t1"; $0.limit = limit }), options: CallOptions.defaults
        ) { stream in
          for try await event in stream.messages { await box.add(event) }
        }
      } catch let error as RPCError {
        ended.set(error)
      } catch {}
    }
    return ProjectedLiveTests.Stream(box: box, task: task, ended: ended)
  }

  func page(_ world: ModsLiveChannelTests.World, before: String, limit: Int32 = 0, terminal: String = "t1")
    async throws -> Bridge_V1_ProjectedHistoryReply
  {
    try await world.chat.historyProjected(
      .with { $0.terminal = terminal; $0.beforeID = before; $0.limit = limit }, options: CallOptions.defaults)
  }

  /// 从客户端手上的整串开始一页页往前翻到头，交出拼好的整串与每页条数。
  func pageToTheTop(
    _ world: ModsLiveChannelTests.World, from shown: [Bridge_V1_ProjectedEntry], more: Bool, limit: Int32 = 0
  ) async throws -> (entries: [Bridge_V1_ProjectedEntry], pages: [Int]) {
    var entries = shown
    var more = more
    var pages: [Int] = []
    while more, let top = entries.first {
      let reply = try await page(world, before: top.id, limit: limit)
      pages.append(reply.entries.count)
      entries = reply.entries + entries
      more = reply.more
      if pages.count > 100 { Issue.record("翻不到头"); break }
    }
    return (entries, pages)
  }

  func firstList(_ stream: ProjectedLiveTests.Stream) async -> Bridge_V1_ProjectedList? {
    guard case .list(let list) = await stream.events(1).first?.kind else { return nil }
    return list
  }

  func expectExpired(_ body: () async throws -> Void) async {
    do {
      try await body()
      Issue.record("应当回 cursor_expired")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
      #expect(error.message.hasPrefix("cursor_expired"))
    } catch {
      Issue.record("意外的错误 \(error)")
    }
  }

  // MARK: - 测试

  /// 打开给最后 50 条（一屏够用），more 说明前面还有。
  @Test func openGivesTheLastFiftyEntries() async throws {
    try await mods.withWorld(lines: longSession(60)) { world in
      let stream = open(world, limit: 0)
      let list = await firstList(stream)
      #expect(list?.entries.count == 50)
      #expect(list?.entries.last.map(ProjectedOpenTests.shape) == "ai a59 答59")
      #expect(list?.more == true)
      stream.close()
    }
  }

  /// 整串附一份「更早你说过的每一句」的目录（指示条据此一打开就列全）：加上整串里的，正好是整段会话你说的话，不重不漏。
  @Test func openListsWhatYouSaidBeforeTheEntries() async throws {
    try await mods.withWorld(lines: longSession(60)) { world in
      let whole = open(world, limit: 100_000)
      let all = try #require(await firstList(whole))
      whole.close()
      let said = all.entries.filter { if case .user = $0.kind { true } else { false } }.map(\.id)
      #expect(all.earlierSaid.isEmpty)

      let stream = open(world, limit: 0)
      let list = try #require(await firstList(stream))
      let shown = list.entries.filter { if case .user = $0.kind { true } else { false } }.map(\.id)
      #expect(list.earlierSaid.map(\.id) + shown == said)
      #expect(list.earlierSaid.last?.opening == "第34句")
      stream.close()
    }
  }

  /// 目录项只带第一行的开头：粘一大段进来也不会把整段发两遍；只有图片的那句是空的。
  @Test func saidMarksCarryOnlyTheOpening() {
    let long = String(repeating: "长", count: 500)
    let entries: [ProjectedEntry] = [
      .init(id: "u1", ts: "", kind: .user("\n  先看这里\n再看那里")),
      .init(id: "u2", ts: "", kind: .user(long)),
      .init(id: "u3", ts: "", kind: .user("")),
      .init(id: "a1", ts: "", kind: .assistant([])),
    ]
    let marks = projectedList(entries, limit: 1).earlierSaid
    #expect(marks.map(\.id) == ["u1", "u2", "u3"])
    #expect(marks.map(\.opening) == ["先看这里", String(repeating: "长", count: saidOpeningLimit), ""])
  }

  /// 一页页往前翻：每页 50 条（最后一页是剩下的），翻到头拼回来与整串逐条相同——翻页处不重复、不错位。
  @Test func pagesOfFiftyStitchBackToTheWholeList() async throws {
    try await mods.withWorld(lines: longSession(80)) { world in
      let whole = open(world, limit: 100_000)
      let all = await firstList(whole)?.entries ?? []
      whole.close()
      #expect(all.count > 150)

      let stream = open(world, limit: 0)
      let list = try #require(await firstList(stream))
      let (stitched, pages) = try await pageToTheTop(world, from: list.entries, more: list.more)
      #expect(stitched == all)
      #expect(pages.dropLast().allSatisfy { $0 == 50 })
      #expect(pages.reduce(50, +) == all.count)
      stream.close()
    }
  }

  /// 换个切法（打开 7 条、每页 7 条）也拼得回整串：切口落在任何位置都不丢不重。
  @Test func anyPageSizeStitchesBackToTheWholeList() async throws {
    try await mods.withWorld(lines: longSession(10)) { world in
      let whole = open(world, limit: 100_000)
      let all = await firstList(whole)?.entries ?? []
      whole.close()

      let stream = open(world, limit: 7)
      let list = try #require(await firstList(stream))
      let (stitched, pages) = try await pageToTheTop(world, from: list.entries, more: list.more, limit: 7)
      #expect(stitched.map(ProjectedOpenTests.shape) == all.map(ProjectedOpenTests.shape))
      #expect(stitched == all)
      #expect(pages.dropLast().allSatisfy { $0 == 7 })
      stream.close()
    }
  }

  /// 翻页取自流上常驻的那份投影：打开之后 Mods 送来的行已经在里面——更早那条后来被回填的工具结果，翻到它时是回填后的样子，
  /// 拼回来与重开会话看到的整串相同。
  @Test func pagesComeFromTheLiveProjection() async throws {
    let lines = [
      base.userMsg("看一下", "0001"),
      Self.assistantToolUse(uuid: "a1", id: "toolu_1"),
      base.userMsg("先别管它", "0002"),
      ProjectedOpenTests.assistant(uuid: "a2", text: "好的"),
    ]
    try await mods.withWorld(lines: lines) { world in
      let stream = open(world, limit: 1)
      let list = try #require(await firstList(stream))
      #expect(list.entries.map(ProjectedOpenTests.shape) == ["ai a2 好的"])
      await world.ingest([
        ProjectedLiveTests.toolResult(world, "r1", id: "toolu_1", "a.txt"),
        ProjectedLiveTests.userRow(world, "u3", [ProjectedLiveTests.text("再来")]),
      ])
      let shown = ProjectedLiveTests.applied(await stream.events(3))
      #expect(shown.map(ProjectedOpenTests.shape) == ["ai a2 好的", "user u3 再来"])

      let (stitched, _) = try await pageToTheTop(world, from: shown, more: list.more, limit: 1)
      #expect(stitched.map(ProjectedOpenTests.shape) == [
        "user u000 看一下", "ai a1 [Bash 列目录 ok:a.txt]", "user u000 先别管它", "ai a2 好的", "user u3 再来",
      ])
      stream.close()
    }
  }

  /// 翻页不读会话文件：打开之后文件被改写（这里直接清空），翻出来的仍是打开时那份。
  @Test func pagingDoesNotRereadTheFile() async throws {
    try await mods.withWorld(lines: longSession(3)) { world in
      let whole = open(world, limit: 100_000)
      let all = await firstList(whole)?.entries ?? []
      whole.close()
      let stream = open(world, limit: 2)
      let list = try #require(await firstList(stream))
      try Data().write(to: world.jsonl)
      let (stitched, _) = try await pageToTheTop(world, from: list.entries, more: list.more)
      #expect(stitched == all)
      stream.close()
    }
  }

  /// 编号对不上（不是这条会话里的）：cursor_expired，客户端重开 = 重发整串。
  @Test func unknownIdAsksTheClientToReopen() async throws {
    try await mods.withWorld(lines: longSession(3)) { world in
      let stream = open(world, limit: 2)
      _ = await firstList(stream)
      await expectExpired { _ = try await page(world, before: "not-in-this-session") }
      stream.close()
    }
  }

  /// 会话换号（/clear、/resume）后拿旧编号来翻：旧流已结束；新会话的流上也没有这个编号 → cursor_expired，客户端重开拿新会话的整串。
  @Test func oldIdAfterSessionSwitchAsksTheClientToReopen() async throws {
    try await mods.withWorld(lines: longSession(3)) { world in
      let stream = open(world, limit: 2)
      let top = try #require(await firstList(stream)?.entries.first?.id)
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try world.makePidFile(pid: world.base.pid, sid: newSid)
      await world.ingest([world.hello(sid: newSid)])
      #expect(await awaitUntil { stream.ended.value != nil })
      await expectExpired { _ = try await page(world, before: top) }

      let reopened = open(world, limit: 2)
      _ = await reopened.events(1)
      await expectExpired { _ = try await page(world, before: top) }
      reopened.close()
      stream.close()
    }
  }

  /// 这个终端上没有开着的新路流（流已关）：没有常驻的投影可取 → cursor_expired（重开即可）。
  @Test func noOpenStreamAsksTheClientToReopen() async throws {
    try await mods.withWorld(lines: longSession(3)) { world in
      let stream = open(world, limit: 2)
      let top = try #require(await firstList(stream)?.entries.first?.id)
      stream.close()
      #expect(await awaitUntil { (try? await page(world, before: top)) == nil })
      await expectExpired { _ = try await page(world, before: top) }
    }
  }

  /// 未知终端 → NOT_FOUND。
  @Test func unknownTerminalIsNotFound() async throws {
    try await mods.withWorld(lines: []) { world in
      do {
        _ = try await page(world, before: "x", terminal: "nope")
        Issue.record("应当 NOT_FOUND")
      } catch let error as RPCError {
        #expect(error.code == .notFound)
      }
    }
  }

  static func assistantToolUse(uuid: String, id: String) -> String {
    let json: HcJSON = [
      "type": "assistant", "uuid": .string(uuid), "timestamp": "2026-12-02T09:00:00.000Z", "isSidechain": false,
      "message": [
        "id": .string("msg-\(uuid)"), "role": "assistant", "model": "claude-opus-5-5",
        "content": [["type": "tool_use", "id": .string(id), "name": "Bash", "input": ["command": "ls", "description": "列目录"]]],
      ],
    ]
    return String(decoding: json.encoded(), as: UTF8.self)
  }
}
