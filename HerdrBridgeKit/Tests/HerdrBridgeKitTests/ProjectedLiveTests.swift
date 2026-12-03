import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 03 主缝：Mods 原样转发的行（`row` 上报）→ 实时会话台 → 进程内 bridge → 真实 gRPC 客户端的
/// OpenProjected 流。只看客户端收到的：首条整串之后的「末尾加一条」「按编号改一条」。
@Suite
struct ProjectedLiveTests {

  let mods = ModsLiveChannelTests()
  let base = HcChatSourceTests()

  actor Box {
    private(set) var events: [Bridge_V1_ProjectedEvent] = []
    func add(_ event: Bridge_V1_ProjectedEvent) { events.append(event) }
    var count: Int { events.count }
  }

  /// 一条开着的 OpenProjected 流。
  struct Stream: Sendable {
    let box: Box
    let task: Task<Void, Never>
    let ended: EndBox

    func close() { task.cancel() }

    /// 等到至少 n 条事件（最多 5 秒），交出已到的全部。
    func events(_ n: Int = 1) async -> [Bridge_V1_ProjectedEvent] {
      _ = await awaitUntil { await self.box.count >= n }
      return await box.events
    }

    /// 收到的事件的可读形状：`list[…]` / `+ai a1 …` / `~ai a1 …`。
    func shapes(_ n: Int = 1) async -> [String] {
      await events(n).map(ProjectedLiveTests.shape)
    }

    /// 首条整串 + 之后的追加 / 改，客户端照做出来的最终整串。
    func finalList(_ n: Int = 1) async -> [Bridge_V1_ProjectedEntry] {
      ProjectedLiveTests.applied(await events(n))
    }
  }

  final class EndBox: @unchecked Sendable {
    private let lock = NSLock()
    private var error: RPCError?
    var value: RPCError? { lock.withLock { error } }
    func set(_ e: RPCError) { lock.withLock { error = e } }
  }

  static func open(_ world: ModsLiveChannelTests.World, terminal: String = "t1") -> Stream {
    let box = Box()
    let ended = EndBox()
    let chat = world.chat
    let task = Task {
      do {
        try await chat.openProjected(
          request: .init(message: .with { $0.terminal = terminal }), options: CallOptions.defaults
        ) { stream in
          for try await event in stream.messages { await box.add(event) }
        }
      } catch let error as RPCError {
        ended.set(error)
      } catch {
        // 取消：流到此为止
      }
    }
    return Stream(box: box, task: task, ended: ended)
  }

  static func shape(_ event: Bridge_V1_ProjectedEvent) -> String {
    switch event.kind {
    case .list(let list): return "list[" + list.entries.map(ProjectedOpenTests.shape).joined(separator: " / ") + "]"
    case .appended(let entry): return "+" + ProjectedOpenTests.shape(entry)
    case .updated(let entry): return "~" + ProjectedOpenTests.shape(entry)
    case .liveDelta(let d): return "delta(\(d.id),\(d.text))"
    case .liveReset(let s):
      let blocks = s.blocks.map(ProjectedInProgressTests.liveShape).joined(separator: ",")
      return "live[\(blocks)]@\(ProjectedInProgressTests.cursorShape(s.cursor))"
    case .prompt: return "prompt"
    case .resolved: return "resolved"
    case .none: return "none"
    }
  }

