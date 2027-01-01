import Foundation
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 11 主缝：fake hc + opencode 适配器（插件报过到的 opencode 终端）+ opencode 本机服务的桩（回放真实会话的录制）
/// + 真上报入口 + 真实 gRPC 客户端。输入 = 插件的报到与桩上的会话；输出 = OpenProjected 的首条整串、HistoryProjected 的几页、
/// 这条流怎么结束、日志。
@Suite
final class OpencodeHistoryLoopbackTests {

  let base = OpencodeProbeLoopbackTests()
  typealias Chat = OpencodeProbeLoopbackTests.Chat

  /// 一条的可读轮廓：`user 编号 正文` / `ai 编号 块|块` / `notice 编号 种类`；编号取前 12 个字，正文只取开头 6 个字，
  /// 思考只记有，工具记名字与结果。
  static func outline(_ entry: Bridge_V1_ProjectedEntry) -> String {
    let id = String(entry.id.prefix(12))
    switch entry.kind {
    case .user(let user): return "user \(id) \(user.text.prefix(6))"
    case .assistant(let ai): return "ai \(id) " + ai.parts.map(outlinePart).joined(separator: "|")
    case .notice(let notice):
      switch notice.kind {
      case .compacted: return "notice \(id) compacted"
      case .interrupted: return "notice \(id) interrupted"
      case .apiError: return "notice \(id) apiError(\(notice.text.prefix(10)))"
      default: return "notice \(id) ?\(notice.kind.rawValue)"
      }
    case .none: return "none \(id)"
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

  /// 对上号的 opencode 会话点开就有历史（真实的一轮）：你说的一句、AI 的三步（思考、正文、工具卡按先后，结果回填进卡）；
  /// 适配器状态「正常」，流开着等。
  @Test func openingACheckedInSessionShowsItsHistory() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_a", messages: OpencodeFixture.messages(OpencodeFixture.firstTurn))
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        #expect(outlines(entries) == [
          "user msg_2538e775 看下当前项目",
          "ai msg_2538e786 think|text(我先看一下项)|read(ok)|shell(ok)|read(ok)",
          "ai msg_2538e8db think|read(ok)|shell(ok)|read(ok)",
          "ai msg_2538ea44 think|text(我看完了。下)",
        ], "\(outlines(entries))")
        // 工具卡的摘要：读文件取文件名、跑命令取命令
        let summaries = toolCalls(entries).map(\.summary)
        #expect(summaries.prefix(3) == ["HANDOFF.md", "git status --short && git branch --show-current && git log -5 --oneline", "."], "\(summaries)")
        #expect(summaries.last == "docs", "末一步读的是 docs：\(summaries)")
        let state = await seen.adapterState
        #expect(state == .ok)
        let more = await seen.more
        #expect(more == false)
        let events = await seen.events
        #expect(events == 1, "只有首条整串")
        let ts = entries.first?.ts ?? ""
        #expect(ts == "2026-12-08T02:49:35.549Z", "\(ts)")
      }
    }
  }

  /// 整串按 limit 取最后几条；加载更早从这份内存里的整串取——服务停了也照翻得到；翻到头 more 为假。
  @Test func earlierPagesComeFromTheInMemoryList() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_big", messages: OpencodeFixture.messages(OpencodeFixture.compacted))
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_big")) == 200)
        let seen = await base.openAndGet(world, chat, "t2", limit: 10)
        let first = await seen.list?.entries ?? []
        #expect(first.count == 10, "\(first.count)")
        let more = await seen.more
        #expect(more == true)
        #expect(outlines(Array(first.suffix(2))) == ["user msg_1b404392 改动不好看,", "notice msg_1b4043a0 apiError(Free usage)"], "\(outlines(first))")

        await world.stub.stop()

        var all = first
        var before = first.first?.id ?? ""
        var reachedEnd = false
        var pages = 0
        while !reachedEnd {
          let earlier = try await page(chat, "t2", before: before, limit: 60)
          all.insert(contentsOf: earlier.entries, at: 0)
          reachedEnd = !earlier.more
          before = earlier.entries.first?.id ?? before
          pages += 1
        }
        #expect(pages == 4, "余下的 231 条：三页满的 + 一页到头：\(pages)")
        #expect(all.count == 241, "\(all.count)")
        let ids = all.map(\.id)
        #expect(ids.count == Set(ids).count, "不重不漏")
        #expect(outlines(Array(all.prefix(1))) == ["user msg_1afbf593 你来接手 C"], "\(outlines(all))")
        #expect(outlines(Array(all.suffix(3))) == [
          "notice msg_1b400a77 apiError(Free usage)", "user msg_1b404392 改动不好看,", "notice msg_1b4043a0 apiError(Free usage)",
        ], "\(outlines(all))")
      }
    }
  }

  // MARK: - 服务里没有的会话、还没有会话号的新会话

  /// 对上的会话在服务里已经没有了（在 opencode 里被删了）：按空会话打开，适配器状态「正常」，记一笔日志。
  @Test func aSessionTheServiceDoesNotHaveOpensEmpty() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_gone")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.entryCount == 0)
        #expect(await seen.adapterState == .ok, "不是用不了：服务在，只是没有这条会话")
        #expect(await seen.isOpen, "流开着等")
      }
      let logged = world.log.lines.contains {
        $0.contains("opencode: 终端 t2 对上的会话 ses_gone 在它的本机服务里已经没有了，按空会话打开")
      }
      #expect(logged, "\(world.log.lines)")
    }
  }

  /// 还没有会话号的新会话（刚 `/new`）：空会话、状态「正常」，不问服务。
  @Test func aNamelessSessionOpensEmptyWithoutAskingTheService() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.entryCount == 0)
        #expect(await seen.adapterState == .ok)
        #expect(await seen.more == false)
        #expect(world.stub.requests.isEmpty, "没问服务")
      }
    }
  }

  // MARK: - 本机服务用不了

  /// 本机服务没登记（共享服务没开、或被关了）：首条整串为空、适配器状态「不可用」——手机据此提示怎么办；流开着等。
  @Test func withoutTheServiceTheListSaysUnavailable() async throws {
    try await base.withWorld { world, _ in
      #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
      try FileManager.default.removeItem(atPath: world.registration)
      try await base.client(world) { chat, _ in
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.entryCount == 0)
        #expect(await seen.adapterState == .unavailable)
        #expect(await seen.more == false)
        #expect(await seen.isOpen, "流开着等：服务回来了自动恢复")
      }
      #expect(world.stub.requests.isEmpty, "没有登记就不知道该连谁：一个请求都没发")
      let logged = world.log.lines.contains {
        $0.contains("opencode: 终端 t2 的历史拿不到：本机服务没有登记（共享服务没开）")
      }
      #expect(logged, "\(world.log.lines)")
    }
  }

  /// 服务回来了：插件的下一次心跳时适配器再试一下（只取会话信息，不拉整串），连得上就以「会话换了」结束那条「不可用」的流——
  /// 手机自动重开，重开是「正常」、有历史。没有定时器：心跳没到之前流不动。连不上的时候不重复记日志。
  @Test func whenTheServiceComesBackTheStreamIsReopenedOnTheNextHeartbeat() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_a", messages: OpencodeFixture.messages(OpencodeFixture.firstTurn))
      #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
      try FileManager.default.removeItem(atPath: world.registration)
      try await base.client(world) { chat, _ in
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.adapterState == .unavailable)

        // 服务还没回来：心跳到了也只是再试一次，流不动、不重复记日志
        #expect(await base.posted(world, base.hello(sid: "ses_a", why: "heartbeat")) == 200)
        #expect(await base.posted(world, base.hello(sid: "ses_a", why: "heartbeat")) == 200)
        #expect(await seen.isOpen)

        // 服务回来了（登记文件又有了），心跳还没到：流不动
        try base.writeRegistration(world)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await seen.isOpen, "没有定时器：要等插件的下一次心跳")

        #expect(await base.posted(world, base.hello(sid: "ses_a", why: "heartbeat")) == 200)
        #expect(await base.ended(seen) == "error unavailable session_switched: t2", "不可用的流以会话换了结束，手机重开")
        let reopened = await base.openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
        #expect(await reopened.entryCount == 4, "重开有历史")
      }
      let noted = world.log.lines.filter { $0.contains("历史拿不到：本机服务没有登记") }.count
      #expect(noted == 1, "连不上的几次只记一笔：\(world.log.lines)")
      let paths = world.stub.requests.map { $0.path }
      #expect(paths.first == "/api/session/ses_a", "心跳时的再试只取会话信息，不拉整串消息：\(paths)")
      let recovered = world.log.lines.contains { $0.contains("opencode: 终端 t2 的本机服务又连上了") }
      #expect(recovered, "\(world.log.lines)")
    }
  }

  /// 服务回来了但卡着不回话：心跳的回包照常立刻给插件（插件等回包只等 2 秒，等不到会当成没送到而重试），再试另起一个去做；
  /// 上一次再试还没回来时心跳又到了，不叠第二个请求。
  @Test func aHungServiceNeitherHoldsTheHeartbeatNorStacksRetries() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_a", messages: OpencodeFixture.messages(OpencodeFixture.firstTurn))
      #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
      try FileManager.default.removeItem(atPath: world.registration)
      try await base.client(world) { chat, _ in
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.adapterState == .unavailable)

        // 服务回来了，但它给第一个请求拖 1.5 秒
        try base.writeRegistration(world)
        world.stub.fail(next: .delay(.milliseconds(1_500)))
        let clock = ContinuousClock()
        for _ in 0..<2 {
          let started = clock.now
          #expect(await base.posted(world, base.hello(sid: "ses_a", why: "heartbeat")) == 200)
          let answered = started.duration(to: clock.now)
          #expect(answered < .seconds(1), "心跳的回包不等再试：\(answered)")
        }
        let asked = world.stub.requests.count
        #expect(asked == 1, "上一次再试还没回来，第二声心跳不叠请求：\(asked)")

        #expect(await base.ended(seen) == "error unavailable session_switched: t2", "再试回来了：流以会话换了结束")
        let reopened = await base.openAndGet(world, chat, "t2")
        #expect(await reopened.adapterState == .ok)
        #expect(await reopened.entryCount == 4)
      }
    }
  }

  /// 口令不对（服务重起后换了口令、登记还是旧的）：同样「不可用」，日志说清是口令不对、且不带口令（对的那个、错的那个都不带）。
  @Test func aWrongPasswordIsUnavailableAndTheLogNeverShowsAPassword() async throws {
    try await base.withWorld { world, _ in
      #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
      try base.writeRegistration(world, password: "stale-password-9c21e7")
      try await base.client(world) { chat, _ in
        let seen = await base.openAndGet(world, chat, "t2")
        #expect(await seen.adapterState == .unavailable)
        try await Task.sleep(for: .milliseconds(300))
        #expect(await seen.isOpen, "流开着等：登记更新后，心跳到了会再试")
      }
      let logged = world.log.lines.contains { $0.contains("历史拿不到：本机服务口令不对") }
      #expect(logged, "\(world.log.lines)")
      let leaked = world.log.lines.contains { $0.contains("stale-password-9c21e7") || $0.contains("stub-password") }
      #expect(!leaked, "日志里不带口令：\(world.log.lines)")
    }
  }

  // MARK: - 读的期间换会话、撤销

  /// 读历史的那一会儿换了会话（在 opencode 里选了另一条）：这条流照样以「会话换了」结束——先登记、后读，读完的旧整串照发一次，
  /// 紧接着就是结束，手机重开拿到新会话的历史。
  @Test func switchingTheSessionWhileTheHistoryIsReadEndsTheStreamAsSwitched() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_a", messages: OpencodeFixture.messages(OpencodeFixture.firstTurn))
      world.stub.serve(session: "ses_b", messages: OpencodeFixture.messages(OpencodeFixture.toolRun))
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
        world.stub.fail(next: .delay(.milliseconds(600)))
        let seen = Seen()
        base.open(world, chat, "t2", into: seen)
        // 这条流先登记、卡在读上：取消息与取会话信息两个请求都到了服务（其中一个被拖住）
        #expect(await awaitUntil { world.stub.requests.count >= 2 }, "\(world.stub.requests.map(\.path))")

        #expect(await base.posted(world, base.hello(sid: "ses_b", why: "switch")) == 200)

        let ended = await base.ended(seen) ?? ""
        #expect(ended == "error unavailable session_switched: t2", "\(ended)")
        let events = await seen.events
        #expect(events == 1, "旧会话的整串照发过一次，紧接着流以会话换了结束")
        let state = await seen.adapterState
        #expect(state == .ok)
        let count = await seen.entryCount
        #expect(count == 4, "发过的是旧会话（真实的一轮）的整串")
        let reopened = await base.openAndGet(world, chat, "t2")
        let entries = await reopened.list?.entries ?? []
        let outlines = outlines(entries)
        #expect(outlines.count == 37, "重开是新会话的历史（42 条消息）：\(outlines.count)")
        #expect(outlines.first == "user msg_240218c5 可以看下现在", "\(outlines.prefix(1))")
      }
    }
  }

  /// 换会话之前拿到的编号（旧会话的游标）来翻页：旧流已经结束，新会话的流上没有这个编号 → 按游标失效回，手机重开。
  @Test func anOldCursorAfterASessionSwitchIsExpired() async throws {
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_a", messages: OpencodeFixture.messages(OpencodeFixture.firstTurn))
      world.stub.serve(session: "ses_b", messages: OpencodeFixture.messages(OpencodeFixture.toolRun))
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
        let old = await base.openAndGet(world, chat, "t2", limit: 2)
        let oldID = await old.list?.entries.first?.id ?? ""
        let oldMore = await old.more
        #expect(oldMore, "旧会话还有更早的")
        let earlier = try await page(chat, "t2", before: oldID, limit: 5)
        #expect(earlier.entries.count == 2, "换会话之前：加载更早拿得到旧会话开头的两条")

        #expect(await base.posted(world, base.hello(sid: "ses_b", why: "switch")) == 200)
        #expect(await base.ended(old) == "error unavailable session_switched: t2")
        _ = await base.openAndGet(world, chat, "t2")

        let dispatch = AdapterDispatchLoopbackTests()
        await dispatch.expectCode(.failedPrecondition, "旧会话的游标", messagePrefix: "cursor_expired") {
          _ = try await page(chat, "t2", before: oldID, limit: 5)
        }
      }
    }
  }

  /// 在 opencode 里撤销过（消息菜单里的 Undo / `/undo`，还没提交）：界面只画撤销点之前的消息，手机也一样。
  @Test func messagesUndoneInOpencodeAreLeftOut() async throws {
    try await base.withWorld { world, _ in
      let messages = OpencodeFixture.messages(OpencodeFixture.firstTurn)
      let boundary = messages[2]["id"]?.string ?? ""
      world.stub.serve(session: "ses_a", messages: messages, info: ["id": "ses_a", "revert": ["messageID": .string(boundary)]])
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        let entries = await seen.list?.entries ?? []
        let outlines = outlines(entries)
        #expect(outlines == [
          "user msg_2538e775 看下当前项目",
          "ai msg_2538e786 think|text(我先看一下项)|read(ok)|shell(ok)|read(ok)",
        ], "撤销点之后的两步不出：\(outlines)")
        #expect(await seen.more == false)
      }
    }
  }

  // MARK: - 长会话

  /// 手搭的长会话：把一份真实录制（249 条）重复几遍、每条换一个唯一的编号（前缀带遍数，先后照旧），工具输出后面补 `toolOutput`
  /// 字节的填充——录制时每个字符串截过 300 字，要补才像真的（本机最大的一份真实会话是 687 条、11.6MB，每条约 17KB）。
  static func longSession(repeats: Int, toolOutput: Int) -> [[String: HcJSON]] {
    let line = "line of tool output that nobody reads on the phone 0123456789 0123456789\n"
    let filler = String(repeating: line, count: toolOutput / line.utf8.count)
    var messages: [[String: HcJSON]] = []
    for copy in 0..<repeats {
      let tag = String(format: "%02d", copy)
      for recorded in OpencodeFixture.messages(OpencodeFixture.compacted) {
        var message = recorded
        if let id = recorded["id"]?.string {
          message["id"] = .string("msg_" + tag + id.dropFirst(4))
        }
        var blocks = message["content"]?.array ?? []
        for index in blocks.indices {
          guard blocks[index]["type"]?.string == "tool", var block = blocks[index].object,
            var state = block["state"]?.object, state["status"]?.string == "completed",
            var output = state["content"]?.array, output.first?["type"]?.string == "text"
          else { continue }
          output[0] = ["type": "text", "text": .string((output[0]["text"]?.string ?? "") + filler)]
          state["content"] = .array(output)
          block["state"] = .object(state)
          blocks[index] = .object(block)
        }
        if !blocks.isEmpty { message["content"] = .array(blocks) }
        messages.append(message)
      }
    }
    return messages
  }

  /// 上千条消息的长会话（1,245 条）：照常分页拉全（13 页 + 一张空页 + 一次会话信息）；首条整串受 bridge 的通用规矩限制只带
  /// 最后 50 条，更早的从内存里的整串翻得到、不问服务，翻到头不重不漏。
  ///
  /// 拉全的耗时记在票面上（agent-adapters 11），这里不掐时间：机器忙的时候计时断言会假红。量那笔数字用的是同一份数据、
  /// 每条补到真实会话的平均大小（`longSession(repeats: 5, toolOutput: 18_432)`，约 26MB）。
  @Test func aSessionWithOverAThousandMessagesOpensAndPagesFromMemory() async throws {
    let messages = Self.longSession(repeats: 5, toolOutput: 2_048)
    try await base.withWorld { world, _ in
      world.stub.serve(session: "ses_long", messages: messages)
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "ses_long")) == 200)
        let seen = await base.openAndGet(world, chat, "t2")
        let count = await seen.entryCount
        #expect(count == 50, "首条整串只带最后 50 条（bridge 的通用规矩）：\(count)")
        let more = await seen.more
        #expect(more)
        let asked = world.stub.requests.count
        #expect(asked == 15, "13 页 + 一张空页 + 一次会话信息：\(asked)")

        var all = await seen.list?.entries ?? []
        var before = all.first?.id ?? ""
        var pages = 0
        var reachedEnd = false
        while !reachedEnd, pages < 20 {
          let earlier = try await page(chat, "t2", before: before, limit: 200)
          all.insert(contentsOf: earlier.entries, at: 0)
          reachedEnd = !earlier.more
          before = earlier.entries.first?.id ?? before
          pages += 1
        }
        #expect(reachedEnd, "翻到头了")
        #expect(all.count == 1_205, "241 条 × 5：\(all.count)")
        let ids = all.map(\.id)
        #expect(ids.count == Set(ids).count, "不重不漏")
        #expect(outlines(Array(all.prefix(1))) == ["user msg_001afbf593 你来接手 C"], "\(outlines(all))")
        #expect(world.stub.requests.count == asked, "加载更早不问服务")
      }
    }
  }

  /// 服务自己出了岔子（5xx，取消息与取会话信息都失败）：不是「不可用」，是读会话失败——手机走现成的失败态。
  /// 取会话信息一个失败不算（只是不按撤销点裁），所以这里让每个请求都失败。
  @Test func aBrokenServiceFailsTheOpen() async throws {
    try await base.withWorld { world, _ in
      #expect(await base.posted(world, base.hello(sid: "ses_a")) == 200)
      world.stub.fail(fromNowOn: .status(500))
      try await base.client(world) { chat, _ in
        let seen = Seen()
        base.open(world, chat, "t2", into: seen)
        let ended = await base.ended(seen) ?? ""
        #expect(ended.hasPrefix("error unavailable read_transcript_failed:"), "\(ended)")
        let count = await seen.entryCount
        #expect(count == -1, "不给半截整串")
      }
    }
  }
}
