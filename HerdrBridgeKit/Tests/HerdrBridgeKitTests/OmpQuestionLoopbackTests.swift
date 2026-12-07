import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 09 主缝：omp 的提问 → 手机的提问卡 → 按键一步一步发进 omp 的原生框 → omp 收到的答案与手机上选的核对。
/// 沿用 05 的回环（fake hc + omp 适配器 + 真上报入口 + 真实 gRPC 客户端）。输入 = 探头的实时上报（`question` / `question_end`
/// 条目，与真探头同一条路、同一个线上格式）、hc 的状态帧、手机的 `AnswerPrompt`；输出 = 开着的 OpenProjected 流上的确认卡事件、
/// `AnswerPrompt` 的回执、fake hc 收到的每一批键。
@Suite
struct OmpQuestionLoopbackTests {

  let base = OmpProbeLoopbackTests()
  typealias Chat = OmpProbeLoopbackTests.Chat
  typealias World = OmpProbeLoopbackTests.World
  typealias Forms = OmpQuestionFormTests.Forms
  typealias Stream = OmpApprovalLoopbackTests.Stream

  /// omp 给一次 ask 调用的号（真 omp 的假模型给的形状）。
  let askId = "toolu_ask_1"
  /// 探头见到提问开始、结束的时刻（毫秒）；卡上的时刻取前者。
  let askedAt: Int64 = 1_764_498_400_000

  // MARK: - 夹具

  /// 这一组用的 omp 适配器：读会话文件读成空的；等 omp 收下确认、等 hc 状态稳下来这两段时限调短（缺省 3 秒 / 500 毫秒）。
  func quickOmp(_ hc: HcClient, _ log: @escaping @Sendable (String) -> Void) -> OmpAdapter {
    OmpAdapter(
      hc: hc, log: log, read: { _ in TranscriptProjection() }, confirmWait: .milliseconds(400),
      settleWait: .milliseconds(150))
  }

  /// omp 终端 t2，hc 报它正等着人：`state` + `kind`（permission = 审批、question = 提问）+ `msg`（等的是什么的提示文字）。
  func waitingTerm(kind: String?, msg: String?, state: String = "blocked") -> HcJSON {
    var term = base.ompTerm("t2", pid: base.ompPid).object!
    var status: [String: HcJSON] = ["app": .string("omp"), "state": .string(state)]
    if let kind { status["kind"] = .string(kind) }
    if let msg { status["msg"] = .string(msg) }
    term["status"] = .object(status)
    return .object(term)
  }

  /// 状态帧：t2 的状态换成这个。
  func status(_ seq: Int, _ state: String, kind: String? = nil, msg: String? = nil) -> HcJSON {
    var status: [String: HcJSON] = ["app": .string("omp"), "state": .string(state)]
    if let kind { status["kind"] = .string(kind) }
    if let msg { status["msg"] = .string(msg) }
    return base.frame(seq, "t2", "status", ["status": .object(status)])
  }

  /// 探头的一条实时上报（线上格式见 `OmpLiveReport` 的头注释）。
  func live(_ items: [HcJSON]) -> HcJSON {
    .object([
      "v": .number(1), "agent": .string("omp"), "ev": .string("live"),
      "term": .string("t2"), "pid": .number(Double(base.ompPid)), "sid": .string("s-a"), "items": .array(items),
    ])
  }

  /// 探头报的：omp 开始问这道题（`question` 条目；`t` 是探头见到它开始的时刻）。
  func question(
    _ seq: Int, id: String? = nil, html: String = Forms.radio, big: Bool = false
  ) -> HcJSON {
    var item: [String: HcJSON] = [
      "seq": .number(Double(seq)), "ev": .string("question"), "id": .string(id ?? askId),
      "args": big ? .null : .object(["html": .string(html)]), "t": .number(Double(askedAt)),
    ]
    if big { item["big"] = .bool(true) }
    return .object(item)
  }

  /// 探头报的：这道题在 omp 那头结束了。`answers` = omp 这次收到的答案（控件名 → 答案）；`cancelled` = 在 Mac 上按 Esc 取消了。
  func questionEnd(
    _ seq: Int, id: String? = nil, cancelled: Bool = false, answers: [(String, String)] = [("color", "Green")]
  ) -> HcJSON {
    .object([
      "seq": .number(Double(seq)), "ev": .string("question_end"), "id": .string(id ?? askId),
      "cancelled": .bool(cancelled),
      "answers": .array(answers.map { .object(["name": .string($0.0), "answer": .string($0.1)]) }),
    ])
  }

