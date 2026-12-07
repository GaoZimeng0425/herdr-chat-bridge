import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2Posix
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// agent-adapters 08 主缝：omp 的审批 → 手机的确认卡 → 手机的作答回到 omp。沿用 05 的回环（fake hc + omp 适配器 + 真上报入口 +
/// 真实 gRPC 客户端）。输入 = 探头挂在上报入口上的那条审批请求（与真探头同一条路、同一个线上格式）与它后来报的信号；
/// 输出 = 开着的 OpenProjected 流上的确认卡事件、`AnswerPrompt` 的回执、那条挂着的请求拿到的回话。
@Suite
struct OmpApprovalLoopbackTests {

  let base = OmpProbeLoopbackTests()
  typealias Chat = OmpProbeLoopbackTests.Chat
  typealias World = OmpProbeLoopbackTests.World

  /// omp 给一条审批的号（真 omp 19.4.5 实测的形状）。
  let approvalId = "c497f86c-97f3-435f-8655-5be8e4529edf"
  /// omp 给这次审批渲染的提示（真 omp 19.4.5 实测：第一行是「允许哪个工具」，后面是它要执行的内容）。
  let prompt = "Allow tool: bash\nCommand: echo bench-ok"

  // MARK: - 夹具

  /// 这条流收到的事件，照到达先后。
  actor EventLog {
    private(set) var all: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { all.append(event) }
  }

  /// 一条开着的流。`shape` 把一条事件写成可读形状（09 的提问卡另有自己的写法）。
  struct Stream: Sendable {
    let log: EventLog
    var shape: @Sendable (Bridge_V1_ProjectedEvent) -> String = OmpApprovalLoopbackTests.shape

    /// 等到至少 `n` 条事件（最多 5 秒），交出已到的全部。
    func events(_ n: Int) async -> [Bridge_V1_ProjectedEvent] {
      _ = await awaitUntil { await self.log.all.count >= n }
      return await log.all
    }

    /// 至少 `n` 条事件到了之后，这条流上事件的可读形状。
    func shapes(_ n: Int) async -> [String] { await events(n).map(shape) }
  }

  /// 一条流上的事件的可读形状：确认卡事件写成 `prompt(c497f86c bash｜Command: echo bench-ok)` / `resolved(c497f86c answered)`，
  /// 其余照 `ProjectedLiveTests.shape`。
  static func shape(_ event: Bridge_V1_ProjectedEvent) -> String {
    switch event.kind {
    case .prompt(let prompt):
      guard case .permission(let permission)? = prompt.content else { return "prompt(\(prompt.requestID))" }
      return "prompt(\(prompt.requestID.prefix(8)) \(permission.toolName)｜\(permission.summary))"
    case .resolved(let resolved):
      return "resolved(\(resolved.requestID.prefix(8)) \(resolved.outcome))"
    default:
      return ProjectedLiveTests.shape(event)
    }
  }

  func open(
    _ world: World, _ chat: Chat,
    shape: @escaping @Sendable (Bridge_V1_ProjectedEvent) -> String = OmpApprovalLoopbackTests.shape
  ) -> Stream {
    let log = EventLog()
    let options = base.options
    world.streams.add(Task {
      do {
        _ = try await chat.openProjected(
          request: .init(message: .with {
            $0.terminal = "t2"
            $0.limit = 0
          }), options: options
        ) { stream -> Int in
          var count = 0
          for try await event in stream.messages {
            count += 1
            await log.add(event)
          }
          return count
        }
      } catch {
        // 这条流怎么结束不归这里的用例看（结束方式的用例在 05 的那一份）
      }
    })
    return Stream(log: log, shape: shape)
  }

  /// 探头挂在上报入口上等作答的那条审批请求（线上格式见 `OmpApprovalReport` 的头注释）。
  func approval(sid: String = "s-a", id: String? = nil, tool: String = "bash", prompt: String? = nil) -> HcJSON {
    .object([
      "v": .number(1), "agent": .string("omp"), "ev": .string("approval"),
      "term": .string("t2"), "pid": .number(Double(base.ompPid)), "sid": .string(sid),
      "id": .string(id ?? approvalId), "call": .string("toolu_bench_1"), "tool": .string(tool),
      "prompt": .string(prompt ?? self.prompt), "t": .number(1_764_498_300_000),
    ])
  }

