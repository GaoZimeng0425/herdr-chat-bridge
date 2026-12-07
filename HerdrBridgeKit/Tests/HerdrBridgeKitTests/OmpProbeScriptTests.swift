import Foundation
import HerdrBridgeKitProto
import Testing
@testable import HerdrBridgeKit

/// agent-adapters 05、07、08、09：仓里这份 omp 探头的真脚本——走真安装器装进沙箱、按 omp 的方式加载（实验台 `omp_probe_harness.mjs`
/// 用假的 pi 驱动），它发出的上报打到真的上报入口、落到 omp 适配器。输入 = omp 的扩展事件（连同会话管理器里新出现的记录）、
/// omp 的待审批清单与「定时器什么时候响」；输出 = 它发出的每一条请求（送到哪、带了什么）、它替手机答了 omp 的哪条审批，
/// 以及 bridge 那头对上的会话与挂着的确认卡。需要本机的 bun（omp 自己的运行时）。
@Suite(.enabled(if: JSRuntime.bun != nil, "本机没有 bun（omp 的运行时）"))
struct OmpProbeScriptTests {

  static let fakeHcPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_hc.py").path

  let token = "0123456789abcdef0123456789abcdef"

  // MARK: - 夹具

  /// omp 终端（上报过状态；`status` 缺省是空闲）。
  func ompTerm(_ address: String, status: [String: HcJSON] = ["app": .string("omp"), "state": .string("idle")]) -> HcJSON {
    [
      "address": .string(address), "state": .string("live"),
      "status": .object(status),
      "foreground": .object(["name": .string("omp"), "cwd": .string("/tmp")]),
    ]
  }

  /// 一套「bridge」：上报入口 + omp 适配器 + 挂起审批表（omp 的审批挂在这里等手机的作答）。
  struct Bridge {
    let endpoint: ModsIngestEndpoint
    let omp: OmpAdapter
    let approvals: PendingApprovals
  }