  /// 一条流上的事件的可读形状：提问卡写成 `prompt(toolu_ask_1 question｜Which color?｜Red / Green / Blue｜说明)` 或
  /// `prompt(toolu_ask_1 mac-only｜原文)`，结束事件带着完整的调用号（omp 给提问的号短，08 那套只留前 8 位）。
  static func shape(_ event: Bridge_V1_ProjectedEvent) -> String {
    switch event.kind {
    case .prompt(let prompt):
      guard case .question(let card)? = prompt.content else { return OmpApprovalLoopbackTests.shape(event) }
      guard let first = card.questions.first else {
        let raw = card.macOnly.replacingOccurrences(of: "\n", with: " ⏎ ")
        return "prompt(\(prompt.requestID) mac-only｜\(raw))"
      }
      let options = first.options.map(\.label).joined(separator: " / ")
      let kind = first.options.isEmpty ? "填空" : (first.multiSelect ? "多选 " : "") + options
      return "prompt(\(prompt.requestID) question｜\(first.question)｜\(kind)｜\(first.context))"
    case .resolved(let resolved):
      return "resolved(\(resolved.requestID) \(resolved.outcome))"
    default:
      return OmpApprovalLoopbackTests.shape(event)
    }
  }

  func open(_ world: World, _ chat: Chat) -> Stream {
    OmpApprovalLoopbackTests().open(world, chat, shape: Self.shape)
  }

  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", sourceLine: Int = #line) {
    #expect(
      actual == expected, "\(message)实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  /// 手机答这道题（照手机的路子走 AnswerPrompt），在后台发。`value`：nil = 成功，否则是错误。
  func answering(
    _ chat: Chat, id: String? = nil, labels: [String] = [], text: String = ""
  ) -> Task<String?, Never> {
    let options = base.options
    let id = id ?? askId
    return Task {
      do {
        _ = try await chat.answerPrompt(
          .with {
            $0.terminal = "t2"
            $0.requestID = id
            $0.question = .with {
              $0.responses = [.with {
                $0.index = 0
                $0.labels = labels
                $0.text = text
              }]
            }
          }, options: options)
        return nil
      } catch let rpc as RPCError {
        return "error \(rpc.code) \(rpc.message)"
      } catch {
        return "error \(error)"
      }
    }
  }

  /// 等到 bridge 已经把这批复键之后的最后一步都发出去（`keys` 是整串按键）。
  func waitKeys(_ world: World, _ keys: [String]) async -> Bool {
    await awaitUntil { world.keyBatches().flatMap { $0 }.count >= keys.count }
  }

  // MARK: - 卡片出现与手机的作答

  /// 真 omp 上按过的五种形态：手机上选了什么，fake hc 就收到哪几批键（最后一批是提交的回车）；omp 报回它收到的答案、与手机上选的
  /// 一样 → 回执是成功、卡以「已作答」撤掉。卡上是这道题的问题、选项与表单里的说明；时刻是探头见到它开始的的那一刻。
  struct Shape: CustomTestStringConvertible {
    let name: String
    let html: String
    /// omp 开着这道题的原生框时报给 hc 的提示文字。
    let msg: String
    var labels: [String] = []
    var text: String = ""
    /// 卡上的形状（问题｜选项｜说明）。
    let card: String
    /// 发给 omp 的整串按键。
    let keys: [String]
    /// omp 收到的答案文字（选项的文字、`Other: <文字>`，或者填的文字）。
    let received: String

    var testDescription: String { name }
  }

  /// 单选那张表单的原文（照表单的先后：说明在前）；「去 Mac」的卡上显示的就是它。
  static let radioRaw = "Pick a color for the button. ⏎ Which color? ⏎ ○ Red ⏎ ○ Green ⏎ ○ Blue"

  static let shapes: [Shape] = [
    Shape(
      name: "单选，第二项预选，选第三项", html: Forms.radio(preselect: "green"), msg: "Which color?", labels: ["Blue"],
      card: "Which color?｜Red / Green / Blue｜Pick a color for the button.", keys: ["down", "enter"], received: "Blue"),
    Shape(
      name: "多选，第一项预选，改成后两项", html: Forms.multi(preselect: "apple"), msg: "Which fruits?",
      labels: ["Banana", "Cherry"], card: "Which fruits?｜多选 Apple / Banana / Cherry｜",
      keys: ["space", "down", "space", "down", "space", "tab", "enter"], received: "Banana, Cherry"),
    Shape(
      name: "下拉，选第三项", html: Forms.select, msg: "Size:", labels: ["Large"], card: "Size:｜Small / Medium / Large｜",
      keys: ["right", "right", "enter"], received: "Large"),
    Shape(
      name: "填空", html: Forms.text, msg: "City:", text: "Oslo", card: "City:｜填空｜",
      keys: ["shift+o", "s", "l", "o", "enter"], received: "Oslo"),
    Shape(
      name: "单选的 Other 行（最后一行，算进位次）", html: Forms.radio, msg: "Which color?", text: "a b",
      card: "Which color?｜Red / Green / Blue｜Pick a color for the button.",
      keys: ["down", "down", "down", "a", "space", "b", "enter"], received: "Other: a b"),
  ]