  /// 探头后来报的：这条审批在 omp 那头结束了、没经手机。`aborted` = 是这一轮被打断带走的。
  func gone(_ id: String? = nil, sid: String = "s-a", aborted: Bool = false) -> HcJSON {
    .object([
      "v": .number(1), "agent": .string("omp"), "ev": .string("approval_gone"),
      "term": .string("t2"), "pid": .number(Double(base.ompPid)), "sid": .string(sid),
      "id": .string(id ?? approvalId), "aborted": .bool(aborted), "t": .number(1_764_498_300_001),
    ])
  }

  /// 探头后来报的：手机的作答 omp 收下了没有。
  func result(_ id: String? = nil, ok: Bool) -> HcJSON {
    .object([
      "v": .number(1), "agent": .string("omp"), "ev": .string("approval_result"),
      "term": .string("t2"), "pid": .number(Double(base.ompPid)), "sid": .string("s-a"),
      "id": .string(id ?? approvalId), "ok": .bool(ok), "t": .number(1_764_498_300_002),
    ])
  }

  /// 探头的一条上报与 bridge 回它的整份回话。
  typealias Reply = (status: Int, body: HcJSON?)

  func send(_ world: World, _ json: HcJSON) async throws -> Reply {
    var request = URLRequest(
      url: URL(string: "http://\(world.endpoint.host):\(world.endpoint.port)\(ModsIngestEndpoint.reportPath)")!)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(base.token, forHTTPHeaderField: ModsIngestEndpoint.tokenHeader)
    let (data, response) = try await URLSession.shared.upload(for: request, from: json.encoded())
    return ((response as? HTTPURLResponse)?.statusCode ?? -1, HcJSON.parse(data))
  }

  /// 探头挂着的一条请求：发出去了、在后台等 bridge 回话。
  final class Held: @unchecked Sendable {
    private final class Box: @unchecked Sendable {
      let lock = NSLock()
      var done: Reply?

      func note(_ reply: Reply) {
        lock.lock()
        done = reply
        lock.unlock()
      }
    }

    private let box = Box()
    private var task: Task<Void, Never>?

    init(_ body: @escaping @Sendable () async -> Reply) {
      task = Task { [box] in box.note(await body()) }
    }

    /// bridge 回的话；还没回 = nil。
    var reply: Reply? {
      box.lock.lock()
      defer { box.lock.unlock() }
      return box.done
    }

    /// 探头把这条请求收走了（连接断开）。
    func cancel() { task?.cancel() }
  }

  /// 像真探头那样把一条请求挂在上报入口上等回话。
  func hold(_ world: World, _ json: HcJSON) -> Held {
    Held { (try? await send(world, json)) ?? (-1, nil) }
  }

  /// 等到 bridge 把这条挂着的请求回了话（最多 5 秒），交出（状态码, 回话）。
  func reply(of held: Held) async -> Reply {
    _ = await awaitUntil { held.reply != nil }
    return held.reply ?? (-1, nil)
  }

  /// 手机作答（照手机的路子走 AnswerPrompt）。交出 nil = 成功，否则是错误。
  func answer(_ chat: Chat, _ id: String, allow: Bool) async -> String? {
    do {
      _ = try await chat.answerPrompt(
        .with {
          $0.terminal = "t2"
          $0.requestID = id
          $0.permission.allow = allow
        }, options: base.options)
      return nil
    } catch let rpc as RPCError {
      return "error \(rpc.code) \(rpc.message)"
    } catch {
      return "error \(error)"
    }
  }

  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", sourceLine: Int = #line) {
    #expect(
      actual == expected, "\(message)实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  // MARK: - 卡片出现与手机的作答

