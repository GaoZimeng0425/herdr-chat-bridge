import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 02 验收：真实的 Claude Code（跑在真 hc 终端里、装着仓里这份 Mods）→ 进程内 bridge
/// （真 hc 连接、真上报入口、真实时会话台）→ 真实 gRPC 客户端。默认跳过，
/// `MODS_LIVE=1 swift test --filter LiveModsEndToEndTests` 才跑（要真 hc、真 Claude Code，消耗账号额度）。
///
/// 时间线（`timeline.jsonl`）与汇总（`summary.md`）写进 `$TMPDIR/herdr-mods-e2e-<时间>/`；实验会话留下的
/// 文件用 `python3 scripts/mods-spike/spike.py cleanup <那个目录> --yes` 清（目录里有 sids.json）。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MODS_LIVE"] == "1"))
struct LiveModsEndToEndTests {

  static let hcBin = NSHomeDirectory() + "/.local/bin/hc"
  static let claudeBin = NSHomeDirectory() + "/.bun/bin/claude"
  static let repoRoot = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/")
  /// 测试会话的目录：得是 Claude Code 已经信任过的（否则要先过信任框）。
  static let workDir = "/private/tmp/slash-spike-proj"
  /// 与票 00 的 p12 场景同一个提示，片段的数量级可以直接对照。
  static let prompt =
    "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。请用中文分 6 条要点介绍「终端复用器」是什么，每条 30 到 50 个字，直接输出要点。"
  /// 06 票：一次 MB 级输出、一次失败（与票 06 的实测场景 p06 同形）。
  static let toolPrompt =
    "这是一次工具卡片测试：不要用任何技能、不要派子代理。依次做两件事，每件单独一次 Bash 调用：1) 执行 seq 1 300000（输出很长，正常）；2) 执行 ls /definitely-not-here-06（会失败，正常）。做完只回复「完成」。"

  /// 时间线：bridge 收到的上报、客户端收到的事件，按到达时刻排成一条线。
  actor Tape {
    struct Row: Codable {
      var ms: Int
      var src: String
      var name: String
      var detail: String
    }

    private(set) var rows: [Row] = []
    private let started = Date()

    func add(_ src: String, _ name: String, _ detail: String = "") {
      rows.append(Row(ms: Int(Date().timeIntervalSince(started) * 1000), src: src, name: name, detail: detail))
    }

    func all() -> [Row] { rows }

    /// 此刻相对开始过了多少毫秒（与 Row.ms 同一个钟）。
    func now() -> Int { Int(Date().timeIntervalSince(started) * 1000) }

    func write(to url: URL) throws {
      let encoder = JSONEncoder()
      let lines = rows.map { String(decoding: try! encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
      try (lines + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
  }

  actor EventBox {
    private(set) var events: [Bridge_V1_ChatEvent] = []
    func add(_ event: Bridge_V1_ChatEvent) { events.append(event) }
    var count: Int { events.count }
    func all() -> [Bridge_V1_ChatEvent] { events }
    func sawTurnDone() -> Bool {
      events.contains { event in
        if case .live(let live) = event.kind, case .turnDone = live.kind { return true }
        return false
      }
    }
  }

  /// 字符串收集盒：见过的会话号（清实验会话用）、就绪时查到的会话号。
  final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var strings: Set<String> = []
    var all: [String] {
      lock.lock()
      defer { lock.unlock() }
      return strings.sorted()
    }

    func insert(_ s: String) {
      lock.lock()
      strings.insert(s)
      lock.unlock()
    }
  }

  /// 跑一个命令、等它退出、交出 stdout 与 stderr。stderr 落临时文件：两路都用管道的话，
  /// 一路没读、另一路写满就会互相卡住。
  func run(_ binary: String, _ arguments: [String]) throws -> (code: Int32, out: String, err: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: binary)
    process.arguments = arguments
    let out = Pipe()
    process.standardOutput = out
    let errURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-e2e-stderr-\(UUID().uuidString).txt")
    FileManager.default.createFile(atPath: errURL.path, contents: nil)
    guard let errHandle = FileHandle(forWritingAtPath: errURL.path) else {
      throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: errURL.path])
    }
    process.standardError = errHandle
    defer {
      try? errHandle.close()
      try? FileManager.default.removeItem(at: errURL)
    }
    try process.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try errHandle.synchronize()
    let errors = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    return (process.terminationStatus, String(decoding: data, as: UTF8.self), errors)
  }

  /// `hc run --json` 的输出里找终端地址：键是 address 或 terminal，值是以 t 开头的短串。
  func findAddress(_ json: Any?) -> String? {
    if let dict = json as? [String: Any] {
      for key in ["address", "terminal"] {
        if let value = dict[key] as? String, value.hasPrefix("t") { return value }
      }
      for value in dict.values {
        if let found = findAddress(value) { return found }
      }
    } else if let array = json as? [Any] {
      for value in array {
        if let found = findAddress(value) { return found }
      }
    }
    return nil
  }

  func text(_ message: Bridge_V1_ChatMessage) -> String {
    message.parts.compactMap { part in
      if case .text(let t) = part.kind { return t }
      return nil
    }.joined()
  }

