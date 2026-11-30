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
    case .append: return "append"
    case .turnDone: return "turn_done"
    }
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
        let ingestDeltas = rows.filter { $0.src == "ingest" && $0.name == "delta" }.count
        // 1) 一段一条：客户端收到的 delta 数 == bridge 收到的正文片段数
        let deltas = all.compactMap { event -> Bridge_V1_LiveTextDelta? in
          guard let live = self.live(event), case .delta(let d) = live.kind else { return nil }
          return d
        }
        #expect(deltas.count == ingestDeltas, "客户端 delta \(deltas.count) 条，bridge 收到正文片段 \(ingestDeltas) 条")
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
        - 客户端事件 \(all.count) 条：正文片段 \(deltas.count) 条、落盘取代 \(committed.count) 次、turn_done 1 次；bridge 收到正文片段 \(ingestDeltas) 条
        - 正文片段：每段中位 \(percentile(sizes, 0.5)) 字、p90 \(percentile(sizes, 0.9)) 字、最长 \(sizes.max() ?? 0) 字；间隔中位 \(percentile(intervals, 0.5)) 毫秒、p90 \(percentile(intervals, 0.9)) 毫秒
        - 从第一段到 turn_done：\(max(0, doneMs - firstDelta)) 毫秒
        - 对照票 00 的 p12：间隔中位 50 毫秒、每段中位 3 字（p90 7）
        """
        print(summary)
        try summary.write(to: runDir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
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
}