  /// omp 要审批一次工具调用：探头的请求挂在上报入口上，开着这条会话的流上出确认卡（工具名 + omp 给这次审批写的提示）；
  /// 手机批准 → 回执是成功、那条挂着的请求拿到「批准一次」、卡以「已作答」撤掉。
  @Test func anApprovalShowsUpAsACardAndThePhonesAllowIsHandedToTheHeldRequest() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])

        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        expectEqual(await answer(chat, approvalId, allow: true), nil)
        let reply = await self.reply(of: held)
        expectEqual(reply.status, 200)
        expectEqual(reply.body?["answer"]?.string, "once")
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c answered)")
      }
    }
  }

  /// 卡上的时刻是探头挂起这条审批时记的那个（请求体重挂时不变，卡的时刻也就不变），不是 bridge 收到它的时刻。
  @Test func theCardKeepsTheMomentTheProbeHeldIt() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        _ = hold(world, approval())
        _ = hold(world, approval())
        let stamps = await stream.events(3).compactMap { event -> Int64? in
          if case .prompt(let prompt) = event.kind { return prompt.createdAt }
          return nil
        }
        expectEqual(stamps, [1_764_498_300_000, 1_764_498_300_000])
      }
    }
  }

  /// 手机拒绝 → 那条挂着的请求拿到「拒绝」（omp 拿到的是这次调用被拒绝，不是整轮被打断），卡以「已作答」撤掉。
  @Test func thePhonesDenyIsHandedToTheHeldRequestAsDeny() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        expectEqual(await stream.shapes(1), ["list[]"])

        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        expectEqual(await answer(chat, approvalId, allow: false), nil)
        let reply = await self.reply(of: held)
        expectEqual(reply.status, 200)
        expectEqual(reply.body?["answer"]?.string, "deny")
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c answered)")
      }
    }
  }

  /// omp 给的提示不是「Allow tool: 工具名 + 内容」这个形状（别的工具、omp 改了写法）：整段照给，卡上不少字。
  @Test func aPromptOfAnotherShapeIsShownWhole() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)

        let held = hold(world, approval(tool: "edit", prompt: "Allow tool: edit\nPath: bench.txt\nOld: one\nNew: ONE"))
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c edit｜Path: bench.txt\nOld: one\nNew: ONE)")
        let odd = hold(world, approval(id: "11111111-2222-3333-4444-555555555555", prompt: "Custom wording"))
        expectEqual(await stream.shapes(3).last, "prompt(11111111 bash｜Custom wording)")
        held.cancel()
        odd.cancel()
      }
    }
  }

  // MARK: - omp 那头结束了

  /// 在 Mac 上答了（omp 的原生框里批准或拒绝）：探头来报这条审批结束了 → 卡按「在别处答了」撤掉，挂着的请求拿到一份空话
  /// （探头什么都不用做）；之后手机才作答 → ABORTED（`prompt_resolved`），那条已经回完话的请求不会再被改写。
  @Test func anAnswerOnTheMacTakesTheCardAwayAndALatePhoneAnswerIsRefused() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)

        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        expectEqual(try await send(world, gone()).status, 200)
        let reply = await self.reply(of: held)
        expectEqual(reply.status, 200)
        expectEqual(reply.body?.encoded(), Data("{}".utf8), "空话：没有手机的作答")
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c answeredElsewhere)")

        expectEqual(
          await answer(chat, approvalId, allow: true), "error aborted prompt_resolved: 该确认已被处理（\(approvalId)）")
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(await stream.shapes(3).count, 3, "晚到的作答不产生任何事件")
      }
    }
  }

  /// 这一轮被打断，把这条审批一起带走了 → 卡按「被打断」撤掉，挂着的请求拿到空话。
  @Test func anInterruptedApprovalEndsAsCancelled() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)

        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        expectEqual(try await send(world, gone(aborted: true)).status, 200)
        expectEqual(await self.reply(of: held).status, 200)
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c cancelled)")
      }
    }
  }

  /// 探头的一报道到（线上格式见 `ProbeHello` 的头注释）。
  func checkIn(sid: String, why: String = "start", clear: Bool = false) -> HcJSON {
    var json = base.hello(sid: sid).object!
    json["why"] = .string(why)
    if clear { json["clear"] = .bool(true) }
    return .object(json)
  }

  /// 换会话、清上下文、切换分支：旧会话里挂着等手机的审批按「被打断」结束，挂着的请求拿到空话；新会话里的审批照常。
  @Test func switchingTheSessionEndsTheOldSessionsApprovals() async throws {
    for why in ["switch", "clear", "branch"] {
      try await base.withWorld { world, _ in
        try await base.client(world) { chat, _ in
          #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
          let stream = open(world, chat)
          _ = await stream.shapes(1)
          let held = hold(world, approval())
          expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

          // 换会话报的是新会话号；清上下文、切换分支会话号不变
          let next = why == "switch" ? "s-b" : "s-a"
          expectEqual(try await send(world, checkIn(sid: next, why: why, clear: why == "clear")).status, 200, why)

          let reply = await self.reply(of: held)
          expectEqual(reply.status, 200, why)
          expectEqual(reply.body?.encoded(), Data("{}".utf8), "\(why)：空话")
          expectEqual(await stream.shapes(3).last, "resolved(c497f86c cancelled)", why)
        }
      }
    }
  }

  /// 终端没了（omp 退出）：挂着等手机的审批按「被打断」结束——即使探头的请求还连着（连接断开的信号比 hc 表的变化晚到也不碍事）。
  @Test func aFinishedTerminalEndsItsApprovals() async throws {
    let frames = [base.frame(101, "t2", "finished", ["exit_code": 0])]
    try await base.withWorld(frames: frames) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c cancelled)")
        expectEqual(await self.reply(of: held).status, 200)
      }
    }
  }

  /// 探头没来得及报（它那头卡住了）：hc 说这个终端离开了「需要你」，宽限期过后卡照样按「在别处答了」撤掉——
  /// 与 Claude 的确认卡同一个兜底。
  @Test func leavingBlockedEndsTheCardEvenWithoutTheProbesSignal() async throws {
    var blocked = base.ompTerm("t2", pid: base.ompPid).object!
    blocked["status"] = .object(["app": .string("omp"), "state": .string("blocked")])
    let frames = [base.frame(101, "t2", "status", ["status": ["app": "omp", "state": "working"]])]
    try await base.withWorld(terminals: [.object(blocked), base.ompTerm("t3", pid: 2003)], frames: frames) { world, gate in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        gate.open()
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c answeredElsewhere)")
        expectEqual(await self.reply(of: held).status, 200)
      }
    }
  }

  // MARK: - 作答没交到

  /// 探头的请求走了（omp 那头断了一下）而卡还挂着：这时手机作答交不回去——回执是「作答没交到」（不是「已被处理」），卡不撤；
  /// 等探头来报这条审批在 omp 那头结束了，卡才撤。
  @Test func anAnswerIsRefusedAsUndeliveredOnceTheProbesRequestIsGone() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        held.cancel()
        _ = await awaitUntil { world.log.lines.contains { $0.contains("c497f86c 的探头请求走了") } }

        expectEqual(
          await answer(chat, approvalId, allow: true), "error unavailable answer_undelivered: 作答没交到这条确认（\(approvalId)），请重试")
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(await stream.shapes(2).count, 2, "卡不撤：omp 那头还在等")

        expectEqual(try await send(world, gone()).status, 200)
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c answeredElsewhere)")
      }
    }
  }

  // MARK: - 只认报到的会话

  /// 没报到的终端、或不是这个终端报到的那个会话的审批：先不认（409，探头先报一声到再来）；缺必填字段的按认不出（422）。
  @Test func anApprovalIsOnlyAcceptedForTheCheckedInSession() async throws {
    try await base.withWorld { world, _ in
      expectEqual(await reply(of: hold(world, approval())).status, 409, "还没报到")
      #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
      expectEqual(await reply(of: hold(world, approval(sid: "s-b"))).status, 409, "别的会话的")
      expectEqual(try await send(world, gone(sid: "s-b")).status, 409, "结束信号也只认报到的会话")

      let incomplete: HcJSON = ["v": 1, "agent": "omp", "ev": "approval", "sid": "s-a", "term": "t2", "id": "x"]
      expectEqual(try await send(world, incomplete).status, 422, "缺工具名与提示：认不出")
    }
  }

  // MARK: - 后开的流、同时几条

  /// 卡挂着的时候才打开会话：首条整串之后补推这张卡（新开的流在整串后补推仍挂起的确认）。
  @Test func openingTheSessionWhileAnApprovalIsPendingReplaysTheCard() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let held = hold(world, approval())
        let late = open(world, chat)
        expectEqual(await late.shapes(2), ["list[]", "prompt(c497f86c bash｜Command: echo bench-ok)"])

        expectEqual(await answer(chat, approvalId, allow: true), nil)
        expectEqual(await self.reply(of: held).body?["answer"]?.string, "once")
        expectEqual(await late.shapes(3).last, "resolved(c497f86c answered)")
      }
    }
  }

  /// 同一个终端同时挂两条审批：两张卡各答各的，各回各的那条请求。
  @Test func twoApprovalsOnOneTerminalAreAnsweredSeparately() async throws {
    let second = "0c74a95d-a45a-4a36-bc5a-c161384e3e14"
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let first = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")
        let other = hold(world, approval(id: second, tool: "edit", prompt: "Allow tool: edit\nPath: bench.txt"))
        expectEqual(await stream.shapes(3).last, "prompt(0c74a95d edit｜Path: bench.txt)")

        expectEqual(await answer(chat, second, allow: false), nil)
        expectEqual(await self.reply(of: other).body?["answer"]?.string, "deny")
        expectEqual(await stream.shapes(4).last, "resolved(0c74a95d answered)")

        expectEqual(await answer(chat, approvalId, allow: true), nil)
        expectEqual(await self.reply(of: first).body?["answer"]?.string, "once")
        expectEqual(await stream.shapes(5).last, "resolved(c497f86c answered)")
      }
    }
  }

  /// 两头同时答、Mac 那头先到一步：探头来报手机的作答 omp 没收下 → 记一行日志（手机那边已经按成功收场，卡早已撤了）。
  @Test func anAnswerOmpNoLongerTookIsLogged() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")
        expectEqual(await answer(chat, approvalId, allow: true), nil)
        expectEqual(await self.reply(of: held).status, 200)

        // omp 收下了的不记
        expectEqual(try await send(world, result(ok: true)).status, 200)
        try await Task.sleep(for: .milliseconds(100))
        #expect(world.log.lines.filter { $0.contains("作答没生效") }.isEmpty, "收下了的不记：\(world.log.lines)")

        // 没收下才记，且只记这一笔
        expectEqual(try await send(world, result(ok: false)).status, 200)
        try await Task.sleep(for: .milliseconds(100))
        #expect(
          world.log.lines.contains {
            $0.contains("手机对终端 t2 审批 c497f86c 的作答没生效：omp 那头这次审批已经不在了")
          }, "\(world.log.lines)")
        #expect(world.log.lines.filter { $0.contains("作答没生效") }.count == 1)
      }
    }
  }

  /// 探头把同一条审批又挂了一遍（上一条请求在路上断了、隔一会儿重试，bridge 这头旧的那条还没收走）：旧的那条请求被放走
  /// （不然它一直挂着），卡重发一次、不出结束事件，手机之后的作答交到新的这条上。
  @Test func holdingTheSameApprovalAgainRetiresTheEarlierRequest() async throws {
    try await base.withWorld { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let first = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        let again = hold(world, approval())
        let released = await self.reply(of: first)
        expectEqual(released.status, 200, "旧的那条请求被放走")
        expectEqual(released.body, .object([:]))
        expectEqual(await stream.shapes(3).filter { $0.hasPrefix("resolved") }, [], "不出结束事件")
        expectEqual(await answer(chat, approvalId, allow: true), nil)
        expectEqual(await self.reply(of: again).body?["answer"]?.string, "once")
        expectEqual(await stream.shapes(4).last, "resolved(c497f86c answered)")
      }
    }
  }

  /// omp 退出后又接着同一条会话（同一个终端、会话号没变、换了一个进程）：前一个进程挂着等手机的审批随它一起没了——按「被打断」撤卡；
  /// 同一个进程的心跳不动这张卡。hc 没给前台进程号（分不出谁是谁，以最近的为准）。
  @Test func aNewOmpProcessOnTheSameSessionEndsTheOldProcessApprovals() async throws {
    try await base.withWorld(terminals: [base.ompTerm("t2", pid: nil)]) { world, _ in
      try await base.client(world) { chat, _ in
        #expect(await base.posted(world, base.hello(sid: "s-a")) == 200)
        let stream = open(world, chat)
        _ = await stream.shapes(1)
        let held = hold(world, approval())
        expectEqual(await stream.shapes(2).last, "prompt(c497f86c bash｜Command: echo bench-ok)")

        #expect(await base.posted(world, base.hello(sid: "s-a", why: "heartbeat")) == 200)
        try await Task.sleep(for: .milliseconds(200))
        expectEqual(await stream.shapes(2).count, 2, "心跳不动这张卡")

        #expect(await base.posted(world, base.hello(sid: "s-a", pid: 2003)) == 200)
        expectEqual(await stream.shapes(3).last, "resolved(c497f86c cancelled)")
        expectEqual(await self.reply(of: held).status, 200, "前一个进程的那条请求被放走")
      }
    }
  }
}