  func label(_ event: Bridge_V1_ChatEvent) -> String {
    switch event.kind {
    case .snapshot(let s): return "snapshot(mods=\(s.modsConnected), ids=\(s.messages.map(\.id)))"
    case .live(let live):
      switch live.kind {
      case .started(let s): return "started(\(s.blockID))"
      case .delta(let d): return "delta(\(d.blockID),\(d.text.count)字)"
      case .commit(let c):
        if case .append(let m) = c.change { return "commit(append \(m.id), drop=\(c.dropBlockIds))" }
        return "commit(update \(c.update.id), drop=\(c.dropBlockIds))"
      case .drop(let d): return "drop(\(d.blockIds))"
      case .turnDone: return "turn_done"
      case .modsState(let m): return "mods_state(\(m.connected))"
      case .none: return "live.none"
      }
    case .append(let m): return "append(\(m.id))"
    case .update(let m): return "update(\(m.id))"
    case .reset: return "reset"
    case .prompt: return "prompt"
    case .resolved: return "resolved"
    case .none: return "none"
    }
  }

  func eventKind(_ report: ModsReport) -> String {
    switch report.event {
    case .hello: return "hello"
    case .delta: return "delta"
    case .append, .userAppend: return "append"
    case .prompt: return "prompt"
    case .tool: return "tool"
    case .turnDone: return "turn_done"
    case .row: return "row"
    case .commands: return "commands"
    case .usage: return "usage"
    }
  }

  /// 一条上报带的内容有多少字节（落盘行按事件里那份 message 编码后的大小）。
  func reportBytes(_ report: ModsReport) -> Int {
    switch report.event {
    case .append(_, _, let message), .userAppend(_, _, let message): return HcJSON.object(message).encoded().count
    case .delta(_, _, _, let text), .prompt(_, let text, _): return text.utf8.count
    case .tool(_, let name, let summary): return name.utf8.count + summary.utf8.count
    case .hello(_, let blocks): return blocks.reduce(0) { $0 + $1.text.utf8.count }
    case .turnDone: return 0
    case .row(let row): return HcJSON.object(row.message).encoded().count
    case .commands(let items): return items.reduce(0) { $0 + $1.name.utf8.count + $1.description.utf8.count }
    case .usage: return 0
    }
  }

  /// 06 票：再跑一轮带工具的——卡片上是真正的工具名（REPL / Poll 外壳不出卡）、每张卡都被正式消息取代、
  /// 失败的那次回填成失败、MB 级的输出不经过上报通道。
  func exerciseToolCards(
    client: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, address: String, tape: Tape, runDir: URL
  ) async throws {
    let mark = await tape.now()
    let events = EventBox()
    let stream = Task {
      do {
        try await client.open(
          request: .init(message: .with { $0.terminal = address }), options: CallOptions.defaults
        ) { s in
          for try await event in s.messages {
            await events.add(event)
            await tape.add("client", self.label(event))
          }
        }
      } catch {}
    }
    _ = await awaitUntil { await events.count >= 1 }
    var sendOptions = CallOptions.defaults
    sendOptions.timeout = .seconds(30)
    _ = try await client.send(.with { $0.terminal = address; $0.text = Self.toolPrompt }, options: sendOptions)
    let done = await awaitUntil(timeout: .seconds(300)) { await events.sawTurnDone() }
    stream.cancel()
    let all = await events.all()
    try #require(done, "300 秒内没等到工具那一轮的 turn_done。事件：\(all.map(self.label))")

    let cards = all.compactMap { event -> Bridge_V1_LiveBlockStarted? in
      guard let live = self.live(event), case .started(let s) = live.kind, s.kind == .tool else { return nil }
      return s
    }
    var calls: [String: Bridge_V1_ToolCall] = [:]  // 正式消息里的工具调用（按调用号，后到的覆盖）
    var replaced = Set<String>()
    for event in all {
      guard let live = self.live(event), case .commit(let c) = live.kind else { continue }
      replaced.formUnion(c.dropBlockIds)
      let message: Bridge_V1_ChatMessage
      if case .append(let m) = c.change { message = m } else { message = c.update }
      for part in message.parts { if case .tool(let call) = part.kind { calls[call.toolUseID] = call } }
    }
    #expect(cards.contains { $0.toolName == "Bash" }, "没出 Bash 的工具卡：\(cards.map(\.toolName))")
    #expect(!cards.contains { replShellTools.contains($0.toolName) }, "外壳工具出了卡：\(cards.map(\.toolName))")
    #expect(!calls.values.contains { replShellTools.contains($0.name) }, "正式消息里出现了外壳工具")
    #expect(cards.allSatisfy { replaced.contains($0.blockID) }, "有工具卡没被正式消息取代")
    #expect(
      calls.values.contains { $0.name == "Bash" && $0.hasResult && !$0.result.ok },
      "失败的那次 Bash 没回填成失败：\(calls.values.map { "\($0.name) \($0.hasResult) \($0.result.ok)" })")
    let sizes = await tape.all().filter { $0.src == "size" && $0.ms >= mark }.compactMap { Int($0.detail) }
    let biggest = sizes.max() ?? 0
    let total = sizes.reduce(0, +)
    // seq 1 300000 的输出约 2 MB；截断后每条上报至多几 KB
    #expect(biggest < 16 * 1024, "最大一条上报 \(biggest) 字节")
    #expect(total < 512 * 1024, "这一轮上报合计 \(total) 字节")
    let summary = """
    - 工具那一轮：工具卡 \(cards.count) 张（\(cards.map(\.toolName).joined(separator: ","))），正式消息里的工具调用 \(calls.count) 次
    - 上报 \(sizes.count) 条，最大一条 \(biggest) 字节、合计 \(total) 字节（seq 1 300000 的输出约 2 MB）
    """
    print(summary)
    let summaryFile = runDir.appendingPathComponent("summary.md")
    let before = (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? ""
    try (before + "\n" + summary + "\n").write(to: summaryFile, atomically: true, encoding: .utf8)
  }


