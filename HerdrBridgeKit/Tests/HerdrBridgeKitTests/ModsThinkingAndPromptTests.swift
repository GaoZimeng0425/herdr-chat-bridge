import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 05 主缝：思考过程逐段出现、你发的消息（手机上发的、Mac 上敲的）立刻出现、落盘后换成正式的。
/// 夹具与断言形状沿用 `ModsLiveChannelTests`（喂一条上报，看客户端那条流收到什么）。
extension ModsLiveChannelTests {

  // MARK: - 思考

  /// 思考片段 → 思考块逐段变长；思考行落盘只收思考块（正文还在往外流），正文行落盘再收正文块——
  /// 一条正式消息先后取代了思考块与正文块。
  @Test func thinkingStreamsThenOneMessageReplacesThinkingAndText() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.delta("先想", block: 0, kind: .thinking), w.delta("一想", block: 0, kind: .thinking),
        w.row("a1", [w.thinking("先想一想")]),
        w.delta("答案", block: 1), w.delta("是 372", block: 1),
        w.row("a2", [w.text("答案是 372")]),
        w.turnDone(),
      ])
      expectEqual(trace(await stream.events(10)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,thinking)", "delta(b1,先想)", "delta(b1,一想)",
        "commit(append a1 [先想一想], drop=[b1])",
        "started(b2,text)", "delta(b2,答案)", "delta(b2,是 372)",
        "commit(update a1 [先想一想|答案是 372], drop=[b2])",
        "turn_done",
      ])
      stream.close()
    }
  }

  /// 说到一半打开：已经出来的思考与正文都在重放里（各自 started + 全文）。
  @Test func openingMidTurnReplaysThinkingAndText() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([
        w.hello(), w.delta("想", block: 0, kind: .thinking), w.delta("好了", block: 0, kind: .thinking),
        w.delta("你", block: 1), w.delta("好", block: 1),
      ])
      let stream = w.open()
      expectEqual(trace(await stream.events(5)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,thinking)", "delta(b1,想好了)", "started(b2,text)", "delta(b2,你好)",
      ])
      stream.close()
    }
  }

  /// 本机 Opus 5.5 / Sonnet 5.5 的思考片段正文是空的（05 实测）：块照开（手机显示「思考中」），不发空的追加；
  /// 空的思考行落盘出不了消息，但思考已经结束——撤掉思考块。
  @Test func emptyThinkingOpensABlockAndItsLandingDropsIt() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.delta("", block: 0, kind: .thinking), w.delta("", block: 0, kind: .thinking),
        w.row("a1", [w.thinking("")]),
        w.delta("好", block: 1), w.row("a2", [w.text("好")]),
      ])
      expectEqual(trace(await stream.events(6)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,thinking)", "drop([b1])",
        "started(b2,text)", "delta(b2,好)",
        "commit(append a1 [好], drop=[b2])",
      ])
      stream.close()
    }
  }

  /// 思考内容沿用历史的显示长度上限（2000 字 + …）：流上发出的累计不超过它，重放也一样。
  @Test func thinkingIsCappedLikeHistory() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let head = String(repeating: "想", count: 1_990)
      await w.ingest([
        w.delta(head, block: 0, kind: .thinking),
        w.delta(String(repeating: "多", count: 20), block: 0, kind: .thinking),
        w.delta("再多", block: 0, kind: .thinking),
      ])
      let capped = head + String(repeating: "多", count: 10) + "…"
      let events = await stream.events(4)
      var streamed = ""
      for event in events.dropFirst() {
        if case .live(let live) = event.kind, case .delta(let d) = live.kind { streamed += d.text }
      }
      expectEqual(streamed, capped)
      try? await Task.sleep(for: .milliseconds(200))
      expectEqual(await stream.box.count, 4)
      let reopened = w.open()
      let replay = await reopened.events(3)
      guard replay.count >= 3, case .live(let live) = replay[2].kind, case .delta(let d) = live.kind else {
        Issue.record("重放第三条应为 delta：\(trace(replay))")
        return
      }
      expectEqual(d.text, capped)
      stream.close()
      reopened.close()
    }
  }

  // MARK: - 你发的消息

  /// 用户输入（Mods 的 prompt.submit）→ 用户输入块立刻出现；那一行用户记录落盘 → 换成正式的用户消息。
  /// 落盘的 content 是「请求携带的形态」（块数组），文件里是字符串——两种形态归一成同一条消息。
  @Test func promptShowsAtOnceThenItsRecordReplacesIt() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.prompt("p1", "帮我看看这个")])
      expectEqual(trace(await stream.events(3)), [
        "snapshot(mods, ids=[u0001])", "started(b1,user_input)", "delta(b1,帮我看看这个)",
      ])
      await w.ingest([w.userRow("u-live", prompt: "p1", .array([w.text("帮我看看这个")]))])
      let events = await stream.events(4)
      expectEqual(trace(events).last, "commit(append u-live [帮我看看这个], drop=[b1])")
      if events.count >= 4, case .live(let live) = events[3].kind, case .commit(let c) = live.kind {
        expectEqual(commitParts(c).message.role, .user)
      }
      // 文件写出来之后重开：快照里是同一个编号，不重放、不重复
      try w.appendFile([base.userMsg("帮我看看这个", "-live")])  // userMsg 的编号带 u 前缀
      let reopened = w.open()
      expectEqual(trace(await reopened.events(1)), ["snapshot(mods, ids=[u0001,u-live])"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await reopened.box.count, 1)
      stream.close()
      reopened.close()
    }
  }

  /// 输入里的系统标签与历史同一口径剥掉；剥完是空的、或是后台任务通知，就不出用户输入块。
  @Test func promptTextFollowsTheHistoryRules() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.prompt("p1", "<system-reminder>别管</system-reminder>  \n"),
        w.prompt("p2", "[SYSTEM NOTIFICATION - NOT USER INPUT]\n<task-notification>任务完成</task-notification>"),
        w.prompt("p3", "看这里<system-reminder>注入</system-reminder>"),
      ])
      expectEqual(trace(await stream.events(3)), [
        "snapshot(mods, ids=[u0001])", "started(b1,user_input)", "delta(b1,看这里)",
      ])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 3)
      stream.close()
    }
  }

  /// 说到一半时又发一句（排队）：它要等这一轮结束才落盘（05 实测）。一轮结束时 Mods 说还在等的用户输入块留着，
  /// 没说在等的照样撤；回复的半截留到下一轮开始（07 票）。之后排队那句落盘（下一轮开始）：先撤半截，再换成正式消息。
  @Test func queuedPromptSurvivesTheTurnEnd() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.prompt("p0", "被吞掉的一句"),
        w.delta("一", block: 1), w.prompt("p1", "排队的第二句"),
        w.turnDone(waiting: ["p1"]),
      ])
      expectEqual(trace(await stream.events(9)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,user_input)", "delta(b1,被吞掉的一句)",
        "started(b2,text)", "delta(b2,一)",
        "started(b3,user_input)", "delta(b3,排队的第二句)",
        "drop([b1])", "turn_done",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 2)
      await w.ingest([w.userRow("u-q", prompt: "p1", .array([w.text("排队的第二句")]))])
      expectEqual(Array(trace(await stream.events(11)).suffix(2)), [
        "drop([b2])", "commit(append u-q [排队的第二句], drop=[b3])",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 0)
      stream.close()
    }
  }

  /// 排队的几句被合成一行落盘（没实测到，Mods 照原文配上了几句）：一条正式消息一次撤掉这几块。
  @Test func oneUserRecordCanReplaceSeveralPrompts() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.prompt("p1", "甲"), w.prompt("p2", "乙"),
        w.userRow("u-ab", prompts: ["p1", "p2"], .array([w.text("甲\n乙")])),
      ])
      expectEqual(trace(await stream.events(6)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,user_input)", "delta(b1,甲)", "started(b2,user_input)", "delta(b2,乙)",
        "commit(append u-ab [甲\n乙], drop=[b1,b2])",
      ])
      stream.close()
    }
  }

  /// 落盘的用户记录显示不出来（比如带图片：文件里不是字符串，历史也不显示它）：没有正式消息可换，用户输入块照样撤掉。
  @Test func undisplayableUserRecordStillDropsItsBlock() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([
        w.prompt("p1", "看图"),
        w.userRow("u-img", prompt: "p1", .array([w.text("看图"), ["type": "image", "source": ["type": "base64"]]])),
      ])
      expectEqual(trace(await stream.events(4)), [
        "snapshot(mods, ids=[u0001])", "started(b1,user_input)", "delta(b1,看图)", "drop([b1])",
      ])
      stream.close()
    }
  }

  /// bridge 重启后 Mods 重新报到：hello 带着还在等的用户输入，对齐后照常重放、照常被落盘取代；心跳带同一份不闪。
  @Test func helloCarriesWaitingPrompts() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let carried = [w.promptBlock("p1", "还在等的一句"), w.liveBlock("想", block: 0, kind: .thinking)]
      await w.ingest([w.hello(blocks: carried)])
      let stream = w.open()
      expectEqual(trace(await stream.events(5)), [
        "snapshot(mods, ids=[u0001])",
        "started(b1,user_input)", "delta(b1,还在等的一句)", "started(b2,thinking)", "delta(b2,想)",
      ])
      await w.ingest([w.hello(blocks: carried), w.userRow("u1", prompt: "p1", .string("还在等的一句"))])
      expectEqual(Array(trace(await stream.events(6)).dropFirst(5)), [
        "commit(append u1 [还在等的一句], drop=[b1])",
      ])
      stream.close()
    }
  }
}

