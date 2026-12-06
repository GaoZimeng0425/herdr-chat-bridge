import Foundation
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 06 主缝：fake hc + omp 适配器（探头报过到的 omp 终端）+ 真上报入口 + 真实 gRPC 客户端。
/// 输入 = 探头的报到里那条会话文件（`Fixtures/omp/` 的真实录制，拷成临时文件）；输出 = OpenProjected 的首条整串、
/// HistoryProjected 的几页、这条流怎么结束。整读一次、只取当前分支、`/clear` 边界、加载更早从内存里取、没落盘与读不了、
/// 读的时候换会话——都在这一条缝上看。
@Suite
final class OmpHistoryLoopbackTests {

  let base = OmpProbeLoopbackTests()
  let dispatch = AdapterDispatchLoopbackTests()

  typealias Chat = OmpProbeLoopbackTests.Chat
  typealias Seen = OmpProbeLoopbackTests.Seen

  /// 这条用例写出来的临时文件 / 目录，用例收尾时删掉（Swift Testing 的套件没有收尾钩子，所以这个缝是 class：靠 deinit）。
  private var written: [URL] = []

  deinit { written.forEach { try? FileManager.default.removeItem(at: $0) } }

  /// 把几行写成一个会话文件，交出路径。
  func sessionFile(_ lines: [String]) throws -> String {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("omp-history-\(UUID().uuidString).jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    written.append(url)
    return url.path
  }

  /// 探头的一报道到，会话文件是 `file`。
  func hello(sid: String, file: String, term: String = "t2", why: String = "start") -> HcJSON {
    var json = base.hello(sid: sid, term: term, why: why).object ?? [:]
    json["file"] = .string(file)
    return .object(json)
  }

  /// 一条的可读轮廓：`user 编号 正文` / `ai 编号 块|块` / `notice 编号 种类`；块里正文只取开头 6 个字，思考只记有，工具记名字与结果。
  static func outline(_ entry: Bridge_V1_ProjectedEntry) -> String {
    switch entry.kind {
    case .user(let user): return "user \(entry.id) \(user.text)"
    case .assistant(let ai): return "ai \(entry.id) " + ai.parts.map(outlinePart).joined(separator: "|")
    case .notice(let notice):
      switch notice.kind {
      case .compacted: return "notice \(entry.id) compacted"
      case .interrupted: return "notice \(entry.id) interrupted"
      case .apiError: return "notice \(entry.id) apiError"
      default: return "notice \(entry.id) ?\(notice.kind.rawValue)"
      }
    case .none: return "none \(entry.id)"
    }
  }

  static func outlinePart(_ part: Bridge_V1_Part) -> String {
    switch part.kind {
    case .text(let text): return "text(\(text.prefix(6)))"
    case .reasoning: return "think"
    case .image: return "image"
    case .tool(let tool): return "\(tool.name)(\(tool.hasResult ? (tool.result.ok ? "ok" : "error") : "-"))"
    case .none: return "?"
    }
  }

  func outlines(_ entries: [Bridge_V1_ProjectedEntry]) -> [String] { entries.map(Self.outline) }

  /// 整串里所有工具卡，按先后。
  func toolCalls(_ entries: [Bridge_V1_ProjectedEntry]) -> [Bridge_V1_ToolCall] {
    var calls: [Bridge_V1_ToolCall] = []
    for entry in entries {
      guard case .assistant(let ai) = entry.kind else { continue }
      for part in ai.parts {
        if case .tool(let tool) = part.kind { calls.append(tool) }
      }
    }
    return calls
  }

  /// 往上翻一页（加载更早）。
  func page(_ chat: Chat, _ terminal: String, before: String, limit: Int32) async throws -> Bridge_V1_ProjectedHistoryReply {
    try await chat.historyProjected(
      .with { $0.terminal = terminal; $0.beforeID = before; $0.limit = limit }, options: base.options)
  }

  // MARK: - 打开

  let firstStepsOutline = [
    "user ad501785 /skill:implement",
    "notice 4f67c478 apiError",
    "user 08876365 clear",
    "notice f1162064 apiError",
  ]

  /// 对上号的 omp 会话点开就有历史（真实会话）：首条整串是这个会话里的那几句，适配器状态「正常」，流开着等。
  @Test func openingACheckedInSessionShowsItsHistory() async throws {
    let file = try sessionFile(OmpFixture.firstSteps)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        let posted = await base.posted(world, hello(sid: "s-a", file: file))
        #expect(posted == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        #expect(outlines(entries) == firstStepsOutline, "\(outlines(entries))")
        let state = await seen.adapterState
        #expect(state == .ok)
        let more = await seen.more
        #expect(more == false)
        let open = await seen.isOpen
        #expect(open, "流开着等")
        let events = await seen.events
        #expect(events == 1, "只有首条整串")
        // 条目带 omp 自己的记录编号与时间戳（只用于显示）
        #expect(entries.map(\.ts) == ["2026-12-03T13:33:19.455Z", "2026-12-03T13:33:20.781Z", "2026-12-03T13:33:55.590Z", "2026-12-03T13:33:55.902Z"])
      }
    }
  }

  /// 坏行跳过不报错（omp 正在写的半行、不是对象的行、认不出的记录）：其余照常。
  @Test func brokenLinesAreSkipped() async throws {
    let file = try sessionFile(
      Array(OmpFixture.firstSteps) + ["not json at all", "[1,2,3]", #"{"type":"message","id":"half","parentId":"f1162064","timestamp":"2026-12-03T13:35:00.000Z","message":{"role":"us"#])
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        #expect(outlines(entries) == firstStepsOutline, "\(outlines(entries))")
      }
    }
  }

  /// 整串按 limit 取最后几条；加载更早从这份内存里的整串取——文件删了也照翻得到；翻到头 more 为假。
  @Test func earlierPagesComeFromTheInMemoryList() async throws {
    let file = try sessionFile(OmpFixture.review)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2", limit: 3)
        let first = await seen.list?.entries ?? []
        #expect(first.map(\.id) == ["98ccbd89", "677cb195", "5aef9042"], "最后 3 条")
        let more = await seen.more
        #expect(more == true)

        try FileManager.default.removeItem(atPath: file)

        let second = try await page(chat, "t2", before: "98ccbd89", limit: 2)
        #expect(second.entries.map(\.id) == ["c83f6575", "d178a3ce"], "再往前 2 条")
        #expect(second.more)
        let third = try await page(chat, "t2", before: "c83f6575", limit: 5)
        #expect(third.entries.map(\.id) == ["c2ee1a9b", "7173fcd2"], "翻到头")
        #expect(third.more == false)
      }
    }
  }

  /// 会话文件还没写出来（omp 刚起、落盘前报的是「已分配但不存在」的路径）：按空会话打开，适配器状态「正常」。
  @Test func aSessionThatIsNotWrittenYetOpensEmpty() async throws {
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent("omp-history-not-yet-\(UUID().uuidString)/s.jsonl").path
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let count = await seen.entryCount
        #expect(count == 0)
        let state = await seen.adapterState
        #expect(state == .ok)
      }
    }
  }

  /// 会话文件打不开或读不下去：按读会话失败回（`read_transcript_failed`），不给半截整串。
  @Test func anUnreadableSessionFileFailsTheOpen() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("omp-history-dir-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    written.append(dir)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: dir.path))
        let seen = Seen()
        base.open(world, chat, "t2", into: seen)
        let ended = await base.ended(seen) ?? ""
        #expect(ended.hasPrefix("error unavailable read_transcript_failed:"), "\(ended)")
        let count = await seen.entryCount
        #expect(count == -1, "没有整串")
      }
    }
  }

  // MARK: - 当前分支

  /// `/clear` 之后 omp 只显示边界之后的对话（`reset_boundary`）：之前的技能调用与工具调用不出。
  @Test func aClearedSessionShowsOnlyWhatCameAfterTheBoundary() async throws {
    let file = try sessionFile(OmpFixture.cleared)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        #expect(outlines(entries) == ["user 00000007 验证了, 没问题", "ai 00000008 think|text(pid 22)"], "\(outlines(entries))")
      }
    }
  }

  /// 回退过的会话跟着叶子走（omp 的读法：叶子取最后一条记录带的 activeLeafId，往上走到根）：被放弃的那一支与旁支的用量记录不出；
  /// 被打断的一轮留着已说出的正文，后面一行「已打断」。
  @Test func aBranchedSessionFollowsTheLeaf() async throws {
    let file = try sessionFile(OmpFixture.branched)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        #expect(outlines(entries) == branchedOutline, "\(outlines(entries))")
      }
    }
  }

  let branchedOutline = [
    "user 00000003 /skill:implement",
    "ai 00000004 read(ok)|bash(ok)",
    "user 00000007 本次都做了什么?",
    "ai 00000008 think|text(**一句话*)",
    "notice 00000008#end interrupted",
    "user 0000000c 下一步做什么?",
    "ai 0000000d think|text(pid 22)",
  ]

  /// 末尾那条旁支记录带的叶子在文件里找不到了（回滚、改写之后）：omp 退到最后一条「自己选中自己」的记录，这里一样；
  /// 叶子被显式清空（null）就是没有对话。
  @Test func aMissingCapturedLeafFallsBackAndAClearedLeafShowsNothing() async throws {
    let marker = try #require(OmpFixture.branched.last)
    let captured = #""activeLeafId":"0000000d""#
    #expect(marker.contains(captured), "夹具末尾是带着叶子的旁支记录：\(marker.prefix(80))")
    let body = Array(OmpFixture.branched.dropLast())
    let missing = try sessionFile(body + [marker.replacingOccurrences(of: captured, with: #""activeLeafId":"ffffffff""#)])
    let cleared = try sessionFile(body + [marker.replacingOccurrences(of: captured, with: #""activeLeafId":null"#)])
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: missing))
        let fallenBack = await base.openAndGet(world, chat, "t2")
        let entries = await fallenBack.list?.entries ?? []
        #expect(outlines(entries) == branchedOutline, "\(outlines(entries))")
        _ = await base.posted(world, hello(sid: "s-b", file: cleared, term: "t3"))
        let empty = await base.openAndGet(world, chat, "t3")
        let count = await empty.entryCount
        #expect(count == 0, "叶子被清空 = 没有对话")
        let state = await empty.adapterState
        #expect(state == .ok)
      }
    }
  }

  /// 真实会话（两段拼成、中途压缩）：开头是技能调用与第一批工具调用，压缩处一行「已压缩上下文」，压缩前的历史照在
  /// （手机能往上翻；终端里是折叠的）。
  @Test func aRealCompactedSessionOpensWithTheCompactionNotice() async throws {
    let file = try sessionFile(OmpFixture.compacted)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        let shown = outlines(entries)
        #expect(shown.first == "user 8135ce8d /skill:implement")
        #expect(shown[1] == "ai 7b7f5183 read(ok)|bash(ok)", "\(shown[1])")
        #expect(shown.filter { $0.hasPrefix("user ") } == [
          "user 8135ce8d /skill:implement", "user cd80a74c 本次都做了什么?", "user a7735420 没用的都删除",
        ], "\(shown.filter { $0.hasPrefix("user ") })")
        #expect(shown.filter { $0.contains("notice") } == ["notice fcc1a15b compacted"])
        #expect(entries.count == 20, "工具结果回填进卡、不另出条目：\(shown.count) 条")
      }
    }
  }

  /// 真实会话里的文件改动（连续的一段，原样）：edit / write 的调用各出一张卡，摘要取模型写的意图，结果回填进卡，
  /// 失败的那次 edit 标成出错；结果不在这一段里的调用是没有结果的卡。
  @Test func aRealSessionWithFileChangesShowsEditAndWriteCards() async throws {
    let file = try sessionFile(OmpFixture.fileChanges)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        let shown = outlines(entries)
        #expect(
          shown.map { String($0.prefix(11)) } == ["ai 23a0d45f", "ai 6327aa6a", "ai 6a1c1210"],
          "\(shown.map { String($0.prefix(11)) })")
        let tools = toolCalls(entries)
        #expect(tools.map(\.name) == ["edit", "edit", "edit", "edit", "edit", "edit", "edit", "edit", "edit", "write", "bash", "todo", "bash"])
        #expect(
          tools.map(\.summary).prefix(4)
            == ["Adding tool detail models", "Adding tool detail proto mapping", "Adding tool detail client call", "Adding view model tool detail loader"],
          "摘要取模型写的意图：\(tools.map(\.summary))")
        let failed = tools.filter { $0.hasResult && !$0.result.ok }.map(\.toolUseID)
        #expect(failed == ["call_ae864484793e41159b05fe46"], "失败的那次 edit 标成出错：\(failed)")
        let filled = tools.filter(\.hasResult).count
        #expect(filled == 11, "前两轮的 11 次调用结果都回填了，末一轮的两次结果不在这一段里")
      }
    }
  }

  // MARK: - 换会话

  /// 读历史读到一半终端换了会话（/new、/resume、fork）：开着的这条流以「会话换了」结束（手机重开拿新会话的历史），
  /// 不把旧会话的整串留成现行的。
  final class ReadGate: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    /// 有几条流正卡在读上。
    var waiting: Int {
      lock.lock()
      defer { lock.unlock() }
      return waiters.count
    }

    func wait() async {
      await withCheckedContinuation { continuation in
        lock.lock()
        if opened {
          lock.unlock()
          continuation.resume()
        } else {
          waiters.append(continuation)
          lock.unlock()
        }
      }
    }

    func open() {
      lock.lock()
      let all = waiters
      waiters = []
      opened = true
      lock.unlock()
      all.forEach { $0.resume() }
    }
  }

  @Test func switchingSessionsWhileTheHistoryIsReadEndsTheStreamAsSwitched() async throws {
    let file = try sessionFile(OmpFixture.firstSteps)
    let gate = ReadGate()
    try await base.withWorld(makeOmp: { hc, log in
      OmpAdapter(hc: hc, log: log, read: { path in
        await gate.wait()
        return try readOmpProjectionRead(path: path)
      })
    }) { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let seen = Seen()
        base.open(world, chat, "t2", into: seen)
        // 这条流先登记、卡在读文件上；此时终端换了会话
        #expect(await awaitUntil { gate.waiting == 1 }, "这条流该卡在读上")
        _ = await base.posted(world, hello(sid: "s-b", file: file, why: "switch"))
        gate.open()
        let ended = await base.ended(seen) ?? ""
        #expect(ended == "error unavailable session_switched: t2", "\(ended)")
        let state = await seen.adapterState
        #expect(state == .ok, "旧会话的整串照发过（状态正常），紧接着流以会话换了结束")
        // 重开拿到新会话（这里两份是同一个文件，所以内容相同）
        let reopened = await base.openAndGet(world, chat, "t2")
        let count = await reopened.entryCount
        #expect(count == 4)
      }
    }
  }

  /// 换会话之前拿到的编号（旧会话的游标）翻页：按游标失效回（`cursor_expired`），手机重开 = 重发整串。
  @Test func anOldCursorAfterASessionSwitchIsExpired() async throws {
    let fileA = try sessionFile(OmpFixture.review)
    let fileB = try sessionFile(OmpFixture.firstSteps)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        _ = await base.posted(world, hello(sid: "s-a", file: fileA))
        let old = await base.openAndGet(world, chat, "t2")
        let oldFirst = await old.list?.entries.first?.id ?? ""
        #expect(oldFirst == "c2ee1a9b", "整份")
        _ = await base.posted(world, hello(sid: "s-b", file: fileB, why: "switch"))
        _ = await base.ended(old)
        _ = await base.openAndGet(world, chat, "t2")
        await dispatch.expectCode(.failedPrecondition, "旧会话的游标", messagePrefix: "cursor_expired") {
          _ = try await page(chat, "t2", before: oldFirst, limit: 5)
        }
      }
    }
  }

  // MARK: - 卡片

  /// Agent 卡片：对上号之后「有可打开的会话记录」为真，没报到时为假。
  @Test func theAgentCardSaysThereIsATranscriptOnceCheckedIn() async throws {
    let file = try sessionFile(OmpFixture.firstSteps)
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, watch in
        let before = dispatch.agent(try await dispatch.firstSnapshot(watch), "t2")?.withTranscript
        #expect(before == false)
        _ = await base.posted(world, hello(sid: "s-a", file: file))
        let after = dispatch.agent(try await dispatch.firstSnapshot(watch), "t2")?.withTranscript
        #expect(after == true)
      }
    }
  }
}