  /// 07 票：打断。A 说到一半打断（正文流出若干段之后按两次 esc）；B 工具跑到一半打断（sleep 30 跑起来之后）。
  /// 记录：被打断的半截是由落盘取代并入、还是被撤掉；会话文件里有没有它。A 断言「已显示的文字不丢」。
  func exerciseInterrupt(
    client: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, address: String, tape: Tape, runDir: URL,
    transcriptPath: URL?
  ) async throws {
    var notes: [String] = []
    var sendOptions = CallOptions.defaults
    sendOptions.timeout = .seconds(30)

    /// 开一条流、发提示、等 `ready` 成立后按两次 esc、等 turn_done；交出这条流收到的全部事件。
    func interruptedTurn(
      _ prompt: String, ready: @escaping @Sendable ([Bridge_V1_ChatEvent]) -> Bool, settle: Duration
    ) async throws -> (events: [Bridge_V1_ChatEvent], doneAfterEsc: Bool) {
      let events = EventBox()
      let stream = Task {
        do {
          try await client.open(
            request: .init(message: .with { $0.terminal = address }), options: CallOptions.defaults
          ) { s in
            for try await event in s.messages {
              await events.add(event)
              await tape.add("client", self.label(event))
            }
          }
        } catch {}
      }
      _ = await awaitUntil { await events.count >= 1 }
      _ = try await client.send(.with { $0.terminal = address; $0.text = prompt }, options: sendOptions)
      let started = await awaitUntil(timeout: .seconds(120)) { ready(await events.all()) }
      let soFar = await events.all()
      try #require(started, "120 秒内没等到可以打断的时刻：\(soFar.map(self.label))")
      try await Task.sleep(for: settle)
      await tape.add("drv", "interrupt")
      _ = try run(Self.hcBin, ["keys", "--json", address, "esc", "esc"])
      let done = await awaitUntil(timeout: .seconds(60)) { await events.sawTurnDone() }
      // turn_done 之后再等一会儿：看有没有迟到的落盘
      try await Task.sleep(for: .seconds(2))
      stream.cancel()
      return (await events.all(), done)
    }

    /// 块的去向：started 的块 id → 种类、流出来的全文、被什么撤掉（commit / drop / 留着）。
    func fates(_ all: [Bridge_V1_ChatEvent]) -> [(
      id: String, kind: Bridge_V1_LiveBlockKind, text: String, fate: String, landed: String?
    )] {
      var order: [String] = []
      var kinds: [String: Bridge_V1_LiveBlockKind] = [:]
      var texts: [String: String] = [:]
      var fate: [String: String] = [:]
      var landed: [String: String] = [:]  // 被落盘取代的块 → 取代它的那条消息的正文
      for event in all {
        guard let live = self.live(event) else { continue }
        switch live.kind {
        case .started(let s):
          order.append(s.blockID)
          kinds[s.blockID] = s.kind
          texts[s.blockID] = ""
        case .delta(let d): texts[d.blockID, default: ""] += d.text
        case .commit(let c):
          let m: Bridge_V1_ChatMessage
          if case .append(let appended) = c.change { m = appended } else { m = c.update }
          for id in c.dropBlockIds {
            fate[id] = "commit(\(m.id): \(self.text(m).count)字)"
            landed[id] = self.text(m)
          }
        case .drop(let d): for id in d.blockIds { fate[id] = "drop" }
        default: break
        }
      }
      return order.map { ($0, kinds[$0] ?? .unspecified, texts[$0] ?? "", fate[$0] ?? "留着", landed[$0]) }
    }

    func describe(_ all: [Bridge_V1_ChatEvent]) -> String {
      fates(all).map { "\($0.id)/\($0.kind)/\($0.text.count)字→\($0.fate)" }.joined(separator: "; ")
    }

    // ── A：说到一半 ──
    let a = try await interruptedTurn(
      Self.prompt,
      ready: { events in
        events.reduce(0) { n, e in
          if case .live(let l) = e.kind, case .delta(let d) = l.kind, !d.text.isEmpty { return n + 1 }
          return n
        } >= 15
      }, settle: .milliseconds(800))
    let textBlocks = fates(a.events).filter { $0.kind == .text }
    let shown = textBlocks.map(\.text).joined()
    var inFile = "（没有会话文件路径）"
    if let path = transcriptPath, let id = self.appended(a.events).last?.id {
      let landed = await awaitUntil(timeout: .seconds(30)) {
        (try? String(contentsOf: path, encoding: .utf8))?.contains(id) == true
      }
      inFile = landed ? "文件里有 \(id)" : "30 秒内文件里没出现 \(id)"
    }
    notes.append("- 打断 A（说到一半）：turn_done \(a.doneAfterEsc ? "到了" : "没到")；块：\(describe(a.events))；\(inFile)")
    #expect(a.doneAfterEsc, "打断后 60 秒内没等到 turn_done")
    #expect(!shown.isEmpty, "打断前没流出正文")
    #expect(textBlocks.allSatisfy { $0.fate.hasPrefix("commit") }, "被打断的正文块没被落盘取代：\(describe(a.events))")
    #expect(
      textBlocks.allSatisfy { ($0.landed ?? "").hasPrefix($0.text) }, "落盘的正文不以已显示的为前缀（显示过的文字丢了）")