extension ModsLiveChannelTests {

  /// Mods 补报 hello 时，它带的块里已经有这句话，紧跟着的 prompt 上报又报一次同一个编号：只出一块。
  @Test func promptAlreadyCarriedByHelloIsNotShownTwice() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.hello(blocks: [w.promptBlock("p1", "就这一句")]), w.prompt("p1", "就这一句")])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(trace(await stream.box.all()), [
        "snapshot(no-mods, ids=[u0001])", "mods_state(true)", "started(b1,user_input)", "delta(b1,就这一句)",
      ])
      stream.close()
    }
  }

  /// 打开时思考块还是空的（本机常态）：重放只有 started，不带空追加。
  @Test func emptyThinkingIsReplayedWithoutAnEmptyDelta() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello(), w.delta("", block: 0, kind: .thinking)])
      let stream = w.open()
      _ = await stream.events(2)
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(trace(await stream.box.all()), ["snapshot(mods, ids=[u0001])", "started(b1,thinking)"])
      stream.close()
    }
  }

  /// hello 带来的块与 prompt 上报同一口径：后台任务通知、剥完只剩空白的都不出块。
  @Test func helloCarriedPromptsFollowTheHistoryRules() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      await w.ingest([w.hello(blocks: [
        w.promptBlock("p1", "[SYSTEM NOTIFICATION]\n<task-notification>完成</task-notification>"),
        w.promptBlock("p2", "<system-reminder>x</system-reminder> \n"),
        w.promptBlock("p3", "留下"),
      ])])
      let stream = w.open()
      _ = await stream.events(4)
      try? await Task.sleep(for: .milliseconds(300))
      // 只挂着等落盘的话、没有回复的块：重放末尾补 turn_done（07 票，光标不亮）
      expectEqual(trace(await stream.box.all()), [
        "snapshot(mods, ids=[u0001])", "started(b1,user_input)", "delta(b1,留下)", "turn_done",
      ])
      stream.close()
    }
  }

  /// 心跳 hello 带的是原文（含系统标签），bridge 存的是剥过的：按同一口径比，心跳不让这句话闪一下。
  @Test func heartbeatWithTaggedPromptDoesNotFlicker() async throws {
    try await withWorld(lines: [base.userMsg("第1句", "0001")]) { w in
      let carried = [w.promptBlock("p1", "看这里<system-reminder>注入</system-reminder>")]
      await w.ingest([w.hello(blocks: carried)])
      let stream = w.open()
      _ = await stream.events(4)
      await w.ingest([w.hello(blocks: carried)])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(trace(await stream.box.all()), [
        "snapshot(mods, ids=[u0001])", "started(b1,user_input)", "delta(b1,看这里)", "turn_done",
      ])
      stream.close()
    }
  }
}