  /// fake hc（缺省 t2 是 omp 终端、空闲）。`env` 并进它的环境（09 的用例记下 bridge 发的键）；`reqLog` 交给账本的路径。
  func withHc(
    terminals: [HcJSON] = [], env extra: [String: String] = [:], reqLog: URL? = nil,
    _ body: (HcClient) async throws -> Void
  ) async throws {
    var fake: [String: String] = [
      "FAKE_SNAPSHOT": String(
        decoding: HcJSON.object([
          "seq": .number(100), "terminals": .array(terminals.isEmpty ? [ompTerm("t2")] : terminals),
        ]).encoded(), as: UTF8.self),
    ]
    if let reqLog { fake["FAKE_REQ_LOG"] = reqLog.path }
    let env = ProcessInfo.processInfo.environment.merging(fake) { _, new in new }.merging(extra) { _, new in new }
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
    // 与宿主一样：omp 的审批挂到挂起审批表上（手机作答经它交回）
    let approvals = PendingApprovals(options: .init(log: { [log = sandbox.log] in log.record($0) }))
    await omp.setApprovals(approvals)
    let token = self.token
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { [log = sandbox.log] in log.record($0) }, sink: { _ in },
      probes: ["omp": { await omp.ingest($0) }])
    try sandbox.writeEndpoint(port: endpoint.port, token: token)
    return Bridge(endpoint: endpoint, omp: omp, approvals: approvals)
  }

  /// 装好探头、起 bridge、起实验台。
  func withProbe(
    terminals: [HcJSON] = [], env: [String: String] = [:], reqLog: URL? = nil,
    _ body: (ProbeSandbox, HcClient, Bridge, Harness) async throws -> Void
  ) async throws {
    let sandbox = try ProbeSandbox()
    let outcome = try await sandbox.installer.ensureInstalled()
    #expect(outcome == .installed)
    try await withHc(terminals: terminals, env: env, reqLog: reqLog) { hc in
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
      #expect(posted?["probe"]?["version"]?.string == "0.4.0")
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

  // MARK: - 审批（agent-adapters 08）

  /// omp 的待审批清单里的一条（照 omp 19.4.5 的 `tool_approval_requested` 事件）。`aborted` = 这次调用的打断信号已经触发。
  func pendingApproval(
    id: String, tool: String = "bash", answerable: Bool = true, aborted: Bool = false
  ) -> [String: HcJSON] {
    [
      "type": .string("tool_approval_requested"), "approvalId": .string(id), "toolCallId": .string("toolu_bench_1"),
      "toolName": .string(tool), "approvalMode": .string("always-ask"),
      "prompt": .object([
        "full": .string("Allow tool: \(tool)\nCommand: echo bench-ok"),
        "compact": .string("Allow tool: \(tool)\nCommand: echo bench-ok"),
        "session": .string("Approve bash for this session"),
      ]),
      "safetyChecks": .bool(false), "answerable": .bool(answerable), "aborted": .bool(aborted),
    ]
  }

  /// omp 的待审批清单换成这些（探头下次看时看到的就是它们）。
  func approvals(_ harness: Harness, _ list: [[String: HcJSON]]) {
    harness.send(["cmd": .string("approvals"), "list": .array(list.map(HcJSON.object))])
  }

  /// 让探头「看一眼待审批清单」的间隔定时器现在响一次。
  func tick(_ harness: Harness) { harness.send(["cmd": .string("tick")]) }

  /// 等一小会儿（让迟到的请求有机会发出来）再数某种观察有几条。
  func count(_ harness: Harness, _ out: String, after milliseconds: Int = 400) async -> Int {
    try? await Task.sleep(for: .milliseconds(milliseconds))
    return harness.all(out).count
  }

  /// 手机批准（allow = true）或拒绝这条审批：照 bridge 里的路子答挂起审批表。
  func answer(_ bridge: Bridge, _ id: String, allow: Bool) async throws {
    try await bridge.approvals.answer(
      terminal: "t2", requestId: id, answer: .permission(.with { $0.allow = allow }))
  }

  /// 它发出的某种上报（按 ev）的全部观察（有了回话才记的那一种），按先后。
  func posts(_ harness: Harness, ev: String) -> [[String: HcJSON]] {
    harness.all("posted").filter { $0["ev"]?.string == ev }
  }

  /// 等到它发出的某种上报（按 ev）至少有一条，交出这些观察；一直不来 = nil。
  func posted(_ harness: Harness, ev: String) async -> [[String: HcJSON]]? {
    let enough = await awaitUntil { !self.posts(harness, ev: ev).isEmpty }
    return enough ? posts(harness, ev: ev) : nil
  }

  /// 等一小会儿再交出它到现在发出的每种上报各几条（按 ev 数）。
  func postedEvs(_ harness: Harness) async -> [String: Int] {
    try? await Task.sleep(for: .milliseconds(400))
    var counts: [String: Int] = [:]
    for post in harness.all("posted") { counts[post["ev"]?.string ?? "?", default: 0] += 1 }
    return counts
  }

  let firstApproval = "c497f86c-97f3-435f-8655-5be8e4529edf"

  /// 一轮运行期间 omp 要审批一次工具调用：探头把这条审批挂在上报入口上（终端、会话、审批号、工具调用号、工具名、omp 写的提示），
  /// 请求一直挂着等；手机批准 → bridge 回话，探头替手机告诉 omp「批准这一次」，再回报 omp 收下了。
  /// 看待审批清单这件事一轮开始才开始、一轮结束就停（空闲时探头不看）。
  @Test func anApprovalDuringARunIsHeldUntilThePhoneAnswers() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      #expect(await count(harness, "watch") == 0, "空闲时不看 omp 的待审批清单")

      live(harness, "agent_start")
      expectEqual(await harness.nth("watch", 1)?["delay"]?.intValue, 250, "一轮开始：开始看")

      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      let held = await harness.nth("held", 1)
      #expect(held?["ev"]?.string == "approval")
      #expect(held?["term"]?.string == "t2")
      #expect(held?["sid"]?.string == "s-a")
      #expect(held?["pid"]?.int64 == Int64(harness.pid))
      #expect(held?["id"]?.string == firstApproval)
      #expect(held?["call"]?.string == "toolu_bench_1")
      #expect(held?["tool"]?.string == "bash")
      #expect(held?["prompt"]?.string == "Allow tool: bash\nCommand: echo bench-ok")
      #expect(held?["hasToken"]?.bool == true)
      #expect(await count(harness, "replied") == 0, "手机的作答还没到：请求一直挂着")
      #expect(await count(harness, "resolved", after: 200) == 0, "没答过 omp")
      #expect(await bridge.approvals.pendingSince(terminal: "t2") != nil, "bridge 那头挂着一张确认卡")

      try await answer(bridge, firstApproval, allow: true)
      let resolved = await harness.nth("resolved", 1)
      #expect(resolved?["id"]?.string == firstApproval)
      #expect(resolved?["answer"]?.string == "once", "手机批准 = 批准这一次")
      #expect(resolved?["ok"]?.bool == true)
      // posted 是有了回话才记：第 1 条报到、第 2 条是那条挂着的审批请求自己（回了话）、第 3 条是回报
      let result = await harness.nth("posted", 3)
      #expect(result?["ev"]?.string == "approval_result")
      #expect(result?["ok"]?.bool == true, "回报 omp 收下了")

      runEnd(harness)
      #expect(await harness.nth("unwatch", 1) != nil, "一轮结束：不看了")
    }
  }

  /// 手机拒绝 → 探头告诉 omp「拒绝」：这次调用被拒绝，不是整轮被打断。
  @Test func thePhonesDenyIsPassedToOmpAsDeny() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)

      try await answer(bridge, firstApproval, allow: false)
      let resolved = await harness.nth("resolved", 1)
      #expect(resolved?["answer"]?.string == "deny")
      #expect(resolved?["ok"]?.bool == true)
    }
  }

  /// omp 说手机的作答没生效（这次审批已经不在了——两头同时答、Mac 那边先到一步）：如实回报，不替 omp 认下别的。
  @Test func anAnswerOmpRefusesIsReportedAsNotTaken() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      // Mac 那边恰好在同一刻答了：omp 的清单里这条没了，但探头还没来得及看（下一次看在 250 毫秒之后），手机的作答已经到了
      approvals(harness, [])

      try await answer(bridge, firstApproval, allow: true)
      let resolved = await harness.nth("resolved", 1)
      #expect(resolved?["answer"]?.string == "once")
      #expect(resolved?["ok"]?.bool == false, "omp 说这次审批已经不在了")
      let result = await posted(harness, ev: "approval_result")
      #expect(result?.first?["ok"]?.bool == false, "如实回报：没生效")
    }
  }

  /// 在 Mac 上答了（omp 的待审批清单里这条没了）：探头报一声「这条审批在 omp 那头结束了」；挂着的那条请求**由 bridge 放走**
  /// （它认下时报备时回一份空话），探头不自己先收——先收的话 bridge 那头看到的是「探头走了、作答交不回去」，卡要等报备到了
  /// 才撤，中间手机的作答会白报一次没送达。没替手机答过 omp。这一轮被打断带走的，报的时候带上 aborted。
  @Test func anApprovalEndedInOmpIsReportedAsGone() async throws {
    for aborted in [false, true] {
      try await withProbe { _, _, _, harness in
        start(harness)
        #expect(await harness.nth("posted", 1) != nil)
        live(harness, "agent_start")
        approvals(harness, [pendingApproval(id: firstApproval)])
        tick(harness)
        #expect(await harness.nth("held", 1) != nil)
        if aborted { harness.send(["cmd": .string("abort"), "id": .string(firstApproval)]) }

        approvals(harness, [])
        tick(harness)
        let gone = await posted(harness, ev: "approval_gone")
        #expect(gone?.count == 1, "aborted=\(aborted)")
        #expect(gone?.first?["id"]?.string == firstApproval)
        #expect(gone?.first?["aborted"]?.bool == aborted, "aborted=\(aborted)：是不是这一轮被打断带走的")
        #expect(gone?.first?["sid"]?.string == "s-a")
        #expect(gone?.first?["hasToken"]?.bool == true)
        #expect(await count(harness, "resolved") == 0, "没替手机答过 omp")

        let released = await harness.nth("replied", 1)
        #expect(released?["id"]?.string == firstApproval, "\(String(describing: released))")
        #expect(released?["body"]?.object?.isEmpty == true, "放走时回的是空话：\(String(describing: released))")
        #expect(await count(harness, "aborted", after: 800) == 0, "bridge 放走了，探头不自己收：\(harness.all("aborted"))")
      }
    }
  }

  /// 报备没送到 bridge（它不在）：挂着的那条请求它放不了，探头先等一下（2 秒的兜底定时器），到点自己收走——不然这条请求一直挂着。
  @Test func aHeldRequestTheBridgeNeverLetsGoIsTakenBackLater() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)

      // 这条审批在 omp 那头结束了，但报备发不出去
      harness.send(["cmd": .string("answer"), "ev": .string("approval_gone"), "status": .number(0)])
      approvals(harness, [])
      tick(harness)
      #expect(await posted(harness, ev: "approval_gone")?.first?["status"]?.intValue == 0)
      #expect(harness.all("timer").contains { $0["delay"]?.intValue == 2000 }, "排了 2 秒后自己收走的兜底：\(harness.all("timer"))")
      #expect(await count(harness, "aborted", after: 800) == 0, "先等 bridge 放：\(harness.all("aborted"))")

      harness.send(["cmd": .string("fire")])
      let retracted = await harness.nth("aborted", 1)
      #expect(retracted?["id"]?.string == firstApproval, "到点自己收走：\(String(describing: retracted))")
    }
  }

  /// bridge 那头先把卡撤了（没经手机：hc 说离开了「需要你」）、omp 其实还在等：bridge 回一份空话，探头什么都不告诉 omp；
  /// 下次看清单它还挂着，就再挂一次——手机上卡重新出现。
  @Test func anEmptyReplyMakesTheProbeDoNothingAndAHeldRequestComesBack() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      #expect(await bridge.approvals.pendingSince(terminal: "t2") != nil)

      await bridge.approvals.end(terminal: "t2", requestId: firstApproval, outcome: .answeredElsewhere)
      #expect(await harness.nth("replied", 1) != nil)
      let counts = await postedEvs(harness)
      #expect(await count(harness, "resolved") == 0, "空话：不替手机答 omp")
      #expect(counts["approval_result"] == nil, "也没有回报")
      #expect(await bridge.approvals.pendingSince(terminal: "t2") == nil)

      tick(harness)
      #expect(await harness.nth("held", 2) != nil, "omp 那头还在等：再挂一次")
      _ = await awaitUntil { await bridge.approvals.pendingSince(terminal: "t2") != nil }
      try await answer(bridge, firstApproval, allow: true)
      #expect(await harness.nth("resolved", 1)?["answer"]?.string == "once")
    }
  }

  /// 只有宿主能答的审批（带安全检查的、受限目录触发的）：不报，手机上不出卡。
  @Test func anApprovalOnlyTheHostCanAnswerIsNotReported() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval, answerable: false)])
      tick(harness)
      tick(harness)
      #expect(await count(harness, "held") == 0)
      #expect(await bridge.approvals.pendingSince(terminal: "t2") == nil)
    }
  }

  /// omp 是 yolo（不问审批）：一整轮下来这一路什么都不发；一轮结束就不再看待审批清单，空闲时零开销。
  @Test func aRunWithoutApprovalsSendsNothingOnThisPath() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      #expect(await harness.nth("watch", 1) != nil)
      tick(harness)
      runEnd(harness)
      #expect(await harness.nth("unwatch", 1) != nil, "一轮结束：不看了")

      let counts = await postedEvs(harness)
      #expect(counts["approval"] == nil, "\(counts)")
      #expect(counts["approval_gone"] == nil, "\(counts)")
      #expect(counts["approval_result"] == nil, "\(counts)")
      #expect(await count(harness, "held") == 0)
      #expect(await bridge.approvals.pendingSince(terminal: "t2") == nil)
    }
  }

  /// 换会话时还挂着等手机的审批：omp 把它作废了——探头把请求收走，不报结束信号（bridge 在换会话时同样结束这些卡）；
  /// 新会话里一轮开始，重新看待审批清单。
  @Test func switchingTheSessionDropsTheHeldRequest() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      _ = await awaitUntil { await bridge.approvals.pendingSince(terminal: "t2") != nil }

      live(harness, "session_switch", sid: "s-b")
      #expect(await harness.nth("unwatch", 1) != nil)
      let counts = await postedEvs(harness)
      #expect(counts["approval_gone"] == nil, "换会话不报结束信号：\(counts)")
      #expect(await count(harness, "resolved") == 0)
      _ = await awaitUntil { await bridge.omp.session(for: "t2")?.sessionId == "s-b" }
      #expect(await bridge.approvals.pendingSince(terminal: "t2") == nil, "bridge 那头：卡以「被打断」结束")

      live(harness, "agent_start")
      #expect(await harness.nth("watch", 2) != nil, "新会话的一轮开始：重新看")
    }
  }

  /// bridge 刚重启、报到的比这条审批晚到（409）：先报一声到，隔一会儿把同一条审批再挂上——手机上照常出卡。
  @Test func anApprovalTheBridgeHasNotMatchedYetIsHeldAgainAfterACheckIn() async throws {
    try await withProbe { _, _, bridge, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      harness.send(["cmd": .string("answer"), "ev": .string("approval"), "status": .number(409)])
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      let refused = await posted(harness, ev: "approval")
      #expect(refused?.first?["status"]?.intValue == 409)
      let hello = await harness.nth("posted", 3)
      #expect(hello?["ev"]?.string == "hello", "先报一声到")
      #expect(hello?["why"]?.string == "retry")
      #expect(await bridge.approvals.pendingSince(terminal: "t2") == nil, "这时还没有卡")
      _ = await count(harness, "held", after: 200)
      #expect(
        harness.all("timer").contains { $0["delay"]?.intValue == 2000 }, "隔 2 秒再挂：\(harness.all("timer"))")

      harness.send(["cmd": .string("answer")])
      fire(harness)
      #expect(await harness.nth("held", 2) != nil)
      _ = await awaitUntil { await bridge.approvals.pendingSince(terminal: "t2") != nil }
      try await answer(bridge, firstApproval, allow: true)
      #expect(await harness.nth("resolved", 1)?["answer"]?.string == "once")
    }
  }

  /// bridge 连不上：这条审批没挂上，隔 2 秒、4 秒、8 秒…再挂（封顶一个心跳）——只要 omp 那头还挂着它就一直试。
  @Test func anApprovalIsHeldAgainWithBackoffWhileTheBridgeIsAway() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      harness.send(["cmd": .string("answer"), "ev": .string("approval"), "status": .number(0)])
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      _ = await harness.nth("timer", 2)
      let timers = harness.all("timer").count

      fire(harness)
      #expect(await harness.nth("held", 2) != nil)
      expectEqual(await harness.nth("timer", timers + 1)?["delay"]?.intValue, 4000, "第二次隔 4 秒")
      fire(harness)
      #expect(await harness.nth("held", 3) != nil)
      expectEqual(await harness.nth("timer", timers + 2)?["delay"]?.intValue, 8000, "第三次隔 8 秒")
      fire(harness)
      #expect(await harness.nth("held", 4) != nil)
      expectEqual(await harness.nth("timer", timers + 3)?["delay"]?.intValue, 15000, "封顶一个心跳")

      let attempts = await posted(harness, ev: "approval")
      #expect(attempts?.count == 4, "每次都没送到：\(attempts?.count ?? -1)")
      #expect(attempts?.allSatisfy { $0["status"]?.intValue == 0 } == true)
    }
  }

  /// bridge 收不了这条（太大、认不出）：不再挂它——清单里它还在也不重试，等它在 omp 那头结束。
  @Test func anApprovalTheBridgeCannotTakeIsNotHeldAgain() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")
      harness.send(["cmd": .string("answer"), "ev": .string("approval"), "status": .number(422)])
      approvals(harness, [pendingApproval(id: firstApproval)])
      tick(harness)
      #expect(await harness.nth("held", 1) != nil)
      #expect(await posted(harness, ev: "approval")?.first?["status"]?.intValue == 422)

      tick(harness)
      tick(harness)
      #expect(await count(harness, "held") == 1, "不重试")
      #expect(
        !harness.all("timer").contains { $0["delay"]?.intValue == 2000 }, "没有排重试：\(harness.all("timer"))")
    }
  }

  // MARK: - 提问（agent-adapters 09）

  /// omp 19.4.7 实验里用的单选表单（一道题，外面一段说明）。
  static let askForm = "<form><p>Pick a color for the button.</p><fieldset><legend>Which color?</legend>"
    + "<label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
    + "<label><input type=\"radio\" name=\"color\" value=\"green\"> Green</label>"
    + "<label><input type=\"radio\" name=\"color\" value=\"blue\"> Blue</label></fieldset></form>"

  /// omp 的 `tool_execution_start`（ask）：入参是整张表单。
  func askStart(_ harness: Harness, id: String = "toolu_ask_1", html: String? = OmpProbeScriptTests.askForm) {
    live(harness, "tool_execution_start", payload: [
      "toolCallId": .string(id), "toolName": .string("ask"),
      "args": html.map { .object(["html": .string($0)]) } ?? .null,
    ])
  }

  /// omp 的 `tool_execution_end`（ask 答完了，真 omp 19.4.7 实测的形状）：`details.answers` 是每个有名字的控件一条；
  /// 没答就关了（在 Mac 上按 Esc）omp 记的是 isError、没有答案。
  func askEnd(
    _ harness: Harness, id: String = "toolu_ask_1", answers: [(String, String)] = [("color", "Green")], cancelled: Bool = false
  ) {
    var payload: [String: HcJSON] = ["toolCallId": .string(id), "toolName": .string("ask")]
    if cancelled { payload["isError"] = .bool(true) }
    payload["result"] = .object([
      "content": .array([text(cancelled ? "Ask input was cancelled" : "User answers:\n{\n  \"color\": \"green\"\n}")]),
      "details": .object([
        "answers": .array(
          answers.map { .object(["name": .string($0.0), "question": .string("Which color?"), "answer": .string($0.1)]) })
      ]),
    ])
    live(harness, "tool_execution_end", payload: payload)
  }

  /// 它发出的 `question` 条目（按先后）；`t` 不带（每次都是新的）。
  func questionItems(_ harness: Harness) -> [[String: HcJSON]] {
    liveItems(harness).filter { $0["ev"]?.string == "question" }
  }

  func questionEndItems(_ harness: Harness) -> [[String: HcJSON]] {
    liveItems(harness).filter { $0["ev"]?.string == "question_end" }
  }

  /// 等到它发出带这个理由的报到（心跳、重试）；一直不来 = false。
  func postedHello(_ harness: Harness, why: String) async -> Bool {
    await awaitUntil { harness.all("posted").contains { $0["why"]?.string == why } }
  }

  /// 等到它发出的实时条目够 n 条再交出全部；一直不够 = nil（同 `items`，这里要等结束条目）。
  func waitFor(_ harness: Harness, _ predicate: @escaping @Sendable ([String: HcJSON]) -> Bool) async -> [String: HcJSON]? {
    _ = await awaitUntil { self.liveItems(harness).contains(where: predicate) }
    return liveItems(harness).first(where: predicate)
  }

  /// 挂起审批表发给开着这条会话的流的确认卡事件。
  final class PromptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bridge_V1_ProjectedEvent.OneOf_Kind] = []
    var all: [Bridge_V1_ProjectedEvent.OneOf_Kind] {
      lock.lock()
      defer { lock.unlock() }
      return stored
    }
    func note(_ kind: Bridge_V1_ProjectedEvent.OneOf_Kind) {
      lock.lock()
      stored.append(kind)
      lock.unlock()
    }
  }

  /// fake hc 收到的发键（一次 `terminal.keys` 一批）。
  func keyBatches(_ reqLog: URL) -> [[String]] {
    let lines = (try? String(contentsOf: reqLog, encoding: .utf8))?.split(separator: "\n") ?? []
    return lines.compactMap { line -> [String]? in
      guard let entry = HcJSON.parse(Data(line.utf8))?.object, entry["method"]?.string == "terminal.keys",
        let keys = entry["params"]?["keys"]?.array
      else { return nil }
      return keys.compactMap(\.string)
    }
  }

  /// omp 开始问你一道题（ask 开跑）：报一条 `question` 条目（调用号、整张表单、见到它的时刻）。提问还开着时每次心跳把它再报一遍
  /// ——bridge 重启后它那边是空的，卡靠这一遍自己回来；答完了就不再报。
  @Test func anOpenQuestionIsReportedWhenItStartsAndAgainOnEveryHeartbeat() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      live(harness, "agent_start")

      // 这一条上报发完它才排下一次心跳：等那个定时器排上了，再让它现在就响
      let timers = harness.all("timer").count
      askStart(harness)
      let first = await waitFor(harness) { $0["ev"]?.string == "question" }
      #expect(await harness.nth("timer", timers + 1) != nil, "上报发完排下一次心跳")
      #expect(first?["id"]?.string == "toolu_ask_1")
      #expect(first?["args"]?["html"]?.string == Self.askForm, "整张表单原样带上")
      let askedAt = first?["t"]?.int64 ?? 0
      #expect(askedAt > 1_700_000_000_000, "见到它开始的时刻（毫秒）")
      expectEqual(shapes(liveItems(harness).filter { $0["ev"]?.string != "question" }), ["tool_start toolu_ask_1 ask 意图=无 命令="])

      fire(harness)
      let again = await waitFor(harness) { $0["ev"]?.string == "question" && $0["seq"]?.int64 != first?["seq"]?.int64 }
      #expect(again?["id"]?.string == "toolu_ask_1", "心跳：再报一遍")
      #expect(again?["t"]?.int64 == askedAt, "时刻不变")
      #expect(again?["args"]?["html"]?.string == Self.askForm)
      #expect(await postedHello(harness, why: "heartbeat"))

      askEnd(harness)
      let end = await waitFor(harness) { $0["ev"]?.string == "question_end" }
      #expect(end?["id"]?.string == "toolu_ask_1")
      expectEqual(end?["cancelled"]?.bool, false)
      expectEqual(
        (end?["answers"]?.array ?? []).compactMap(\.object).compactMap { $0["answer"]?.string }, ["Green"], "omp 收到的答案")

      let count = questionItems(harness).count
      fire(harness)
      _ = await postsAfterSettling(harness)
      expectEqual(questionItems(harness).count, count, "答完了：心跳不再报它")
    }
  }

  /// 在 Mac 上按 Esc 把提问取消了：omp 记的是 isError、没有答案 → `question_end` 带 cancelled、不带答案。
  @Test func aCancelledQuestionIsReportedAsCancelled() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      askStart(harness)
      _ = await waitFor(harness) { $0["ev"]?.string == "question" }

      askEnd(harness, answers: [], cancelled: true)
      let end = await waitFor(harness) { $0["ev"]?.string == "question_end" }
      expectEqual(end?["cancelled"]?.bool, true)
      expectEqual(end?["answers"]?.array?.count, 0)
    }
  }

  /// 表单太大、一份上报带不下：`question` 条目不带表单、标 big——bridge 那头出「去 Mac」的卡，不至于把这道题丢了。
  @Test func aFormTooBigToCarryIsReportedWithoutIt() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      askStart(harness, html: "<form><p>\(String(repeating: "x", count: 70_000))</p><label><input name=\"a\"> A</label></form>")
      let question = await waitFor(harness) { $0["ev"]?.string == "question" }
      #expect(question?["id"]?.string == "toolu_ask_1")
      #expect(question?["args"] == nil || question?["args"] == .null, "不带表单")
      expectEqual(question?["big"]?.bool, true)
    }
  }

  /// 换会话：旧会话里没答完的提问不算了，心跳不再报它。
  @Test func switchingTheSessionForgetsTheOpenQuestion() async throws {
    try await withProbe { _, _, _, harness in
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)
      askStart(harness)
      _ = await waitFor(harness) { $0["ev"]?.string == "question" }

      live(harness, "session_switch", sid: "s-b")
      // 等换会话的报出发出去、下一次心跳排上，再让它现在就响
      let switched = await postedHello(harness, why: "switch")
      #expect(switched)
      fire(harness)
      let beat = await postedHello(harness, why: "heartbeat")
      #expect(beat, "心跳照常报：\(harness.all("posted").map { $0["why"]?.string ?? "" })")
      _ = await postsAfterSettling(harness)
      expectEqual(questionItems(harness).count, 1, "只有开头那一条：旧会话的提问不再报")
    }
  }

  /// 探头报的提问走到 bridge：hc 说 omp 在等这道题 → 挂起审批表上出提问卡（问题、选项、说明）；手机选 Green → bridge 一步一步往
  /// 终端发键（移动一步、回车一步，fake hc 的账本上分两批）；探头报 omp 收到了 Green → 回执是成功、卡以「已作答」撤掉。
  @Test func aReportedQuestionBecomesACardAndThePhonesAnswerIsTypedIntoTheTerminal() async throws {
    let reqLog = FileManager.default.temporaryDirectory.appendingPathComponent("omp-probe-keys-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: reqLog) }
    let asking = ompTerm("t2", status: [
      "app": .string("omp"), "state": .string("blocked"), "kind": .string("question"), "msg": .string("Which color?"),
    ])
    try await withProbe(terminals: [asking], reqLog: reqLog) { _, _, bridge, harness in
      let prompts = PromptBox()
      _ = await bridge.approvals.subscribe(terminal: "t2") { prompts.note($0) }
      start(harness)
      #expect(await harness.nth("posted", 1) != nil)

      askStart(harness)
      _ = await waitFor(harness) { $0["ev"]?.string == "question" }
      let card: Bridge_V1_ChatPrompt? = await {
        _ = await awaitUntil {
          prompts.all.contains { if case .prompt = $0 { return true } else { return false } }
        }
        for kind in prompts.all {
          if case .prompt(let prompt) = kind, case .question(let question)? = prompt.content, !question.macOnly.isEmpty {
            return nil
          }
          if case .prompt(let prompt) = kind { return prompt }
        }
        return nil
      }()
      guard case .question(let cardQuestion)? = card?.content, let first = cardQuestion.questions.first else {
        Issue.record("该出一张答得了的提问卡，实际：\(String(describing: prompts.all))")
        return
      }
      #expect(card?.requestID == "toolu_ask_1")
      #expect(first.question == "Which color?")
      #expect(first.options.map(\.label) == ["Red", "Green", "Blue"])
      #expect(first.context == "Pick a color for the button.")

      let answer = Task { try await bridge.approvals.answer(
        terminal: "t2", requestId: "toolu_ask_1",
        answer: .question(.with { $0.responses = [.with { $0.index = 0; $0.labels = ["Green"] }] })) }
      _ = await awaitUntil { self.keyBatches(reqLog).flatMap { $0 }.count >= 2 }
      expectEqual(keyBatches(reqLog), [["down"], ["enter"]])

      askEnd(harness)
      try await answer.value
      _ = await awaitUntil {
        prompts.all.contains {
          if case .resolved(let resolved) = $0 { return resolved.requestID == "toolu_ask_1" }
          return false
        }
      }
      for kind in prompts.all {
        if case .resolved(let resolved) = kind { #expect(resolved.outcome == .answered) }
      }
    }
  }
}