    // ── B：工具跑到一半 ──
    let b = try await interruptedTurn(
      "这是一次打断测试：不要用任何技能、不要派子代理。用一次 Bash 调用执行 sleep 30，然后回复「完成」。",
      ready: { events in
        events.contains { e in
          if case .live(let l) = e.kind, case .started(let s) = l.kind { return s.kind == .tool }
          return false
        }
      }, settle: .seconds(2))
    notes.append("- 打断 B（工具跑到一半）：turn_done \(b.doneAfterEsc ? "到了" : "没到")；块：\(describe(b.events))")
    #expect(b.doneAfterEsc, "打断后 60 秒内没等到 turn_done")
    // turn_done 时工具卡不撤（07 票）；引擎随后补写的合成行原位取代它
    let toolCards = fates(b.events).filter { $0.kind == .tool }
    #expect(!toolCards.isEmpty, "没出工具卡：\(describe(b.events))")
    #expect(toolCards.allSatisfy { $0.fate.hasPrefix("commit") }, "被打断的工具卡没被迟到的合成行取代：\(describe(b.events))")

    let summary = notes.joined(separator: "\n")
    print(summary)
    let summaryFile = runDir.appendingPathComponent("summary.md")
    let before = (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? ""
    try (before + "\n" + summary + "\n").write(to: summaryFile, atomically: true, encoding: .utf8)
  }

  func percentile(_ values: [Int], _ p: Double) -> Int {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
  }

  /// 事件里的一条 live。
  func live(_ event: Bridge_V1_ChatEvent) -> Bridge_V1_ChatLive? {
    if case .live(let live) = event.kind { return live }
    return nil
  }

  /// 实时里 append 的消息：(编号, 正文)。
  func appended(_ events: [Bridge_V1_ChatEvent]) -> [(id: String, text: String)] {
    events.compactMap { event in
      guard let live = live(event), case .commit(let c) = live.kind, case .append(let m) = c.change else {
        return nil
      }
      return (m.id, text(m))
    }
  }