  @Test(arguments: shapes) func thePhonesAnswerIsTypedIntoOmpsDialogAndCheckedAgainstWhatOmpGot(_ s: Shape) async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: s.msg)], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])

        #expect(await base.posted(world, live([question(1, html: s.html)])) == 200)
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) question｜\(s.card))", s.name)
        let stamps = await stream.events(2).compactMap { event -> Int64? in
          if case .prompt(let prompt) = event.kind { return prompt.createdAt }
          return nil
        }
        expectEqual(stamps, [askedAt], "\(s.name)：卡上的时刻")

        let answer = answering(chat, labels: s.labels, text: s.text)
        #expect(await waitKeys(world, s.keys), "\(s.name)：实际收到 \(world.keyBatches())")
        // omp 报回它收到的答案（最后一个键之后才会到）
        #expect(await base.posted(world, live([questionEnd(2, answers: [("color", s.received)])])) == 200)
        expectEqual(await answer.value, nil, s.name)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answered)", s.name)
      }
    }
  }

  /// 发给 omp 的键分步：移动 / 勾选 / 打字一步，提交的回车单独一步——回车落下去之前还要核对一次提问还开着。
  @Test func enterIsSentAsItsOwnLastStep() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        _ = open(world, chat)
        #expect(await base.posted(world, live([question(1, html: Forms.radio)])) == 200)

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        expectEqual(world.keyBatches(), [["down"], ["enter"]])
        #expect(await base.posted(world, live([questionEnd(2)])) == 200)
        expectEqual(await answer.value, nil)
      }
    }
  }

  /// 填空里有打不进 omp 原生框的字（中文）：一个键都不发，回执里说清是哪几个字、能用什么；卡不撤，改对了照常答。
  @Test func charactersOmpsDialogCannotTakeAreRefusedBeforeAnyKey() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "City:")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1, html: Forms.text)])) == 200)
        _ = await stream.shapes(2)

        expectEqual(
          await answering(chat, text: "北京 Oslo").value,
          "error invalidArgument bad_request: 这道题答不了：omp 的原生框只能一个键一个键地打，「北」「京」打不进去：只能用英文、数字、空格和 "
            + "` - = [ ] ; ' , . / \\")
        expectEqual(world.keyBatches(), [])
        expectEqual(await stream.shapes(2).count, 2, "卡不撤")

        let answer = answering(chat, text: "Oslo")
        _ = await waitKeys(world, ["shift+o", "s", "l", "o", "enter"])
        #expect(await base.posted(world, live([questionEnd(2, answers: [("city", "Oslo")])])) == 200)
        expectEqual(await answer.value, nil)
      }
    }
  }

  /// 手机上看不懂的表单（一次两道题）：卡上只有原文、提示去 Mac，不给作答控件——作答接口回 INVALID_ARGUMENT，不发键；
  /// 在 Mac 上答了 → 卡按「在别处答了」撤掉。
  @Test func aFormThePhoneCannotReadGoesToTheMac() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1, html: OmpQuestionFormTests.twoQuestions)])) == 200)
        expectEqual(
          await stream.shapes(2).last,
          "prompt(\(askId) mac-only｜Color? ⏎ ○ Red ⏎ ○ Blue ⏎ Size? ⏎ ○ S ⏎ ○ L)")

        expectEqual(
          await answering(chat, labels: ["Red"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
        expectEqual(world.keyBatches(), [])
        #expect(world.log.lines.contains { $0.contains("2 道题") }, "\(world.log.lines)")

        #expect(await base.posted(world, live([questionEnd(2, answers: [("color", "Red"), ("size", "M")])])) == 200)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
      }
    }
  }

  /// 表单太大、探头带不上：同样是一张「去 Mac」的卡，hc 说 omp 在提问时照样撤。
  @Test func aFormTooBigForTheProbeIsMacOnly() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Anything?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1, big: true)])) == 200)
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) mac-only｜这张表单太大，手机上带不过来)")
        expectEqual(
          await answering(chat, labels: ["Red"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
      }
    }
  }

  // MARK: - 撞车

  /// 在 Mac 上先答了：探头报这道题结束了 → 卡按「在别处答了」撤掉；之后手机才作答 → ABORTED，一个键都不发。
  @Test func anAnswerOnTheMacFirstTakesTheCardAway() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        #expect(await base.posted(world, live([questionEnd(2, answers: [("color", "Red")])])) == 200)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
        expectEqual(await answering(chat, labels: ["Green"]).value, "error aborted prompt_resolved: 该确认已被处理（\(askId)）")
        expectEqual(world.keyBatches(), [])
      }
    }
  }

  /// 发键发到一半 Mac 上答了：移动的那一步已经发出去，等 hc 回话的这一会儿探头报这道题结束了 → 回车不再发（它落进 omp 的输入框
  /// 就是替人发消息）；回执是「已被处理」。
  @Test func anAnswerOnTheMacDuringTheKeysStopsBeforeEnter() async throws {
    let hold = FileManager.default.temporaryDirectory.appendingPathComponent("omp-keys-hold-\(UUID().uuidString)")
    try Data().write(to: hold)
    defer { try? FileManager.default.removeItem(at: hold) }
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], env: ["FAKE_KEYS_HOLD": hold.path], makeOmp: quickOmp
    ) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let answer = answering(chat, labels: ["Green"])
        // 第一步（移动）已经发到 hc、被扣着没回
        _ = await awaitUntil { world.keyBatches() == [["down"]] }
        // 同一条确认同时答两次 → 这条正在路上
        expectEqual(await answering(chat, labels: ["Green"]).value, "error unavailable answer_in_progress: 这条确认的作答正在路上，请稍等")

        // 这一会儿 Mac 上答了
        #expect(await base.posted(world, live([questionEnd(2, answers: [("color", "Red")])])) == 200)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
        try FileManager.default.removeItem(at: hold)
        expectEqual(await answer.value, "error aborted prompt_resolved: 该确认已被处理（\(askId)）")
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(world.keyBatches(), [["down"]], "回车不再发")
      }
    }
  }

  /// 作答发出去了、omp 报回的答案却和手机上选的不一样（两头同时答、Mac 那头先到一步）：回执里说 omp 实际收到的是什么，
  /// 卡按「在别处答了」撤掉。
  @Test func anAnswerThatDidNotTakeIsReportedWithWhatOmpGot() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        #expect(await base.posted(world, live([questionEnd(2, answers: [("color", "Blue")])])) == 200)
        expectEqual(
          await answer.value, "error failedPrecondition answer_mismatch: omp 收到的答案是「Blue」，和你在手机上选的不一样，请核对")
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
      }
    }
  }

  /// 作答发出去了、没等到 omp 收下的确认：回执是「没等到确认」（不是「已被处理」）；卡不撤，但从这一刻起手机上不再答这道题——
  /// 卡换成「去 Mac」的，再答是 INVALID_ARGUMENT、不再发键。omp 那头后来报了、答案对得上 → 卡按「已作答」撤掉。
  @Test func anUnconfirmedAnswerHandsTheQuestionToTheMac() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        expectEqual(
          await answering(chat, labels: ["Green"]).value,
          "error unavailable answer_unconfirmed: 作答已经发给 omp，但没等到它收下的确认；请到电脑上看 omp 还问不问")
        expectEqual(await stream.shapes(3).last, "prompt(\(askId) mac-only｜Pick a color for the button. ⏎ Which color? ⏎ ○ Red ⏎ ○ Green ⏎ ○ Blue)")
        #expect(await stream.shapes(3).filter { $0.hasPrefix("resolved") }.isEmpty, "不出结束事件")

        expectEqual(
          await answering(chat, labels: ["Green"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
        expectEqual(world.keyBatches(), [["down"], ["enter"]], "不再发键")

        #expect(await base.posted(world, live([questionEnd(2)])) == 200)
        expectEqual(await stream.shapes(4).last, "resolved(\(askId) answered)")
      }
    }
  }

  /// 作答发出去了、没等到 omp 那头的确认；这期间 hc 报 omp 不在等人了、过了宽限期，卡已经按「在别处答了」撤掉。这时不再把它当
  /// 「去 Mac」的卡挂回来——挂回来 = 一张撤掉的卡又冒出来。（等确认的时限这里放到 2.5 秒，让 hc 那头的宽限期先到。）
  @Test func aCardTakenAwayByHcWhileWaitingForTheConfirmationIsNotHeldAgain() async throws {
    let frames = [status(101, "working")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], frames: frames,
      makeOmp: { hc, log in
        OmpAdapter(
          hc: hc, log: log, read: { _ in TranscriptProjection() }, confirmWait: .milliseconds(2500),
          settleWait: .milliseconds(150))
      }
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        // 键都发出去了，omp 那头的结束信号不来；hc 报 omp 不在等人了，宽限期过了卡被撤
        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
        expectEqual(
          await answer.value,
          "error unavailable answer_unconfirmed: 作答已经发给 omp，但没等到它收下的确认；请到电脑上看 omp 还问不问")
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(3).count, 3, "撤掉的卡不挂回来")
      }
    }
  }

  /// 发键发到一半 hc 报了错：这道题的位次从此数不准（不知道哪一步落下去了）——回执里说明白，卡换成「去 Mac」的，不再发键。
  @Test func aKeyStepThatFailsHandsTheQuestionToTheMac() async throws {
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], env: ["FAKE_FAIL_METHODS": "terminal.keys#2"],
      makeOmp: quickOmp
    ) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let failure = await answering(chat, labels: ["Green"]).value
        #expect(failure?.hasPrefix("error unavailable answer_unconfirmed: 发键发到一半 hc 报了错") == true, "\(failure ?? "nil")")
        expectEqual(await stream.shapes(3).last, "prompt(\(askId) mac-only｜Pick a color for the button. ⏎ Which color? ⏎ ○ Red ⏎ ○ Green ⏎ ○ Blue)")
        expectEqual(
          await answering(chat, labels: ["Green"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
        expectEqual(world.keyBatches(), [["down"], ["enter"]], "出错之后不再发")
      }
    }
  }

  /// 第一步发到一半卡被 hc 离开「需要你」的兜底撤了（探头的结束信号没来）：回车不再发，回执是「已被处理」。
  @Test func anAnswerStopsBeforeEnterOnceTheCardIsTakenAwayByHc() async throws {
    let hold = FileManager.default.temporaryDirectory.appendingPathComponent("omp-keys-hold-\(UUID().uuidString)")
    try Data().write(to: hold)
    defer { try? FileManager.default.removeItem(at: hold) }
    let frames = [status(101, "working")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], frames: frames, env: ["FAKE_KEYS_HOLD": hold.path],
      makeOmp: quickOmp
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let answer = answering(chat, labels: ["Green"])
        _ = await awaitUntil { world.keyBatches() == [["down"]] }
        // hc 报 omp 不在等人了，宽限期（1.5 秒）过了还没回来：卡按「在别处答了」撤
        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
        try FileManager.default.removeItem(at: hold)
        expectEqual(await answer.value, "error aborted prompt_resolved: 该确认已被处理（\(askId)）")
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(world.keyBatches(), [["down"]], "回车不再发")
      }
    }
  }

  // MARK: - 卡什么时候挂

  /// 提问的开始事件比原生框早：同一批里先一个要审批的 bash、再一个 ask，这时开着的是审批框——不出提问卡（现在发键 = 批准 bash）。
  /// 等 hc 报「需要你 + 是提问 + 这道题的问题」才挂。
  @Test func noCardWhileAnApprovalIsUp() async throws {
    let frames = [status(101, "blocked", kind: "question", msg: "Which color?")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "permission", msg: "Allow tool: bash")], frames: frames, makeOmp: quickOmp
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live([question(1)])) == 200)
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(1).count, 1, "审批框开着：不出提问卡")

        gate.open()
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) question｜Which color?｜Red / Green / Blue｜Pick a color for the button.)")
      }
    }
  }

  /// hc 还没报 omp 在等人（状态晚到一步）：也不挂，报了再挂。
  @Test func noCardUntilHcSaysOmpIsWaiting() async throws {
    let frames = [status(101, "blocked", kind: "question", msg: "Which color?")]
    try await base.withWorld(terminals: [waitingTerm(kind: nil, msg: nil, state: "working")], frames: frames, makeOmp: quickOmp) {
      world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live([question(1)])) == 200)
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(1).count, 1)

        gate.open()
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) question｜Which color?｜Red / Green / Blue｜Pick a color for the button.)")
      }
    }
  }

  /// hc 说的提问文字与这道题对不上、稳了一会儿还是对不上（这里算出的与 omp 报的不一样，或者开着的是别的原生框）：不猜，
  /// 按「去 Mac」挂出来，不发键。
  @Test func aQuestionThatDoesNotMatchWhatHcReportsIsMacOnly() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Pick *a* colour?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live([question(1)])) == 200)
        expectEqual(
          await stream.shapes(2).last,
          "prompt(\(askId) mac-only｜Pick a color for the button. ⏎ Which color? ⏎ ○ Red ⏎ ○ Green ⏎ ○ Blue)")
        #expect(world.log.lines.contains { $0.contains("对不上") }, "\(world.log.lines)")
        expectEqual(
          await answering(chat, labels: ["Green"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
        expectEqual(world.keyBatches(), [])
      }
    }
  }

  /// 同一批里连着两个 ask：第二个的原生框要等第一个答完才开。一个终端同时只挂一张——第一张撤了才挂第二张；
  /// hc 报的提问文字换成第二道题的之前，第二张不挂（对着第一道的框发键 = 答错题）。
  @Test func twoQuestionsInOneBatchShowOneCardAtATime() async throws {
    let first = "<form><fieldset><legend>Color?</legend><label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
      + "<label><input type=\"radio\" name=\"color\" value=\"green\"> Green</label></fieldset></form>"
    let second = "<form><fieldset><legend>Size?</legend><label><input type=\"radio\" name=\"size\" value=\"s\"> Small</label>"
      + "<label><input type=\"radio\" name=\"size\" value=\"l\"> Large</label></fieldset></form>"
    let frames = [status(101, "blocked", kind: "question", msg: "Size?")]
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Color?")], frames: frames, makeOmp: quickOmp) {
      world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(
          await base.posted(world, live([question(1, html: first), question(2, id: "toolu_ask_2", html: second)])) == 200)
        expectEqual(await stream.shapes(2).last, "prompt(toolu_ask_1 question｜Color?｜Red / Green｜)")
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(2).count, 2, "第二张不挂：它的原生框还没开")

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        #expect(await base.posted(world, live([questionEnd(3)])) == 200)
        expectEqual(await answer.value, nil)
        expectEqual(await stream.shapes(3).last, "resolved(toolu_ask_1 answered)")

        // hc 这才报第二道题的问题（与探头的结束信号差不多同时到，谁先谁后不保证）
        gate.open()
        expectEqual(await stream.shapes(4).last, "prompt(toolu_ask_2 question｜Size?｜Small / Large｜)")

        let second_ = answering(chat, id: "toolu_ask_2", labels: ["Large"])
        _ = await waitKeys(world, ["down", "enter", "down", "enter"])
        #expect(await base.posted(world, live([questionEnd(4, id: "toolu_ask_2", answers: [("size", "Large")])])) == 200)
        expectEqual(await second_.value, nil)
        expectEqual(await stream.shapes(5).last, "resolved(toolu_ask_2 answered)")
      }
    }
  }

  /// 第一道题开着的时候 hc 的状态变过一回，人看了好一会儿才答；答完第一道、第二道接上时 hc 还报着第一道的问题。
  /// 这时「hc 的状态上次变化」早过了等待的时限，照样要等 hc 换成第二道题的问题：不等就按「去 Mac」挂，第二道题在手机上答不了。
  /// （等待的时限这里放到 2 秒：判的是等不等，不是等多久。）
  @Test func theNextQuestionIsWaitedForEvenThoughHcsLastChangeIsOld() async throws {
    let first = "<form><fieldset><legend>Color?</legend><label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
      + "<label><input type=\"radio\" name=\"color\" value=\"green\"> Green</label></fieldset></form>"
    let second = "<form><fieldset><legend>Size?</legend><label><input type=\"radio\" name=\"size\" value=\"s\"> Small</label>"
      + "<label><input type=\"radio\" name=\"size\" value=\"l\"> Large</label></fieldset></form>"
    let frames = [status(101, "working"), status(102, "blocked", kind: "question", msg: "Color?")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Color?")], frames: frames,
      makeOmp: { hc, log in
        OmpAdapter(
          hc: hc, log: log, read: { _ in TranscriptProjection() }, confirmWait: .milliseconds(400),
          settleWait: .seconds(2))
      }
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        // 两个 ask 同一批开始：第二个的原生框要等第一个答完才开
        #expect(
          await base.posted(world, live([question(1, html: first), question(2, id: "toolu_ask_2", html: second)])) == 200)
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) question｜Color?｜Red / Green｜)")
        // hc 的状态变了一回（离开「需要你」，一转眼又回来）
        gate.open()
        // 人看了两秒多才答：hc 的状态上次变化早过了等待的时限
        try await Task.sleep(for: .milliseconds(2300))

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        // 第一道结束；hc 还报着第一道题的问题
        #expect(await base.posted(world, live([questionEnd(3)])) == 200)
        expectEqual(await answer.value, nil)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answered)")
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(3).count, 3, "hc 还报着第一道题的问题：第二张不挂，等它换过来（不按去 Mac 挂）")
      }
    }
  }

  /// hc 换成下一道题的问题晚了、过了等待的时限：第二道题先按「去 Mac」挂出来；hc 一报对，同一张卡（同一个编号、不出结束事件）
  /// 换回能答的——不然第二道题在手机上一直答不了。
  @Test func aCardHeldAsMacOnlyWhileHcLaggedBecomesAnswerableWhenHcCatchesUp() async throws {
    let first = "<form><fieldset><legend>Color?</legend><label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
      + "<label><input type=\"radio\" name=\"color\" value=\"green\"> Green</label></fieldset></form>"
    let second = "<form><fieldset><legend>Size?</legend><label><input type=\"radio\" name=\"size\" value=\"s\"> Small</label>"
      + "<label><input type=\"radio\" name=\"size\" value=\"l\"> Large</label></fieldset></form>"
    let frames = [status(101, "blocked", kind: "question", msg: "Size?")]
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Color?")], frames: frames, makeOmp: quickOmp) {
      world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(
          await base.posted(world, live([question(1, html: first), question(2, id: "toolu_ask_2", html: second)])) == 200)
        expectEqual(await stream.shapes(2).last, "prompt(\(askId) question｜Color?｜Red / Green｜)")
        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        // 第一道结束，hc 还报着第一道题的问题；等过了时限也没换 → 第二道题先按「去 Mac」挂
        #expect(await base.posted(world, live([questionEnd(3)])) == 200)
        expectEqual(await answer.value, nil)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answered)")
        let lagged = await stream.shapes(4).last
        #expect(lagged?.hasPrefix("prompt(toolu_ask_2 mac-only｜Size?") == true, "hc 一直不换：先按去 Mac 挂，实际：\(lagged ?? "没有")")

        // hc 这才换成第二道题的问题
        gate.open()
        expectEqual(await stream.shapes(5).last, "prompt(toolu_ask_2 question｜Size?｜Small / Large｜)")
        let soFar = await stream.log.all
        let endedSecond = soFar.contains { event in
          if case .resolved(let resolved) = event.kind { return resolved.requestID == "toolu_ask_2" }
          return false
        }
        #expect(!endedSecond, "换回能答的不出结束事件：\(soFar.map(stream.shape))")
        let second_ = answering(chat, id: "toolu_ask_2", labels: ["Large"])
        _ = await waitKeys(world, ["down", "enter", "down", "enter"])
        #expect(await base.posted(world, live([questionEnd(4, id: "toolu_ask_2", answers: [("size", "Large")])])) == 200)
        expectEqual(await second_.value, nil)
        expectEqual(await stream.shapes(6).last, "resolved(toolu_ask_2 answered)")
      }
    }
  }

  /// 发键出了岔子换成「去 Mac」的卡（位次已经数不准）：hc 把这道题的问题再报一遍，也不换回能答的。
  @Test func aCardHeldAsMacOnlyBecauseKeysFailedStaysThatWayWhenHcReportsAgain() async throws {
    let frames = [status(101, "working"), status(102, "blocked", kind: "question", msg: "Which color?")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], frames: frames,
      env: ["FAKE_FAIL_METHODS": "terminal.keys#2"], makeOmp: quickOmp
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        let failure = await answering(chat, labels: ["Green"]).value
        #expect(failure?.hasPrefix("error unavailable answer_unconfirmed: 发键发到一半 hc 报了错") == true, "\(failure ?? "nil")")
        expectEqual(await stream.shapes(3).last, "prompt(\(askId) mac-only｜Pick a color for the button. ⏎ Which color? ⏎ ○ Red ⏎ ○ Green ⏎ ○ Blue)")
        // hc 先说 omp 不在等人，又说在等这道题（宽限期之内回来，卡没被撤）
        gate.open()
        try await Task.sleep(for: .milliseconds(200))
        gate.open()
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(3).count, 3, "不换回能答的")
        expectEqual(
          await answering(chat, labels: ["Green"]).value,
          "error invalidArgument bad_request: 这道题手机上答不了，请在电脑上回答")
        expectEqual(world.keyBatches(), [["down"], ["enter"]], "不再发键")
      }
    }
  }

  /// 手机上怎么答一道题，这几种状态之间怎么走（卡被别的信号撤了又重挂时会再走一遍）：答不了的表单不发键；hc 没报上这道题的问题时
  /// 先按「去 Mac」挂，报上了就换回发键；标了「不再发键」的（发键出过岔子）怎么绕都不换回去。
  @Test func howAQuestionIsAnsweredOnlyLoosensOnceKeysHaveFailed() throws {
    let answerable = try #require(OmpQuestion.read(args: .object(["html": .string(Forms.radio)])))
    let twoQuestions = "<form><fieldset><legend>Color?</legend><label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
      + "</fieldset><fieldset><legend>Size?</legend><label><input type=\"radio\" name=\"size\" value=\"s\"> Small</label>"
      + "</fieldset></form>"
    let macOnly = try #require(OmpQuestion.read(args: .object(["html": .string(twoQuestions)])))
    #expect(macOnly.form.isAnswerable == false, "两道题的表单手机上答不了")
    func entry(_ question: OmpQuestion) -> OmpAdapter.OpenQuestion { .init(question: question, at: 0) }

    expectEqual(entry(answerable).held(hcReportsIt: false).answering, .waitingForHc, "答得了的、hc 还没报上：先按去 Mac 挂，等 hc")
    expectEqual(
      entry(answerable).held(hcReportsIt: false).held(hcReportsIt: true).answering, .byKeys, "hc 报上了：换回发键")
    expectEqual(entry(macOnly).held(hcReportsIt: true).answering, .refused, "答不了的表单不发键")
    let failedOnce = entry(answerable).refusingKeys()
    expectEqual(failedOnce.held(hcReportsIt: false).answering, .refused, "发键出过岔子的不会被重新标成「等 hc」")
    expectEqual(failedOnce.held(hcReportsIt: true).answering, .refused, "hc 报上了也不换回")
  }

  /// 探头把同一道题又报一遍（心跳重发、没送到的重发）：卡不重复。
  @Test func aResentQuestionDoesNotDuplicateTheCard() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)
        #expect(await base.posted(world, live([question(2)])) == 200)
        #expect(await base.posted(world, live([question(3)])) == 200)
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(await stream.shapes(2).count, 2)
      }
    }
  }

  /// omp 没弹框的 ask（入参里没有表单）：没有提问，hc 说在等人也不挂卡。
  @Test func noFormMeansNoCard() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Anything?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])
        #expect(await base.posted(world, live([.object([
          "seq": .number(1), "ev": .string("question"), "id": .string(askId), "args": .null, "t": .number(Double(askedAt)),
        ])])) == 200)
        try await Task.sleep(for: .milliseconds(300))
        expectEqual(await stream.shapes(1).count, 1)
      }
    }
  }

  /// 卡挂着的时候 omp 的原生框换了一个（这道题还没结束：hc 报的提示文字变了，或者等的换成了审批——哪怕提示文字碰巧一样）：
  /// 对着它发键就是替人答别的题——一个键都不发，这道题手机上不再答（卡换成「去 Mac」的）。
  @Test func anAnswerIsWithheldOnceOmpShowsADifferentDialog() async throws {
    let other: [(String, String)] = [
      ("question", "Hook: enter your token"), ("permission", "Allow tool: bash"), ("permission", "Which color?"),
    ]
    for (kind, msg) in other {
      let frames = [status(101, "blocked", kind: kind, msg: msg)]
      try await base.withWorld(
        terminals: [waitingTerm(kind: "question", msg: "Which color?")], frames: frames, makeOmp: quickOmp
      ) { world, gate in
        try await base.client(world) { chat, _ in
          #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
          let stream = open(world, chat)
          _ = await stream.shapes(1)
          #expect(await base.posted(world, live([question(1)])) == 200)
          _ = await stream.shapes(2)

          gate.open()
          _ = await awaitUntil { await world.hc.get("t2")?.status.map { $0.kind == kind && $0.msg == msg } == true }
          expectEqual(
            await answering(chat, labels: ["Green"]).value,
            "error unavailable answer_unconfirmed: 没把作答发完——认不准 omp 的原生框还开着；请到电脑上看", "\(kind)")
          expectEqual(world.keyBatches(), [], "\(kind)")
          expectEqual(
            await stream.shapes(3).last, "prompt(\(askId) mac-only｜\(Self.radioRaw))", "\(kind)")
        }
      }
    }
  }

  /// 卡被 hc 离开「需要你」的兜底撤了（探头的结束信号没来），可这道题其实还开着：hc 再报 omp 在等这道题，卡要回来、照常能答。
  @Test func aCardTakenAwayByHcComesBackWhileTheQuestionIsStillOpen() async throws {
    let frames = [status(101, "working"), status(102, "blocked", kind: "question", msg: "Which color?")]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?")], frames: frames, env: ["FAKE_FRAME_GAP_MS": "2500"],
      makeOmp: quickOmp
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        // omp 那头报的状态短了一截（宽限期 1.5 秒）：卡按「在别处答了」撤
        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) answeredElsewhere)")
        // 宽限期过了 hc 又报 omp 在等这道题：卡回来
        expectEqual(
          await stream.shapes(4).last, "prompt(\(askId) question｜Which color?｜Red / Green / Blue｜Pick a color for the button.)")

        let answer = answering(chat, labels: ["Green"])
        _ = await waitKeys(world, ["down", "enter"])
        #expect(await base.posted(world, live([questionEnd(2)])) == 200)
        expectEqual(await answer.value, nil)
        expectEqual(await stream.shapes(5).last, "resolved(\(askId) answered)")
      }
    }
  }

  // MARK: - omp 那头结束了

  /// 在 Mac 上按 Esc 取消了：卡按「被打断」撤掉。
  @Test func aQuestionCancelledOnTheMacEndsAsCancelled() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        #expect(await base.posted(world, live([questionEnd(2, cancelled: true, answers: [])])) == 200)
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) cancelled)")
      }
    }
  }

  /// 换会话、清上下文、切换分支：挂着等手机的提问按「被打断」结束，不发键；新会话里的提问照常。
  @Test func switchingTheSessionEndsTheOpenQuestions() async throws {
    for why in ["switch", "clear", "branch"] {
      try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
        try await base.client(world) { chat, _ in
          #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
          let stream = open(world, chat)
          _ = await stream.shapes(1)
          #expect(await base.posted(world, live([question(1)])) == 200)
          _ = await stream.shapes(2)

          var next = base.hello(sid: why == "switch" ? "s-b" : "s-a").object!
          next["why"] = .string(why)
          if why == "clear" { next["clear"] = .bool(true) }
          #expect(await base.posted(world, .object(next)) == 200, "\(why)")
          expectEqual(await stream.shapes(3).last, "resolved(\(askId) cancelled)", why)

          // 旧会话迟到的结束信号不认（换会话后它是别的会话的，409）；卡不会回来，再答是「已被处理」
          let late = await base.posted(world, live([questionEnd(2)]))
          #expect(late == (why == "switch" ? 409 : 200), "\(why)：实际 \(late)")
          expectEqual(await answering(chat, labels: ["Green"]).value, "error aborted prompt_resolved: 该确认已被处理（\(askId)）", why)
          expectEqual(world.keyBatches(), [], why)
          try await Task.sleep(for: .milliseconds(200))
          expectEqual(await stream.shapes(3).count, 3, "\(why)：卡不回来")
        }
      }
    }
  }

  /// 终端没了（omp 退出）：挂着等手机的提问按「被打断」结束。
  @Test func aFinishedTerminalEndsItsQuestions() async throws {
    let frames = [base.frame(101, "t2", "finished", ["exit_code": 0])]
    try await base.withWorld(
      terminals: [waitingTerm(kind: "question", msg: "Which color?"), base.ompTerm("t3", pid: 2003)], frames: frames,
      makeOmp: quickOmp
    ) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        #expect(await base.posted(world, live([question(1)])) == 200)
        _ = await stream.shapes(2)

        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(\(askId) cancelled)")
      }
    }
  }

  /// 卡挂着的时候才打开会话：首条整串之后补推这张卡。
  @Test func openingTheSessionWhileAQuestionIsPendingReplaysTheCard() async throws {
    try await base.withWorld(terminals: [waitingTerm(kind: "question", msg: "Which color?")], makeOmp: quickOmp) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        #expect(await base.posted(world, live([question(1)])) == 200)
        let stream = open(world, chat)
        expectEqual(
          await stream.shapes(2),
          ["list[]", "prompt(\(askId) question｜Which color?｜Red / Green / Blue｜Pick a color for the button.)"])
      }
    }
  }
}