  /// 客户端的做法（与手机同一条规则）：整串整体替换；追加接在末尾（已有同编号的按改处理）；改 = 同编号整条换掉，没有就忽略。
  static func applied(_ events: [Bridge_V1_ProjectedEvent]) -> [Bridge_V1_ProjectedEntry] {
    var entries: [Bridge_V1_ProjectedEntry] = []
    for event in events {
      switch event.kind {
      case .list(let list): entries = list.entries
      case .appended(let entry):
        if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry } else { entries.append(entry) }
      case .updated(let entry):
        if let i = entries.firstIndex(where: { $0.id == entry.id }) { entries[i] = entry }
      default: break
      }
    }
    return entries
  }

  // MARK: - 上报（经真正的解析器从线上格式造出来）

  static func row(
    _ world: ModsLiveChannelTests.World, door: String, uuid: String?, message: HcJSON,
    origin: HcJSON = [:], agentId: String? = nil, t: Double = 1_764_666_000_000
  ) -> ModsReport {
    var fields: [String: HcJSON] = [
      "v": 1, "ev": "row", "sid": .string(world.sessionId), "term": "t1", "t": .number(t),
      "agentId": agentId.map { .string($0) } ?? .null, "door": .string(door), "origin": origin, "message": message,
    ]
    if let uuid { fields["uuid"] = .string(uuid) }
    return world.report(.object(fields))
  }

  static func response(_ world: ModsLiveChannelTests.World, _ uuid: String, _ blocks: [HcJSON], agentId: String? = nil) -> ModsReport {
    row(world, door: "response", uuid: uuid, message: ["type": "assistant", "role": "assistant", "content": .array(blocks)],
      origin: ["model": "claude-opus-5-5"], agentId: agentId)
  }

  static func userRow(_ world: ModsLiveChannelTests.World, door: String = "prompt", _ uuid: String, _ blocks: [HcJSON]) -> ModsReport {
    row(world, door: door, uuid: uuid, message: ["type": "user", "role": "user", "content": .array(blocks)],
      origin: ["kind": "human"])
  }

  static func toolResult(_ world: ModsLiveChannelTests.World, _ uuid: String, id: String, _ text: String, error: Bool = false) -> ModsReport {
    userRow(world, door: "tool-result", uuid, [
      ["type": "tool_result", "tool_use_id": .string(id), "content": .string(text), "is_error": .bool(error)],
    ])
  }

  static func queue(_ world: ModsLiveChannelTests.World, _ text: String) -> ModsReport {
    row(world, door: "queue", uuid: UUID().uuidString, message: ["type": "user", "role": "user", "content": .string(text)],
      origin: ["kind": "engine"])
  }

  /// 插进这一轮的附件：事件只带包给模型的渲染文本（01 实测）。
  static func delivery(_ world: ModsLiveChannelTests.World, _ uuid: String, rendered: String, kind: String = "composer") -> ModsReport {
    row(world, door: "delivery", uuid: uuid, message: [
      "type": "attachment", "name": "queued_command", "role": "user", "content": .string(rendered),
    ], origin: ["kind": .string(kind)])
  }

  static func steerRendering(_ text: String) -> String {
    "<system-reminder>\nThe user sent a new message while you were working:\n\(text)\n\nIMPORTANT: After completing your current task, you MUST address the user's message above. Do not ignore it.\n</system-reminder>"
  }

  static func text(_ s: String) -> HcJSON { ["type": "text", "text": .string(s)] }
  static func toolUse(_ id: String, _ name: String, _ input: HcJSON) -> HcJSON {
    ["type": "tool_use", "id": .string(id), "name": .string(name), "input": input]
  }

  // MARK: - 测试

  /// Claude 新写的一行回复不用重开就出现：接在整串末尾。
  @Test func newAssistantRowIsAppended() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      let stream = Self.open(world)
      #expect(await stream.shapes(1) == ["list[user u000 在吗]"])
      await world.ingest([Self.response(world, "a1", [Self.text("在的。")])])
      #expect(await stream.shapes(2) == ["list[user u000 在吗]", "+ai a1 在的。"])
      stream.close()
    }
  }

  /// 同一段回复接着长出的块、回来的工具结果：都是按编号改那一条，不另起一条。
  @Test func laterBlocksAndToolResultsUpdateTheSameEntry() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.response(world, "a1", [Self.text("我看看。")]),
        Self.response(world, "a2", [Self.toolUse("toolu_1", "Bash", ["command": "ls", "description": "列目录"])]),
        Self.toolResult(world, "r1", id: "toolu_1", "a.txt"),
      ])
      #expect(await stream.shapes(4) == [
        "list[]",
        "+ai a1 我看看。",
        "~ai a1 我看看。|[Bash 列目录]",
        "~ai a1 我看看。|[Bash 列目录 ok:a.txt]",
      ])
      stream.close()
    }
  }

  /// 打开时文件里已有的行（Mods 也报了——交界处）只认一次；新的照常接上。
  @Test func rowAlreadyInFileIsNotRepeated() async throws {
    let lines = [base.userMsg("一", "0001"), ProjectedOpenTests.assistant(uuid: "a1", text: "二")]
    try await mods.withWorld(lines: lines) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.response(world, "a1", [Self.text("二")]),
        Self.userRow(world, "u2", [Self.text("三")]),
      ])
      #expect(await stream.shapes(2) == ["list[user u000 一 / ai a1 二]", "+user u2 三"])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 2)
      stream.close()
    }
  }

  /// Mods 已经报了、文件还没写出来时打开（实测文件晚 0.1–8.7 秒）：那几行在首条整串里。
  @Test func rowsReportedBeforeTheFileHasThemAreInTheList() async throws {
    try await mods.withWorld(lines: [base.userMsg("一", "0001")]) { world in
      await world.ingest([Self.response(world, "a1", [Self.text("二")])])
      let stream = Self.open(world)
      #expect(await stream.shapes(1) == ["list[user u000 一 / ai a1 二]"])
      stream.close()
    }
  }

  /// 回复中途说的话在 Claude 插入它的位置出现（工具结果之后、接下来的回应之前），正文是入队原文，不是包给模型的渲染文本。
  /// 插入之后 queue 门再报一次同文（吸收后的移除），不影响什么。
  @Test func steerAppearsWhereItWasInsertedWithItsOriginalText() async throws {
    try await mods.withWorld(lines: [base.userMsg("改成圆角", "0001")]) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.response(world, "a1", [Self.toolUse("toolu_1", "Bash", ["command": "rg x", "description": "找按钮"])]),
        Self.queue(world, "顺便换主题色"),
        Self.toolResult(world, "r1", id: "toolu_1", "Button.kt"),
        Self.delivery(world, "q1", rendered: Self.steerRendering("顺便换主题色")),
        Self.queue(world, "顺便换主题色"),
        Self.response(world, "a2", [Self.text("好，一起改。")]),
      ])
      let final = await stream.finalList(5)
      #expect(final.map(ProjectedOpenTests.shape) == [
        "user u000 改成圆角", "ai a1 [Bash 找按钮 ok:Button.kt]", "user q1 顺便换主题色", "ai a2 好，一起改。",
      ])
      stream.close()
    }
  }

  /// 撤回了的那句（queue 门在它还在等着时又报一次）不再拿来配对；来源不是人（unclassified：任务通知、插件排的命令）的插入不显示。
  @Test func withdrawnSteerAndTaskNotificationsDoNotShow() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.queue(world, "算了"),
        Self.queue(world, "算了"),
        Self.delivery(world, "q1", rendered: Self.steerRendering("算了")),
        // 任务通知同样先经 queue 门入队（origin engine），插入时来源是 unclassified：渲染文本里含着它也不配
        Self.queue(world, "<task-notification>done</task-notification>"),
        Self.delivery(world, "q2", rendered: "<task-notification>done</task-notification>", kind: "unclassified"),
        Self.queue(world, "插件排的一句"),
        Self.delivery(world, "q3", rendered: "插件排的一句", kind: "unclassified"),
        Self.userRow(world, "u1", [Self.text("下一句")]),
      ])
      #expect(await stream.shapes(2) == ["list[]", "+user u1 下一句"])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 2)
      stream.close()
    }
  }

  /// 子代理的行、命令的 caveat 说明与斜杠命令那一行都不出条目；Code Mode 的 script_ 结果（调用不在主列表里）不把回复断开。
  /// （打断标记 06 起出提示行，见 `ProjectedBranchesTests`。）
  @Test func rowsThatAreNotShown() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.response(world, "s1", [Self.text("子代理说的")], agentId: "agent-1"),
        Self.userRow(world, door: "command", "m1", [Self.text("<command-name>/model</command-name>\n            <command-message>model</command-message>\n            <command-args></command-args>")]),
        Self.userRow(world, door: "command", "c1", [Self.text("<local-command-caveat>Caveat: …</local-command-caveat>")]),
        Self.response(world, "a1", [Self.text("一")]),
        Self.toolResult(world, "r1", id: "script_1", "{}"),
        Self.response(world, "a2", [Self.text("二")]),
      ])
      #expect(await stream.shapes(3) == ["list[]", "+ai a1 一", "~ai a1 一|二"])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 3)
      stream.close()
    }
  }

  /// 粘贴了图片的那句：Mods 把图片的 data 省略了（只留格式与原长度），文字照常成用户气泡。
  @Test func pastedImageWithOmittedDataShowsItsText() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.userRow(world, "u1", [
          Self.text("[Image #1] 看这张"),
          ["type": "image", "source": ["type": "base64", "media_type": "image/png", "omitted": true, "length": 571_576]],
        ]),
      ])
      #expect(await stream.shapes(2) == ["list[]", "+user u1 [Image #1] 看这张"])
      stream.close()
    }
  }

  /// 同一句插话在一个会话里出现两次：第一次插入后的「移除」不被当成新的入队，第二次照常在原位出现。
  @Test func sameSteerTwiceInOneSession() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.response(world, "a1", [Self.text("一")]),
        Self.queue(world, "继续"),
        Self.delivery(world, "q1", rendered: Self.steerRendering("继续")),
        Self.queue(world, "继续"),
        Self.response(world, "a2", [Self.text("二")]),
        Self.queue(world, "继续"),
        Self.delivery(world, "q2", rendered: Self.steerRendering("继续")),
        Self.queue(world, "继续"),
      ])
      _ = await stream.events(5)
      try await Task.sleep(for: .milliseconds(100))
      #expect(Self.applied(await stream.box.events).map(ProjectedOpenTests.shape) == [
        "ai a1 一", "user q1 继续", "ai a2 二", "user q2 继续",
      ])
      stream.close()
    }
  }

  /// 排队里一句是另一句的一部分（「好」与「好的」）：插入的是哪句就配哪句，不被先入队的短句抢走。
  @Test func steerPairsWithTheTextActuallyInserted() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.queue(world, "好"),
        Self.queue(world, "好的"),
        Self.delivery(world, "q1", rendered: Self.steerRendering("好的")),
        Self.delivery(world, "q2", rendered: Self.steerRendering("好")),
      ])
      _ = await stream.events(3)
      #expect(Self.applied(await stream.box.events).map(ProjectedOpenTests.shape) == ["user q1 好的", "user q2 好"])
      stream.close()
    }
  }

  /// 没赶上插入、成了下一轮开头的那句（prompt 门的用户行、没有 queue 门事件）：之后再插同一句，照常出现。
  @Test func steerThatBecameTheNextTurnIsNotPairedAgain() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.queue(world, "继续"),
        Self.userRow(world, "u1", [Self.text("继续")]),
        Self.response(world, "a1", [Self.text("好")]),
        Self.queue(world, "继续"),
        Self.delivery(world, "q1", rendered: Self.steerRendering("继续")),
      ])
      _ = await stream.events(4)
      try await Task.sleep(for: .milliseconds(100))
      #expect(Self.applied(await stream.box.events).map(ProjectedOpenTests.shape) == [
        "user u1 继续", "ai a1 好", "user q1 继续",
      ])
      stream.close()
    }
  }

  /// 终端换了会话（/clear、/resume）：这条流以 UNAVAILABLE 结束，手机按出错重开（重开 = 重发新会话的整串）。
  @Test func sessionSwitchEndsTheStream() async throws {
    try await mods.withWorld(lines: [base.userMsg("旧会话", "0001")]) { world in
      let stream = Self.open(world)
      _ = await stream.events(1)
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try world.makePidFile(pid: world.base.pid, sid: newSid)
      await world.ingest([world.hello(sid: newSid)])
      #expect(await awaitUntil { stream.ended.value != nil })
      #expect(stream.ended.value?.code == .unavailable)
      #expect(stream.ended.value?.message.hasPrefix("session_switched") == true)
      stream.close()
    }
  }

  /// 旧路不受影响：原样转发的行不进旧 Open 流。
  @Test func oldOpenStreamIgnoresRows() async throws {
    try await mods.withWorld(lines: [base.userMsg("一", "0001")]) { world in
      let old = world.open()
      _ = await old.events(1)
      await world.ingest([Self.response(world, "a1", [Self.text("二")])])
      try await Task.sleep(for: .milliseconds(150))
      #expect(await old.box.count == 1)
      old.close()
    }
  }
}