  @Test func realModsStreamThroughTheBridge() async throws {
    let fm = FileManager.default
    let stamp = Int(Date().timeIntervalSince1970)
    let runDir = fm.temporaryDirectory.appendingPathComponent("herdr-mods-e2e-\(stamp)")
    try fm.createDirectory(at: runDir, withIntermediateDirectories: true)
    // Mods 用仓里这份的副本：Claude Code 加载时往插件目录里写类型声明，bridge 往里写 endpoint.json——都不落回仓库
    let modsCopy = runDir.appendingPathComponent("mod")
    try fm.copyItem(at: URL(fileURLWithPath: Self.repoRoot + "/mods/herdr-chat-bridge"), to: modsCopy)
    try fm.createDirectory(atPath: Self.workDir, withIntermediateDirectories: true)
    let startedMs = Int(Date().timeIntervalSince1970 * 1000)

    let tape = Tape()
    let sids = Box()
    let hcClient = HcClient(options: .init(
      command: [Self.hcBin, "connect"], heartbeatTimeout: .seconds(20),
      backoffBase: .milliseconds(500), backoffMax: .seconds(2)))
    let approvals = PendingApprovals()
    let live = LiveSessions(hc: hcClient, options: .init(log: { line in
      Task { await tape.add("stage", "log", line) }
    }))
    let agents = HcAgentSource(
      hc: hcClient, hasTranscript: { resolveSession(pid: $0)?.transcriptPath != nil })
    let chat = HcChatSource(hc: hcClient, approvals: approvals, live: live)
    await agents.launch()
    let dropFollow = await live.follow()
    let server = try await BridgeServer.start(agents: agents, chat: chat, config: .init(host: "127.0.0.1", port: 0))
    let token = try ModsToken.ensure(at: runDir.appendingPathComponent("mods-token"))
    let endpoint = try await ModsIngestEndpoint.start(
      token: { token }, log: { line in Task { await tape.add("ingest", "log", line) } },
      sink: { report in
        sids.insert(report.sessionId)
        var detail = ""
        switch report.event {
        case .delta(_, let block, _, let text): detail = "block=\(block) \(text.count)字"
        case .append(_, let uuid, _): detail = uuid
        default: break
        }
        await tape.add("ingest", eventKind(report), detail)
        // 06 票：每条上报带了多少内容（MB 级的工具输出不该经过这里）
        await tape.add("size", eventKind(report), "\(reportBytes(report))")
        await live.ingest(report)
      })
    try ModsEndpointConfig(port: endpoint.port, token: token).write(to: modsCopy.appendingPathComponent("endpoint.json"))

    // 起一个真实的 Claude Code，装上这份 Mods
    // hc 的终端名只许小写字母、数字和 - _ .
    let name = "mods02-e2e-\(UUID().uuidString.prefix(6).lowercased())"
    let launched = try run(Self.hcBin, [
      "run", "--bg", "--json", "--no-parent", "--no-notify", "--name", name, "--cwd", Self.workDir, "--",
      Self.claudeBin, "--plugin-dir", modsCopy.path,
    ])
    var launchedAddress: String?
    if let json = try? JSONSerialization.jsonObject(with: Data(launched.out.utf8)) {
      launchedAddress = findAddress(json)
    }

    /// 收尾无论成败都做：退出并删掉终端（会话文件留给 cleanup 按会话号清）、落时间线与会话号、删 Mods 副本。
    func finish() async {
      if let launchedAddress {
        _ = try? run(Self.hcBin, ["send", "--json", launchedAddress, "/exit"])
        // 等它退（最多 15 秒），退不了就 kill
        _ = await awaitUntil(timeout: .seconds(15)) { await hcClient.get(launchedAddress)?.state == .finished }
        _ = try? run(Self.hcBin, ["kill", "--json", launchedAddress])
        _ = try? run(Self.hcBin, ["rm", "--json", launchedAddress])
      }
      if let data = try? JSONSerialization.data(
        withJSONObject: ["cwd": Self.workDir, "sids": sids.all, "started_ms": startedMs])
      {
        try? data.write(to: runDir.appendingPathComponent("sids.json"))
      }
      try? await tape.write(to: runDir.appendingPathComponent("timeline.jsonl"))
      try? FileManager.default.removeItem(at: modsCopy)
    }

    /// 真跑一轮：等就绪、开流、发提示、等 turn_done、重开对账、出数字。
    func exercise() async throws {
      // 起不来时把 hc 的回话带出来（诊断写在 stderr）
      let address = try #require(
        launchedAddress,
        "hc run（退出码 \(launched.code)）没给出终端地址：out=\(launched.out) err=\(launched.err)")
      await tape.add("drv", "launch", address)

      // 就绪：hc 把它当 agent 了、pid 文件写出来了、Mods 报过到
      let seen = Box()
      let ready = await awaitUntil(timeout: .seconds(120)) {
        guard let row = await hcClient.get(address), row.isAgent, let pid = row.foreground?.pid,
          let sid = sessionId(pid: pid)
        else { return false }
        seen.insert(sid)
        return await live.modsConnected(sessionId: sid)
      }
      let soFar = await tape.all()
      try #require(ready, "120 秒内没就绪（终端没成 agent、pid 文件没写出来，或 Mods 没报到）。时间线：\(soFar.map(\.name))")
      let sid = seen.all.first!
      await tape.add("drv", "ready", sid)

      try await withGRPCClient(
        transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
      ) { grpc in
        let client = Bridge_V1_ChatService.Client(wrapping: grpc)
        let events = EventBox()
        let stream = Task {
          do {
            try await client.open(
              request: .init(message: .with { $0.terminal = address }), options: CallOptions.defaults
            ) { s in
              for try await event in s.messages {
                await events.add(event)
                await tape.add("client", self.label(event))
              }
            }
          } catch {
            // 关流、断线：到此为止
          }
        }
        _ = await awaitUntil { await events.count >= 1 }
        var sendOptions = CallOptions.defaults
        sendOptions.timeout = .seconds(30)
        try await client.send(.with { $0.terminal = address; $0.text = Self.prompt }, options: sendOptions)
        await tape.add("drv", "sent")
        let done = await awaitUntil(timeout: .seconds(180)) { await events.sawTurnDone() }
        let soFarEvents = await events.all()
        try #require(done, "180 秒内没等到 turn_done。事件：\(soFarEvents.map(self.label))")

        // 等文件把最后那条写出来再重开：对照「实时里的编号」与「文件里的编号」
        var transcriptPath: URL?
        if let row = await hcClient.get(address), let pid = row.foreground?.pid {
          transcriptPath = resolveSession(pid: pid)?.transcriptPath
        }
        if let path = transcriptPath, let last = self.appended(soFarEvents).last?.id {
          _ = await awaitUntil(timeout: .seconds(30)) {
            (try? String(contentsOf: path, encoding: .utf8))?.contains(last) == true
          }
        }
        stream.cancel()
        let all = await events.all()
        let reopened = EventBox()
        let again = Task {
          do {
            try await client.open(
              request: .init(message: .with { $0.terminal = address }), options: CallOptions.defaults
            ) { s in
              for try await event in s.messages { await reopened.add(event) }
            }
          } catch {}
        }
        _ = await awaitUntil { await reopened.count >= 1 }
        again.cancel()
        let snapshotEvent = await reopened.all().first

        // ── 对账 ──
        let rows = await tape.all()
        // 空的思考片段（本机 Opus 5.5 / Sonnet 5.5 都是空的，05 票）只开块、不发追加
        let ingestDeltas = rows.filter { $0.src == "ingest" && $0.name == "delta" && !$0.detail.hasSuffix(" 0字") }.count
        // 1) 一段一条：客户端收到的 delta 数 == bridge 收到的非空片段数（正文与思考）
        let deltas = all.compactMap { event -> Bridge_V1_LiveTextDelta? in
          guard let live = self.live(event), case .delta(let d) = live.kind else { return nil }
          return d
        }
        // 你发的那句（prompt）开块时带全文，也是一条 delta
        let ingestPrompts = rows.filter { $0.src == "ingest" && $0.name == "prompt" }.count
        #expect(
          deltas.count == ingestDeltas + ingestPrompts,
          "客户端 delta \(deltas.count) 条，bridge 收到非空片段 \(ingestDeltas) 条、你发的话 \(ingestPrompts) 条")
        // 2) 顺序：started 在 delta 之前；commit / drop 只撤开着的块；turn_done 最后一条 live
        var open: [String: String] = [:]  // 块 id → 到目前为止的正文
        var streamed: [String: String] = [:]  // 被落盘取代撤掉的块 → 它流出来的全文
        var orderOk = true
        var lastLive = ""
        for event in all {
          guard let live = self.live(event) else { continue }
          lastLive = self.label(event)
          switch live.kind {
          case .started(let s): open[s.blockID] = ""
          case .delta(let d):
            if open[d.blockID] != nil { open[d.blockID]! += d.text } else { orderOk = false }
          case .commit(let c):
            for id in c.dropBlockIds where open[id] == nil { orderOk = false }
            for id in c.dropBlockIds { streamed[id] = open.removeValue(forKey: id) }
          case .drop(let d):
            for id in d.blockIds where open[id] == nil { orderOk = false }
            for id in d.blockIds { _ = open.removeValue(forKey: id) }
          default: break
          }
        }
        #expect(orderOk, "有 delta 或撤块排在它所属的 started 之前")
        #expect(lastLive == "turn_done", "这一轮最后一条 live 应是 turn_done，实际 \(lastLive)")
        // 3) 每块：delta 拼起来 == 落盘取代里那条消息的正文
        for event in all {
          guard let live = self.live(event), case .commit(let c) = live.kind,
            let dropped = c.dropBlockIds.first, let full = streamed[dropped],
            case .append(let message) = c.change
          else { continue }
          #expect(
            self.text(message) == full,
            "块 \(dropped)：流出来的「\(full.prefix(40))…」≠ 落盘的「\(self.text(message).prefix(40))…」")
        }
        // 4) 编号与文件一致：重开后的快照里，实时提交过的消息都在、正文相同
        let committed = self.appended(all)
        if case .snapshot(let snap) = snapshotEvent?.kind {
          for (id, body) in committed {
            let inFile = snap.messages.first { $0.id == id }
            #expect(inFile != nil, "实时提交的 \(id) 在重开的快照里找不到（实时与文件的编号不一致）")
            #expect(inFile.map(self.text) == body, "快照里 \(id) 的正文与实时提交的不同")
          }
        } else {
          Issue.record("重开的首条应为快照")
        }
        // 4b) 你发的那句（05 票）：先以用户输入块出现、排在助手的任何块之前，再被一条正式的用户消息取代
        var kinds: [String: Bridge_V1_LiveBlockKind] = [:]
        for event in all { if let live = self.live(event), case .started(let s) = live.kind { kinds[s.blockID] = s.kind } }
        let firstStarted = all.compactMap { event -> Bridge_V1_LiveBlockStarted? in
          guard let live = self.live(event), case .started(let s) = live.kind else { return nil }
          return s
        }.first
        #expect(firstStarted?.kind == .userInput, "第一块应是你发的那句（用户输入块），实际 \(String(describing: firstStarted?.kind))")
        let userCommit = all.compactMap { event -> (drop: [String], message: Bridge_V1_ChatMessage)? in
          guard let live = self.live(event), case .commit(let c) = live.kind, case .append(let m) = c.change,
            m.role == .user
          else { return nil }
          return (c.dropBlockIds, m)
        }.first
        #expect(
          userCommit.map { $0.drop.contains { kinds[$0] == .userInput } } == true,
          "你发的那句应被一条正式的用户消息取代（commit 撤掉用户输入块）")
        let thinkingBlocks = kinds.values.filter { $0 == .thinking }.count
        // 5) 同一条消息没有被 append 两次
        let ids = committed.map(\.id)
        #expect(Set(ids).count == ids.count, "同一条消息被 append 了两次：\(ids)")
        // 6) 按门订阅：会话里没有「herdr-chat-bridge: its session.append hook was skipped」
        if let path = transcriptPath {
          let transcript = (try? String(contentsOf: path, encoding: .utf8)) ?? ""
          #expect(
            !transcript.contains("herdr-chat-bridge: its"), "会话里出现了「herdr-chat-bridge 的 session.append 被越过」的提示（按门订阅没生效）")
        }

        // ── 数字（写进票面）──
        let clientRows = rows.filter { $0.src == "client" && $0.name.hasPrefix("delta(") }
        let intervals = zip(clientRows, clientRows.dropFirst()).map { $1.ms - $0.ms }
        let sizes = deltas.map { $0.text.count }
        let firstDelta = clientRows.first?.ms ?? 0
        let doneMs = rows.first { $0.src == "client" && $0.name == "turn_done" }?.ms ?? 0
        let summary = """
        - 终端 \(address)，会话 \(sid)，run 目录 \(runDir.path)
        - 客户端事件 \(all.count) 条：非空片段 \(deltas.count) 条、落盘取代 \(committed.count) 次、turn_done 1 次；bridge 收到非空片段 \(ingestDeltas) 条
        - 块：用户输入 \(kinds.values.filter { $0 == .userInput }.count) 块、思考 \(thinkingBlocks) 块、正文 \(kinds.values.filter { $0 == .text }.count) 块
        - 正文片段：每段中位 \(percentile(sizes, 0.5)) 字、p90 \(percentile(sizes, 0.9)) 字、最长 \(sizes.max() ?? 0) 字；间隔中位 \(percentile(intervals, 0.5)) 毫秒、p90 \(percentile(intervals, 0.9)) 毫秒
        - 从第一段到 turn_done：\(max(0, doneMs - firstDelta)) 毫秒
        - 对照票 00 的 p12：间隔中位 50 毫秒、每段中位 3 字（p90 7）
        """
        print(summary)
        try summary.write(to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)

        // ── 06 票：工具卡片 ──
        try await self.exerciseToolCards(client: client, address: address, tape: tape, runDir: runDir)

        // ── 07 票：打断 ──
        try await self.exerciseInterrupt(
          client: client, address: address, tape: tape, runDir: runDir, transcriptPath: transcriptPath)
      }
    }

    do {
      try await exercise()
    } catch {
      await finish()
      await endpoint.stop()
      await dropFollow()
      server.stop()
      await agents.stop()
      throw error
    }
    await finish()
    await endpoint.stop()
    await dropFollow()
    server.stop()
    await agents.stop()
  }

  /// 一代 bridge：实时会话台 + gRPC 服务端 + 上报入口（每代换端口）。重启 = 换一代，上一代的东西全停掉。
  final class Slot: @unchecked Sendable {
    var live: LiveSessions?
    var server: BridgeServer?
    var endpoint: ModsIngestEndpoint?
    var drop: (@Sendable () async -> Void)?

    func stop() async {
      if let endpoint { await endpoint.stop() }
      if let server { server.stop() }
      if let drop { await drop() }
      live = nil
      server = nil
      endpoint = nil
      drop = nil
    }
  }

  /// 04 票验收：bridge 重启（换端口、手上什么都没了）之后，已经开着的会话靠 Mods 自己重新报到——空闲的会话最迟
  /// 一个心跳间隔；正在输出的会话先补一声 hello（带进行中的全文），新 bridge 的流上不缺口。时长写进票面。
  /// Mods 这里仍用 `--plugin-dir` 起：重新报到与怎么加载无关（自动安装在 LiveModsInstallerTests 里验）。
  @Test func openSessionsReReportAfterTheBridgeRestarts() async throws {
    let fm = FileManager.default
    let stamp = Int(Date().timeIntervalSince1970)
    let runDir = fm.temporaryDirectory.appendingPathComponent("herdr-mods-restart-\(stamp)")
    try fm.createDirectory(at: runDir, withIntermediateDirectories: true)
    let modsCopy = runDir.appendingPathComponent("mod")
    try fm.copyItem(at: URL(fileURLWithPath: Self.repoRoot + "/mods/herdr-chat-bridge"), to: modsCopy)
    try fm.createDirectory(atPath: Self.workDir, withIntermediateDirectories: true)
    let startedMs = Int(Date().timeIntervalSince1970 * 1000)
    let tape = Tape()
    let sids = Box()
    let hcClient = HcClient(options: .init(
      command: [Self.hcBin, "connect"], heartbeatTimeout: .seconds(20),
      backoffBase: .milliseconds(500), backoffMax: .seconds(2)))
    let agents = HcAgentSource(
      hc: hcClient, bridgeVersion: "e2e", hasTranscript: { resolveSession(pid: $0)?.transcriptPath != nil })
    await agents.launch()
    let token = try ModsToken.ensure(at: runDir.appendingPathComponent("mods-token"))
    let slot = Slot()

    /// 起新的一代：上一代先停掉。时间线里这一代的上报记成 `ingest#<代>`。
    func restartBridge() async throws -> LiveSessions {
      await slot.stop()
      let generation = await tape.all().filter { $0.name == "restart" }.count + 1
      await tape.add("drv", "restart", "第 \(generation) 代")
      let approvals = PendingApprovals()
      let live = LiveSessions(hc: hcClient, options: .init(log: { line in Task { await tape.add("stage", "log", line) } }))
      let chat = HcChatSource(hc: hcClient, approvals: approvals, live: live)
      let drop = await live.follow()
      let server = try await BridgeServer.start(agents: agents, chat: chat, config: .init(host: "127.0.0.1", port: 0))
      let endpoint = try await ModsIngestEndpoint.start(
        token: { token }, log: { line in Task { await tape.add("ingest#\(generation)", "log", line) } },
        sink: { report in
          sids.insert(report.sessionId)
          var detail = ""
          if case .hello(_, let blocks) = report.event { detail = "blocks=\(blocks.map(\.text.count))" }
          await tape.add("ingest#\(generation)", self.eventKind(report), detail)
          await live.ingest(report)
        })
      try ModsEndpointConfig(port: endpoint.port, token: token).write(to: modsCopy.appendingPathComponent("endpoint.json"))
      slot.live = live
      slot.server = server
      slot.endpoint = endpoint
      slot.drop = drop
      return live
    }

    // hc 的终端名只许小写字母、数字和 - _ .
    let name = "mods04-restart-\(UUID().uuidString.prefix(6).lowercased())"
    let launched = try run(Self.hcBin, [
      "run", "--bg", "--json", "--no-parent", "--no-notify", "--name", name, "--cwd", Self.workDir, "--",
      Self.claudeBin, "--plugin-dir", modsCopy.path,
    ])
    var launchedAddress: String?
    if let json = try? JSONSerialization.jsonObject(with: Data(launched.out.utf8)) {
      launchedAddress = findAddress(json)
    }

    func finish() async {
      if let launchedAddress {
        _ = try? run(Self.hcBin, ["send", "--json", launchedAddress, "/exit"])
        _ = await awaitUntil(timeout: .seconds(15)) { await hcClient.get(launchedAddress)?.state == .finished }
        _ = try? run(Self.hcBin, ["kill", "--json", launchedAddress])
        _ = try? run(Self.hcBin, ["rm", "--json", launchedAddress])
      }
      await slot.stop()
      if let data = try? JSONSerialization.data(
        withJSONObject: ["cwd": Self.workDir, "sids": sids.all, "started_ms": startedMs])
      {
        try? data.write(to: runDir.appendingPathComponent("sids.json"))
      }
      try? await tape.write(to: runDir.appendingPathComponent("timeline.jsonl"))
      try? FileManager.default.removeItem(at: modsCopy)
    }

    var report: [String] = []
    do {
      let address = try #require(
        launchedAddress,
        "hc run（退出码 \(launched.code)）没给出终端地址：out=\(launched.out) err=\(launched.err)")
      let first = try await restartBridge()
      // 就绪：Mods 报过到
      let seen = Box()
      let ready = await awaitUntil(timeout: .seconds(120)) {
        guard let row = await hcClient.get(address), row.isAgent, let pid = row.foreground?.pid,
          let sid = sessionId(pid: pid)
        else { return false }
        seen.insert(sid)
        return await first.modsConnected(sessionId: sid)
      }
      let readyNames = await tape.all().map(\.name)
      try #require(ready, "120 秒内没就绪。时间线：\(readyNames)")
      let sid = seen.all.first!

      // ── 空闲的会话：bridge 停 8 秒再起来（换端口），多久重新认出 ──
      await slot.endpoint?.stop()
      slot.endpoint = nil  // 上一代只停入口：它的流与会话台还开着，重新认出看的是新的一代
      try await Task.sleep(for: .seconds(8))
      let restartAt = await tape.now()
      let second = try await restartBridge()
      let idleRecovered = await awaitUntil(timeout: .seconds(30)) { await second.modsConnected(sessionId: sid) }
      let idleNames = await tape.all().map(\.name)
      try #require(idleRecovered, "30 秒内没重新认出空闲的会话。时间线：\(idleNames)")
      let idleHello = await tape.all().first { $0.src == "ingest#2" && $0.name == "hello" }?.ms ?? -1
      report.append("空闲会话：bridge 停 8 秒、换端口重启 → \(max(0, idleHello - restartAt)) 毫秒后重新报到（上限 = 一个心跳间隔 5 秒）")

      // ── 正在输出的会话：第一段到了之后 bridge 立刻换端口重启 ──
      var sendOptions = CallOptions.defaults
      sendOptions.timeout = .seconds(30)
      try await withGRPCClient(
        transport: .http2NIOPosix(target: .ipv4(host: slot.server!.host, port: slot.server!.port), transportSecurity: .plaintext)
      ) { grpc in
        try await Bridge_V1_ChatService.Client(wrapping: grpc).send(
          .with { $0.terminal = address; $0.text = Self.prompt }, options: sendOptions)
      }
      let streaming = await awaitUntil(timeout: .seconds(60)) {
        await tape.all().contains { $0.src == "ingest#2" && $0.name == "delta" }
      }
      try #require(streaming, "60 秒内正文没开始流")
      let restartAt2 = await tape.now()
      let third = try await restartBridge()
      let reReported = await awaitUntil(timeout: .seconds(30)) { await third.modsConnected(sessionId: sid) }
      let midNames = await tape.all().map(\.name)
      try #require(reReported, "30 秒内正在输出的会话没重新报到。时间线：\(midNames)")
      let midHello = await tape.all().first { $0.src == "ingest#3" && $0.name == "hello" }?.ms ?? -1
      let midBlocks = await tape.all().first { $0.src == "ingest#3" && $0.name == "hello" }?.detail ?? ""
      report.append("正在输出的会话：第一段之后立刻换端口重启 → \(max(0, midHello - restartAt2)) 毫秒后重新报到（\(midBlocks)）")

      // 新 bridge 的流：快照之后重放进行中的全文，然后接增量；说完了落盘的那条 == 流出来的全文
      let events = EventBox()
      let server = slot.server!
      let stream = Task {
        do {
          try await withGRPCClient(
            transport: .http2NIOPosix(target: .ipv4(host: server.host, port: server.port), transportSecurity: .plaintext)
          ) { grpc in
            try await Bridge_V1_ChatService.Client(wrapping: grpc).open(
              request: .init(message: .with { $0.terminal = address }), options: CallOptions.defaults
            ) { s in
              for try await event in s.messages { await events.add(event) }
            }
          }
        } catch {
          // 关流、断线：到此为止
        }
      }
      let done = await awaitUntil(timeout: .seconds(180)) { await events.sawTurnDone() }
      stream.cancel()
      let all = await events.all()
      var open: [String: String] = [:]
      var streamed: [String: String] = [:]  // 被落盘取代撤掉的块 → 它流出来的全文
      for event in all {
        guard let live = self.live(event) else { continue }
        switch live.kind {
        case .started(let s): open[s.blockID] = ""
        case .delta(let d): if open[d.blockID] != nil { open[d.blockID]! += d.text }
        case .commit(let c): for id in c.dropBlockIds { streamed[id] = open.removeValue(forKey: id) }
        default: break
        }
      }
      var matched = false
      for event in all {
        guard let live = self.live(event), case .commit(let c) = live.kind, case .append(let message) = c.change,
              let dropped = c.dropBlockIds.first, let full = streamed[dropped]
        else { continue }
        matched = true
        #expect(
          self.text(message) == full,
          "流出来的「\(full.prefix(40))…」≠ 落盘的「\(self.text(message).prefix(40))…」（缺口或重复）")
      }
      #expect(done, "180 秒内没等到 turn_done")
      #expect(matched, "没等到落盘取代：\(all.map(self.label))")
      report.append("新 bridge 的流上：客户端事件 \(all.count) 条，落盘取代 \(self.appended(all).count) 次，流出来的正文与落盘的一致")
    } catch {
      await finish()
      try? report.joined(separator: "\n").write(
        to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
      throw error
    }
    await finish()
    let text = """
      - run 目录 \(runDir.path)（时间线 timeline.jsonl，清实验会话：python3 scripts/mods-spike/spike.py cleanup <目录> --yes）
      \(report.joined(separator: "\n"))
      """
    print("── 真机记录（openSessionsReReportAfterTheBridgeRestarts）──\n" + text)
    try text.write(to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
  }
}
