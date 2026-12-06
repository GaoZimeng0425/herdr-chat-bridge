import Foundation
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 05、07：仓里这份 omp 探头的真脚本——走真安装器装进沙箱、按 omp 的方式加载（实验台 `omp_probe_harness.mjs`
/// 用假的 pi 驱动），它发出的上报打到真的上报入口、落到 omp 适配器。输入 = omp 的扩展事件（连同会话管理器里新出现的记录）
/// 与「定时器什么时候响」；输出 = 它发出的每一条请求（送到哪、带了什么）与 bridge 那头对上的会话。需要本机的 bun
/// （omp 自己的运行时）。
@Suite(.enabled(if: JSRuntime.bun != nil, "本机没有 bun（omp 的运行时）"))
struct OmpProbeScriptTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path

  let token = "0123456789abcdef0123456789abcdef"

  // MARK: - 夹具

  /// omp 终端（上报过状态）。
  func ompTerm(_ address: String) -> HcJSON {
    [
      "address": .string(address), "state": .string("live"),
      "status": .object(["app": .string("omp"), "state": .string("idle")]),
      "foreground": .object(["name": .string("omp"), "cwd": .string("/tmp")]),
    ]
  }

  /// 一套「bridge」：上报入口 + omp 适配器。
  struct Bridge {
    let endpoint: ModsIngestEndpoint
    let omp: OmpAdapter
  }

  /// fake hc（t2 是 omp 终端）。
  func withHc(_ body: (HcClient) async throws -> Void) async throws {
    let env = ProcessInfo.processInfo.environment.merging([
      "FAKE_SNAPSHOT": String(
        decoding: HcJSON.object(["seq": .number(100), "terminals": .array([ompTerm("t2")])]).encoded(), as: UTF8.self),
    ]) { _, new in new }
    let hc = HcClient(options: .init(
      command: ["/usr/bin/python3", Self.fakeHcPath], env: env,
      heartbeatTimeout: .seconds(10), requestTimeout: .seconds(2)))
    let agents = HcAgentSource(hc: hc, adapters: AdapterRegistry([]))
    await agents.start()
    #expect(await awaitUntil { (try? await hc.request("hello", params: ["generation": 1])) != nil })
    do {
      try await body(hc)
    } catch {
      await agents.stop()
      throw error
    }
    await agents.stop()
  }

  /// 起「bridge」的上报入口，并把入口配置写进装好的探头目录（宿主每次起入口都这么写）。
  func startBridge(hc: HcClient, sandbox: ProbeSandbox) async throws -> Bridge {
    let omp = OmpAdapter(hc: hc, log: { [log = sandbox.log] in log.record($0) })
    let token = self.token
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { [log = sandbox.log] in log.record($0) }, sink: { _ in },
      probes: ["omp": { await omp.ingest($0) }])
    try sandbox.writeEndpoint(port: endpoint.port, token: token)
    return Bridge(endpoint: endpoint, omp: omp)
  }

  /// 装好探头、起 bridge、起实验台。
  func withProbe(
    _ body: (ProbeSandbox, HcClient, Bridge, Harness) async throws -> Void
  ) async throws {
    let sandbox = try ProbeSandbox()
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    try await withHc { hc in
      let bridge = try await startBridge(hc: hc, sandbox: sandbox)
      let harness = try sandbox.makeHarness()
      let ready = await harness.nth("ready", 1)
      #expect(ready != nil, "实验台该起得来")
      do {
        try await body(sandbox, hc, bridge, harness)
      } catch {
        await harness.quit()
        await bridge.endpoint.stop()
        throw error
      }
      await harness.quit()
      await bridge.endpoint.stop()
    }
  }

  func start(_ harness: Harness, term: String? = "t2", sid: String = "s-a", entries: [[String: HcJSON]] = []) {
    var command: [String: HcJSON] = [
      "cmd": .string("start"), "sid": .string(sid), "file": .string("/tmp/\(sid).jsonl"),
    ]
    command["term"] = term.map { .string($0) } ?? .null
    if !entries.isEmpty { command["entries"] = .array(entries.map(HcJSON.object)) }
    harness.send(command)
  }

  /// 发一个 omp 的扩展事件：`payload` 是事件对象；`entries` 先接到这条会话的会话管理器末尾（omp 先记下记录、紧接着发事件）；
  /// `sid` 省略 = 上一次的那条会话。
  func live(
    _ harness: Harness, _ name: String, sid: String? = nil,
    payload: [String: HcJSON] = [:], entries: [[String: HcJSON]] = []
  ) {
    var command: [String: HcJSON] = ["cmd": .string("event"), "name": .string(name)]
    if let sid {
      command["sid"] = .string(sid)
      command["file"] = .string("/tmp/\(sid).jsonl")
    }
    if !payload.isEmpty {
      command["payload"] = .object(payload.merging(["type": .string(name)]) { _, new in new })
    }
    if !entries.isEmpty { command["entries"] = .array(entries.map(HcJSON.object)) }
    harness.send(command)
  }

  /// 一次运行结束（agent_end）：omp 带上这次运行的 AI 记录，探头把它给最后一条的结束原因原样报上去。
  func runEnd(_ harness: Harness, lastStop: String = "stop") {
    live(harness, "agent_end", payload: [
      "messages": .array([.object(["role": .string("assistant"), "stopReason": .string(lastStop)])]),
    ])
  }

  func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", sourceLine: Int = #line) {
    #expect(
      actual == expected, "\(message)实际：\(actual)\n期望：\(expected)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  /// omp 会话管理器里的一条记录（与会话文件里的一行同形）。
  func entry(_ id: String, _ type: String, parent: String? = nil, _ fields: [String: HcJSON] = [:]) -> [String: HcJSON] {
    [
      "id": .string(id), "parentId": parent.map(HcJSON.string) ?? .null, "type": .string(type),
      "timestamp": .string("2026-12-06T10:00:00.000Z"),
    ].merging(fields) { _, new in new }
  }

  func message(_ role: String, _ content: [HcJSON], _ fields: [String: HcJSON] = [:]) -> [String: HcJSON] {
    ["message": .object(["role": .string(role), "content": .array(content)].merging(fields) { _, new in new })]
  }

  func text(_ value: String) -> HcJSON { .object(["type": .string("text"), "text": .string(value)]) }

  func block(_ type: String, index: Int, _ delta: String) -> [String: HcJSON] {
    ["assistantMessageEvent": .object([
      "type": .string("\(type)_delta"), "contentIndex": .number(Double(index)), "delta": .string(delta),
    ])]
  }

  /// 一条实时上报里带的条目。
  func postedItems(_ posted: [String: HcJSON]?) -> [[String: HcJSON]] {
    (posted?["items"]?.array ?? []).compactMap(\.object)
  }

  /// 到目前为止它发出的全部实时条目（按先后，跨上报）。
  func liveItems(_ harness: Harness) -> [[String: HcJSON]] {
    harness.all("posted").filter { $0["ev"]?.string == "live" }.flatMap(postedItems)
  }

  /// 等它发出的实时条目够 n 条再交出全部；一直不够 = nil。
  func items(_ harness: Harness, _ n: Int) async -> [[String: HcJSON]]? {
    let enough = await awaitUntil { self.liveItems(harness).count >= n }
    return enough ? liveItems(harness) : nil
  }

  /// 等一小会儿（让迟到的请求有机会发出来）再数它一共发了几条请求。
  func postsAfterSettling(_ harness: Harness) async -> Int {
    try? await Task.sleep(for: .milliseconds(400))
    return harness.all("posted").count
  }

  /// 探头的号「随机前缀-第几次运行」里第几次运行那一段。
  func runNo(_ value: String?) -> String { value.flatMap { $0.split(separator: "-").last.map(String.init) } ?? "-" }

  /// 一条实时条目的形状（比对用）。
  func shape(_ item: [String: HcJSON]) -> String {
    let name = item["ev"]?.string ?? "?"
    let id = item["id"]?.string ?? "-"
    switch name {
    case "delta":
      return "delta \(item["kind"]?.string ?? "?") 块\(item["block"]?.intValue ?? -1)：\(item["text"]?.string ?? "")"
    case "rows":
      let rows = (item["rows"]?.array ?? []).compactMap(\.object).map { row in
        let rowId = row["entry"]?["id"]?.string ?? "?"
        return row["turn"] == nil ? rowId : "\(rowId)@\(runNo(row["run"]?.string))/\(row["turn"]?.intValue ?? -1)"
      }
      return "rows " + rows.joined(separator: " ")
    case "tool_start":
      let command = item["args"]?.object?["command"]?.string ?? ""
      return "tool_start \(id) \(item["name"]?.string ?? "?") 意图=\(item["intent"]?.string ?? "无") 命令=\(command)"
    case "tool_end":
      return "tool_end \(id) 后台=\(item["background"]?.bool == true)"
    case "tool_state":
      return "tool_state \(id) \(item["state"]?.string ?? "?")"
    case "turn_done":
      return "turn_done 结束=\(item["stop"]?.string ?? "")"
    default:
      return name
    }
  }

  func shapes(_ items: [[String: HcJSON]]) -> [String] { items.map(shape) }

  func fire(_ harness: Harness) {
    harness.send(["cmd": .string("fire")])
  }

  func lines(_ sandbox: ProbeSandbox, _ needle: String) -> Int {
    sandbox.log.lines.filter { $0.contains(needle) }.count
  }

  // MARK: - 报到

  /// 会话启动报一声：终端、会话、会话文件、进程号、探头与 omp 的版本都在里面，带口令，bridge 那头对上；
  /// 事件回调不等网络；下一拍排在一个心跳之后。
  @Test func sessionStartChecksInWithEverythingTheBridgeNeeds() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)

      let posted = await harness.nth("posted", 1)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["agent"]?.string == "omp")
      #expect(posted?["ev"]?.string == "hello")
      #expect(posted?["why"]?.string == "start")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(posted?["term"]?.string == "t2")
      #expect(posted?["file"]?.string == "/tmp/s-a.jsonl")
      #expect(posted?["hasToken"]?.bool == true)
      #expect(posted?["probe"]?["name"]?.string == "herdr-chat-bridge")
      #expect(posted?["probe"]?["version"]?.string == "0.2.1")
      #expect(posted?["probe"]?.object?.count == 2, "probe 只报名字与版本，不把整份 probe.json 带上")
      #expect(posted?["agentVersion"]?.string == "19.4.3")
      #expect(posted?["pid"]?.int64 == Int64(harness.pid), "报的是 omp 进程自己的进程号")

      let fired = await harness.nth("fired", 1)
      #expect(fired?["name"]?.string == "session_start")
      #expect(fired?["returned"]?.string == "sync", "事件回调不等网络")
      let timer = await harness.nth("timer", 1)
      #expect(timer?["delay"]?.intValue == 15_000, "下一拍是一个心跳之后")

      let matched = await awaitUntil { await bridge.omp.session(for: "t2")?.sessionId == "s-a" }
      #expect(matched, "bridge 那头对上会话")
      #expect(lines(sandbox, "终端 t2 对上了会话 s-a") == 1)
    }
  }

  /// 心跳 = 同一份报到重发：会话没变，bridge 那头什么都不动，下一拍还是一个心跳之后。
  @Test func aHeartbeatIsTheSameCheckInAgain() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      let before = await bridge.omp.session(for: "t2")

      fire(harness)
      let posted = await harness.nth("posted", 2)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["why"]?.string == "heartbeat")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 15_000)
      let after = await bridge.omp.session(for: "t2")
      #expect(after?.sessionId == before?.sessionId)
      #expect(lines(sandbox, "对上了会话") == 1, "心跳不重复记日志")
    }
  }

  /// 换会话（/new、/resume、fork）立刻报新的会话号；分叉（session_branch）报它切到的那条；在会话树里换节点（session_tree）与
  /// 清上下文会话号不变，也各报一声（branch / 带 clear 的 clear）。回调都不等网络。
  @Test func sessionSwitchesReportTheNewSessionAtOnce() async throws {
    try await withProbe { sandbox, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)

      live(harness, "session_switch", sid: "s-b")
      let switched = await harness.nth("posted", 2)
      #expect(switched?["why"]?.string == "switch")
      #expect(switched?["sid"]?.string == "s-b")
      #expect(switched?["file"]?.string == "/tmp/s-b.jsonl")
      let matched = await awaitUntil { await bridge.omp.session(for: "t2")?.sessionId == "s-b" }
      #expect(matched)
      #expect(lines(sandbox, "会话从 s-a 换成了 s-b") == 1)

      live(harness, "session_branch", sid: "s-c")
      let branched = await harness.nth("posted", 3)
      #expect(branched?["why"]?.string == "branch")
      #expect(branched?["sid"]?.string == "s-c")

      live(harness, "session_tree")
      let navigated = await harness.nth("posted", 4)
      #expect(navigated?["why"]?.string == "branch")
      #expect(navigated?["sid"]?.string == "s-c")
      #expect(navigated?["clear"] == nil)

      live(harness, "session_clear")
      let cleared = await harness.nth("posted", 5)
      #expect(cleared?["why"]?.string == "clear")
      #expect(cleared?["clear"]?.bool == true)
      #expect(cleared?["sid"]?.string == "s-c")
      #expect(lines(sandbox, "会话 s-c 清了上下文") == 1)

      let fired = harness.all("fired")
      #expect(fired.count == 5)
      #expect(fired.allSatisfy { $0["returned"]?.string == "sync" }, "事件回调不等网络：\(fired)")
    }
  }

  // MARK: - 实时（07）

  /// 流式片段：每接到一段就记一条 delta（哪次运行、第几次模型请求、回复里的第几块、正文还是思考），按先后报上来；
  /// 事件回调不等网络。
  @Test func streamedPiecesAreReportedAsTheyArrive() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", payload: block("thinking", index: 0, "想想"))
      live(harness, "message_update", payload: block("text", index: 1, "你好"))
      live(harness, "message_update", payload: block("text", index: 1, "！"))

      let got = await items(harness, 3)
      let pieces = got?.prefix(3) ?? []
      expectEqual(shapes(Array(pieces)), ["delta thinking 块0：想想", "delta text 块1：你好", "delta text 块1：！"])
      let runs = pieces.compactMap { $0["run"]?.string }
      let firstRun = runs.count == 3 && runs.allSatisfy { $0.count > 2 && $0.hasSuffix("-1") }
      #expect(firstRun, "都是第一次运行：\(runs)")
      let seqs = pieces.compactMap { $0["seq"]?.int64 }
      #expect(seqs.count == 3 && seqs == seqs.sorted() && Set(seqs).count == 3, "序号只增不减：\(seqs)")
      let reports = harness.all("posted").filter { $0["ev"]?.string == "live" }
      let addressed = !reports.isEmpty && reports.allSatisfy {
        $0["sid"]?.string == "s-a" && $0["term"]?.string == "t2" && $0["hasToken"]?.bool == true
          && $0["pid"]?.int64 == Int64(harness.pid)
      }
      #expect(addressed, "实时上报带的是这个终端、这条会话、omp 进程自己的进程号，带口令：\(reports)")
      let fired = harness.all("fired")
      let sync = fired.count == 6 && fired.allSatisfy { $0["returned"]?.string == "sync" }
      #expect(sync, "事件回调不等网络：\(fired)")
    }
  }

  /// omp 会话管理器里新出现的记录，在紧跟的那个事件上就报（原样、带 omp 自己的编号；AI 的记录带上它对应的模型请求）；
  /// 探头来之前就在的不报；记录落盘之后才到的片段不报。
  @Test func newSessionEntriesAreReportedOnTheNextEvent() async throws {
    try await withProbe { _, _, _, harness in
      start(harness, entries: [entry("e0", "session")])
      #expect(await harness.nth("posted", 1) != nil)

      // 第一次运行：你说的话在 message_start 时进会话管理器，AI 的记录在 turn_end
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(
        harness, "message_start", payload: message("user", [text("你好")]),
        entries: [entry("e1", "message", parent: "e0", message("user", [text("你好")]))])
      live(harness, "message_end", payload: message("assistant", []))
      live(
        harness, "turn_end",
        entries: [entry("e2", "message", parent: "e1", message("assistant", [text("你好！")], ["stopReason": .string("stop")]))])
      // 迟到的片段：这一轮已经落盘了
      live(harness, "message_update", payload: block("text", index: 0, "迟到的"))
      runEnd(harness)

      // 第二次运行：AI 的记录配不上请求（没见到 message_end）就不带
      live(harness, "agent_start")
      live(harness, "turn_end", entries: [entry("e3", "message", parent: "e2", message("assistant", [text("又一句")]))])
      runEnd(harness, lastStop: "aborted")

      let got = await items(harness, 5)
      expectEqual(
        shapes(got ?? []),
        ["rows e1", "rows e2@1/0", "turn_done 结束=stop", "rows e3", "turn_done 结束=aborted"])
      let second = got?.dropFirst().first
      #expect(second?["rows"]?.array?.first?["entry"]?["message"]?["content"]?.array?.first?["text"]?.string == "你好！", "记录原样")
      #expect(second?["rows"]?.array?.first?["run"]?.string?.hasSuffix("-1") == true)
      _ = await postsAfterSettling(harness)
      expectEqual(liveItems(harness).count, 5, "迟到的片段不另发")
    }
  }

  /// 工具调用开始跑时报 tool_start（意图与入参带上）、返回时报 tool_end；后台调用（task 一类）调用先返回、事情还在跑，
  /// 等它的进度说到结束再报 tool_state，同样的进度不重复报。
  @Test func toolCallsAreReportedWhenTheyStartAndWhenTheyReturn() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_end", payload: message("assistant", []))

      // 带工具调用的 AI 记录在 tool_execution_start 时已经在会话管理器里
      let call = HcJSON.object(["type": .string("toolCall"), "id": .string("c1"), "name": .string("bash")])
      live(
        harness, "tool_execution_start",
        payload: [
          "toolCallId": .string("c1"), "toolName": .string("bash"), "intent": .string("看一眼目录"),
          "args": .object(["command": .string("ls")]),
        ],
        entries: [entry("e2", "message", parent: nil, message("assistant", [call], ["stopReason": .string("toolUse")]))])
      live(
        harness, "tool_execution_end",
        payload: [
          "toolCallId": .string("c1"), "toolName": .string("bash"), "isError": .bool(false),
          "result": .object(["content": .array([text("a\nb")])]),
        ],
        entries: [
          entry("e3", "message", parent: "e2", message("toolResult", [text("a\nb")], ["toolCallId": .string("c1")])),
        ])

      // 子代理是后台调用：调用返回了、事情还在跑
      let running = HcJSON.object(["details": .object(["async": .object(["state": .string("running")])])])
      live(
        harness, "tool_execution_end",
        payload: ["toolCallId": .string("c2"), "toolName": .string("task"), "isError": .bool(false), "result": running],
        entries: [
          entry("e4", "message", parent: "e3", message("toolResult", [text("")], ["toolCallId": .string("c2")])),
        ])
      live(harness, "tool_execution_update", payload: ["toolCallId": .string("c2"), "toolName": .string("task"), "partialResult": running])
      live(
        harness, "tool_execution_update",
        payload: [
          "toolCallId": .string("c2"), "toolName": .string("task"),
          "partialResult": .object(["details": .object(["async": .object(["state": .string("completed")])])]),
        ])
      live(
        harness, "tool_execution_update",
        payload: [
          "toolCallId": .string("c2"), "toolName": .string("task"),
          "partialResult": .object(["details": .object(["async": .object(["state": .string("completed")])])]),
        ])

      let got = await items(harness, 7)
      expectEqual(
        shapes(got ?? []),
        [
          "tool_start c1 bash 意图=看一眼目录 命令=ls", "rows e2@1/0", "tool_end c1 后台=false", "rows e3",
          "tool_end c2 后台=true", "rows e4", "tool_state c2 completed",
        ])
      _ = await postsAfterSettling(harness)
      expectEqual(liveItems(harness).count, 7, "同样的进度不重复报")
    }
  }

  /// omp 里的先后（omp 19.4.5）：一条消息的记录比它自己的 message_end 晚一步才进会话管理器，探头在某个事件的回调里对账，
  /// 看到的是这个事件之前记下的。你那句话的开始 / 结束紧挨着来、那时它还没进去；紧接着是回复的开始——要在这儿就报上去
  /// （赶在第一段片段之前），手机上的「发送中」占位才撤得掉。真机核验抓到的：原先没订「消息开始」，片段那条热路径又不对
  /// 会话管理器，这句话要等这一轮的 AI 记录落盘才看得到（实测占位挂了 7 秒）。
  @Test func aSentMessageLandsBeforeTheFirstPieceOfTheReply() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_start", payload: message("user", [text("你好")]))
      live(harness, "message_end", payload: message("user", [text("你好")]))
      // 回复开始（第一段片段之前）：到这个事件才看得到你那句话的记录
      live(
        harness, "message_start", payload: message("assistant", []),
        entries: [entry("e1", "message", parent: nil, message("user", [text("你好")]))])
      live(harness, "message_update", payload: block("thinking", index: 0, "想想"))
      let got = await items(harness, 2) ?? []
      expectEqual(shapes(Array(got.prefix(2))), ["rows e1", "delta thinking 块0：想想"])
    }
  }

  /// 只认主会话：子代理的会话（task 起的）自己的启动不报、它的事件也不报，哪怕它们与主会话的事件送到同一个扩展。
  @Test func onlyTheMainSessionIsReported() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)

      live(harness, "session_start", sid: "sub-1")
      live(harness, "turn_start", sid: "sub-1", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", sid: "sub-1", payload: block("text", index: 0, "子代理的话"))
      live(harness, "agent_end", sid: "sub-1")
      #expect(await harness.nth("fired", 5) != nil)
      _ = await postsAfterSettling(harness)
      expectEqual(harness.all("posted").count, 1, "子代理会话的启动与事件都不报")
      #expect(await bridge.omp.session(for: "t2")?.sessionId == "s-a")

      live(harness, "turn_start", sid: "s-a", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", sid: "s-a", payload: block("text", index: 0, "主会话的话"))
      let got = await items(harness, 1)
      expectEqual(shapes(got ?? []), ["delta text 块0：主会话的话"])
    }
  }

  /// 一个请求还在路上时接着发生的事排在它后面，按先后成一批发出（先进先出，不插队）。
  @Test func piecesThatArriveWhileAReportIsInOutAreSentTogether() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)

      harness.send(["cmd": .string("hold")])
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", payload: block("text", index: 0, "你"))
      live(harness, "message_update", payload: block("text", index: 0, "好"))
      live(harness, "message_update", payload: block("text", index: 0, "！"))
      #expect(await harness.nth("fired", 5) != nil)
      // 第一个请求已经出去了（在门口等着），后两段排在它后面
      expectEqual(harness.all("posted").count, 1)
      harness.send(["cmd": .string("release")])
      let second = await harness.nth("posted", 2)
      #expect(second?["ev"]?.string == "live")
      expectEqual(shapes(postedItems(second)), ["delta text 块0：你"])
      let third = await harness.nth("posted", 3)
      expectEqual(shapes(postedItems(third)), ["delta text 块0：好", "delta text 块0：！"])
    }
  }

  /// bridge 重启后它那边是空的：实时上报先被回「先不认」（409），探头补一声报到再把这批原样送一遍，不丢。
  @Test func aReportTheBridgeHasNotMatchedYetIsSentAgainAfterACheckIn() async throws {
    try await withProbe { sandbox, hc, first, harness in
      start(harness)
      #expect(await harness.nth("posted", 1)?["status"]?.intValue == 200)
      await first.endpoint.stop()

      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", payload: block("text", index: 0, "接着说"))
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000)

      // bridge 起来了（新端口、配置被重写、它那边是空的）
      let second = try await startBridge(hc: hc, sandbox: sandbox)
      fire(harness)
      let hello = await harness.nth("posted", 3)
      #expect(hello?["why"]?.string == "retry")
      #expect(hello?["status"]?.intValue == 200)
      let report = await harness.nth("posted", 4)
      #expect(report?["ev"]?.string == "live")
      #expect(report?["status"]?.intValue == 200)
      expectEqual(shapes(postedItems(report)), ["delta text 块0：接着说"])
      #expect(await harness.nth("timer", 3)?["delay"]?.intValue == 15_000, "送到之后回到心跳的节奏")
      _ = await postsAfterSettling(harness)
      expectEqual(harness.all("posted").count, 4)
      await second.endpoint.stop()
    }
  }

  /// bridge 收不了这一份（太大 413、认不出 422）：丢掉，不重发——不然一份永远收不了的上报会把后面全堵住。
  @Test func aReportTheBridgeCannotTakeIsDroppedNotRetried() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      harness.send(["cmd": .string("answer"), "status": .number(422)])
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", payload: block("text", index: 0, "这一份丢了"))
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 422)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 15_000, "丢掉之后不早点重试")
      harness.send(["cmd": .string("answer"), "status": .null])

      live(harness, "message_update", payload: block("text", index: 0, "后来的"))
      let got = await items(harness, 2)
      expectEqual(shapes(got ?? []).last, "delta text 块0：后来的")
      #expect(got?.last?["seq"]?.int64 == 2, "丢掉的那条不再重发，序号接着走")
    }
  }

  /// bridge 不在的时候换了会话：旧会话攒下的进行中内容排在换会话的报到之前。bridge 回来后探头先报一声到（现在是新会话），
  /// 旧会话的那批它不认——补一次报到再送，还不认就丢掉：旧会话的内容不会出现在新会话里，也不会一直堵着队列。
  @Test func piecesOfTheOldSessionLeftOverFromAnOutageAreDropped() async throws {
    try await withProbe { sandbox, hc, first, harness in
      start(harness)
      #expect(await harness.nth("posted", 1)?["status"]?.intValue == 200)
      await first.endpoint.stop()

      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_update", payload: block("text", index: 0, "旧会话的话"))
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000)
      live(harness, "session_switch", sid: "s-b")
      #expect(await harness.nth("posted", 3)?["status"]?.intValue == 0)

      let second = try await startBridge(hc: hc, sandbox: sandbox)
      fire(harness)
      #expect(await harness.nth("posted", 8) != nil)
      let tail = harness.all("posted").dropFirst(3)
      expectEqual(tail.map { $0["status"]?.intValue }, [200, 409, 200, 409, 200])
      expectEqual(tail.map { $0["why"]?.string ?? $0["ev"]?.string }, ["retry", "live", "retry", "live", "switch"])
      _ = await postsAfterSettling(harness)
      expectEqual(harness.all("posted").count, 8, "丢掉之后不再纠缠")
      let matched = await awaitUntil { await second.omp.session(for: "t2")?.sessionId == "s-b" }
      #expect(matched)
      await second.endpoint.stop()
    }
  }

  /// 单个字段有上限：工具的入参与结果截到 8192 字、被截的字段列在 cut 里；AI 的正文给得宽（20 万字）；一条记录压过字段
  /// 还太大就只留词典读的那几个字段。很大的工具结果不会把上报撑大。
  @Test func oversizedFieldsAreCutAndMarked() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      live(harness, "message_end", payload: message("assistant", []))
      let long = String(repeating: "x", count: 20_000)
      live(
        harness, "tool_execution_start",
        payload: [
          "toolCallId": .string("c1"), "toolName": .string("bash"), "args": .object(["command": .string(long)]),
        ])
      let many = (0..<40).map { _ in text(long) }
      live(harness, "turn_end", entries: [
        entry(
          "e2", "message", parent: nil,
          message("assistant", [text(String(repeating: "字", count: 20_000))], ["stopReason": .string("stop")])),
        entry(
          "e3", "message", parent: "e2",
          message("toolResult", [text(long)], ["toolCallId": .string("c1"), "usage": .object(["detail": .string(long)])])),
        entry("e4", "message", parent: "e3", message("toolResult", many, ["toolCallId": .string("c2")])),
      ])
      live(harness, "turn_end", entries: [
        entry("e5", "message", parent: "e4", message("assistant", [text(String(repeating: "答", count: 250_000))])),
      ])

      let got = await items(harness, 3)
      let sent = got?.prefix(3) ?? []
      expectEqual(
        shapes(Array(sent)),
        ["tool_start c1 bash 意图=无 命令=" + long.prefix(8192), "rows e2@1/0 e3 e4", "rows e5"])
      #expect(sent.first?["args"]?["command"]?.string?.count == 8192, "工具入参截到上限")
      let rows = (sent.dropFirst().first?["rows"]?.array ?? []).compactMap(\.object)
      try #require(rows.count == 3)
      #expect(rows[0]["entry"]?["message"]?["content"]?.array?.first?["text"]?.string?.count == 20_000, "AI 的正文两万字原样")
      #expect(rows[0]["cut"] == nil)
      let cut = rows[1]["cut"]?.array?.compactMap(\.string).sorted()
      expectEqual(cut, [".message.content[0].text", ".message.usage.detail"])
      #expect(rows[1]["entry"]?["message"]?["content"]?.array?.first?["text"]?.string?.count == 8192)
      let slim = rows[2]["entry"]?.object ?? [:]
      expectEqual(slim.keys.sorted(), ["id", "message", "parentId", "timestamp", "type"])
      expectEqual((slim["message"]?.object ?? [:]).keys.sorted(), ["content", "role", "toolCallId"])
      expectEqual(slim["message"]?["content"]?.array?.count, 16)
      let slimCut = rows[2]["cut"]?.array?.compactMap(\.string).sorted()
      expectEqual(slimCut, [".message.content（只留了前 16 块）", "（整条太大，只留了会话内容的字段）"])
      // AI 的正文也有个底：20 万字
      let answer = (sent.last?["rows"]?.array ?? []).compactMap(\.object).first ?? [:]
      #expect(answer["entry"]?["message"]?["content"]?.array?.first?["text"]?.string?.count == 200_000)
      expectEqual(answer["cut"]?.array?.compactMap(\.string), [".message.content[0].text"])
      let widest = harness.all("posted").map { $0["bytes"]?.intValue ?? 0 }.max() ?? 0
      #expect(widest < 300_000, "原样发的话最大的一份有 86 万字；实际最大的请求体：\(widest)")
    }
  }

  /// 一次事件上落了很多条记录：分开几份 rows 条目报（每份最多 4 条），一份上报不会太大。
  @Test func manyNewRowsAreReportedInSeveralItems() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      let rows = (1...9).map { index in
        entry(
          "e\(index)", "message", parent: index == 1 ? nil : "e\(index - 1)",
          message("toolResult", [text("结果 \(index)")], ["toolCallId": .string("c\(index)")]))
      }
      live(harness, "turn_end", entries: rows)
      let got = await items(harness, 3)
      expectEqual(shapes(got ?? []), ["rows e1 e2 e3 e4", "rows e5 e6 e7 e8", "rows e9"])
    }
  }

  /// 一次运行的结束原因取 omp 给最后一条 AI 记录的；后面没给的那条不算。
  @Test func theStopReasonOfARunIsTheLastOneOmpWrote() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_end", payload: ["messages": .array([
        .object(["role": .string("assistant"), "stopReason": .string("aborted")]),
        .object(["role": .string("assistant")]),
      ])])
      let got = await items(harness, 1)
      expectEqual(shapes(got ?? []), ["turn_done 结束=aborted"])
    }
  }

  /// bridge 长时间不在：攒的片段超过上限（4000）后丢最旧的；之后落盘的记录、一轮结束照常报上去，不会因为丢片段被连带丢掉
  /// （发完一批按身份从队列里摘，不按条数——发送的途中队列被动过）。路上那一条照常送到。
  @Test func aLongOutageTrimsOldPiecesWithoutLosingLandedRows() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      harness.send(["cmd": .string("hold")])
      live(harness, "agent_start")
      live(harness, "turn_start", payload: ["turnIndex": .number(0)])
      // 这一条在路上（被攥着）；后面攒过上限
      live(harness, "message_update", payload: block("text", index: 1, "路上"))
      for _ in 0..<(4000 + 5) { live(harness, "message_update", payload: block("text", index: 1, "字")) }
      live(harness, "message_end", payload: message("assistant", []))
      live(
        harness, "turn_end",
        entries: [entry("e2", "message", parent: nil, message("assistant", [text("落盘的那句")]))])
      runEnd(harness)
      let fed = await awaitUntil { harness.all("fired").count >= 4000 + 11 }
      #expect(fed, "实验台把这些事件都发给了探头：\(harness.all("fired").count)")

      harness.send(["cmd": .string("release")])
      #expect(await harness.nth("posted", 3) != nil)
      _ = await postsAfterSettling(harness)
      let sent = harness.all("posted").filter { $0["ev"]?.string == "live" }
      expectEqual(sent.count, 2, "路上那一条一份，其余的凑成一份")
      guard sent.count == 2 else { return }
      expectEqual(shapes(postedItems(sent[0])), ["delta text 块1：路上"])
      let rest = postedItems(sent[1])
      expectEqual(shapes(Array(rest.suffix(2))), ["rows e2@1/0", "turn_done 结束=stop"], "落盘的记录与一轮结束没被连带丢掉")
      let delivered = sent.flatMap(postedItems)
      expectEqual(delivered.filter { $0["ev"]?.string == "delta" }.count, 4000 + 1, "路上那一条 + 留下的最近 4000 条")
      let seqs = delivered.compactMap { $0["seq"]?.int64 }
      #expect(seqs == seqs.sorted() && Set(seqs).count == seqs.count, "按先后、没有重发：首 \(seqs.first ?? -1) 末 \(seqs.last ?? -1)")
    }
  }

  /// 不在 hc 终端里（环境里没有终端号）：什么都不发，按「没送到」的节奏再看（间隔逐次加倍）。
  @Test func withoutATerminalIdNothingIsSent() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness, term: nil)
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 2_000)

      fire(harness)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 4_000)
      #expect(harness.all("posted").isEmpty, "没有终端号就不报")
      #expect(await bridge.omp.session(for: "t2") == nil)
    }
  }

  /// 这一声没被 bridge 认下（409：认不出终端）：探头当它没送到，早点再报。
  @Test func aDroppedCheckInIsRetriedSoon() async throws {
    try await withProbe { _, _, _, harness in
      start(harness, term: "t9")
      let posted = await harness.nth("posted", 1)
      #expect(posted?["status"]?.intValue == 409)
      #expect(await harness.nth("timer", 1)?["delay"]?.intValue == 2_000, "没被认下：早点再报")
    }
  }

  /// bridge 不在：连不上就早点再试（间隔逐次加倍、封顶一个心跳）；bridge 重启后换了端口、重写了配置，
  /// 下一声靠重读配置找到它，开着的会话靠这一声重新对上——不用人管。
  @Test func aFailedSendIsRetriedSoonAndFindsTheRestartedBridge() async throws {
    try await withProbe { sandbox, hc, first, harness in
      start(harness)
      #expect(await harness.nth("posted", 1)?["status"]?.intValue == 200)

      // bridge 停了
      await first.endpoint.stop()
      fire(harness)
      #expect(await harness.nth("posted", 2)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 2)?["delay"]?.intValue == 2_000)
      fire(harness)
      #expect(await harness.nth("posted", 3)?["status"]?.intValue == 0)
      #expect(await harness.nth("timer", 3)?["delay"]?.intValue == 4_000)

      // bridge 起来了（新端口，配置被重写；它那边是空的）
      let second = try await startBridge(hc: hc, sandbox: sandbox)
      fire(harness)
      let posted = await harness.nth("posted", 4)
      #expect(posted?["status"]?.intValue == 200)
      #expect(posted?["why"]?.string == "retry")
      #expect(posted?["sid"]?.string == "s-a")
      #expect(await harness.nth("timer", 4)?["delay"]?.intValue == 15_000, "送到之后回到心跳的节奏")
      let matched = await awaitUntil { await second.omp.session(for: "t2")?.sessionId == "s-a" }
      #expect(matched, "bridge 重启后靠这一声重新对上")
      await second.endpoint.stop()
    }
  }
}