extension ModsLiveChannelTests.World {

  /// Mods 报来的一句用户输入（prompt.submit 的原文）；id 由 Mods 定、在这条会话里唯一。
  func prompt(_ id: String, _ text: String, term: String? = "t1") -> ModsReport {
    report([
      "v": 1, "ev": "prompt", "sid": .string(sessionId), "term": str(term), "agentId": .null, "t": 1,
      "prompt": .string(id), "text": .string(text),
    ])
  }

  /// 一行用户记录存进去之前（prompt 门）：prompts = Mods 配好的那几句输入；content 原样（块数组或字符串）。
  func userRow(_ uuid: String, prompt: String, _ content: HcJSON, term: String? = "t1") -> ModsReport {
    userRow(uuid, prompts: [prompt], content, term: term)
  }

  func userRow(_ uuid: String, prompts: [String], _ content: HcJSON, term: String? = "t1") -> ModsReport {
    var fields: [String: HcJSON] = [
      "v": 1, "ev": "append", "sid": .string(sessionId), "term": str(term), "agentId": .null, "t": 1,
      "uuid": .string(uuid),
      "message": ["type": "user", "role": "user", "content": content],
    ]
    fields["prompts"] = .array(prompts.map { .string($0) })
    return report(.object(fields))
  }

  /// hello 里一句还在等落盘的用户输入。
  func promptBlock(_ id: String, _ text: String) -> HcJSON {
    ["kind": "user_input", "prompt": .string(id), "text": .string(text)]
  }

  /// 一轮结束；waiting = Mods 手上还在等落盘的用户输入（排队的那几句）。
  func turnDone(waiting: [String], term: String? = "t1") -> ModsReport {
    report([
      "v": 1, "ev": "turn_done", "sid": .string(sessionId), "term": str(term), "agentId": .null, "t": 1,
      "aborted": false, "prompts": .array(waiting.map { .string($0) }),
    ])
  }
}
