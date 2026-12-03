import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 读路径 live 集成（工单 03 验收项）——默认跳过，`HC_LIVE=1 swift test --filter LiveChatTests`
/// 才跑：对真 claude 终端走完整链路（真 hc + 真 ~/.claude），验证 OpenProjected 的整串读的是真会话文件、
/// 重新打开才看得到新内容（这里不装 Mods 上报，流上没有实时增量）；
/// 整串摘要打印出来与 `herdr-chat-dump --chat` 人读输出对拍。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["HC_LIVE"] == "1"))
struct LiveChatTests {

  static let hcBin = NSHomeDirectory() + "/.local/bin/hc"
  static let repoRoot = URL(fileURLWithPath: #filePath).pathComponents
    .prefix(while: { $0 != "HerdrBridgeKit" })
    .joined(separator: "/")

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(180)
    return options
  }

  func hc(_ args: String...) async throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: Self.hcBin)
    process.arguments = args
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let out = String(data: data, encoding: .utf8) ?? ""
    // 非零退出要抛（04 票踩坑：--name 大写被 invalid_params 拒，hc() 吞掉退出码
    // 后探针查名 20s 超时才发现）；容错的调用点用 try? 吞
    guard process.terminationStatus == 0 else {
      throw LiveHcError(exit: process.terminationStatus, output: out)
    }
    return out
  }

  private struct LiveHcError: Error, CustomStringConvertible {
    let exit: Int32
    let output: String
    var description: String { "hc 退出 \(exit)：\(output.prefix(200))" }
  }

  func waitUntil(
    _ timeout: Duration = .seconds(30),
    _ condition: () async -> Bool
  ) async throws -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if await condition() { return true }
      try await Task.sleep(for: .milliseconds(300))
    }
    return await condition()
  }

  func address(named name: String, timeout: Duration = .seconds(30)) async throws -> String? {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if let address = try await lookup(named: name) { return address }
      try await Task.sleep(for: .milliseconds(300))
    }
    return try await lookup(named: name)
  }

  func lookup(named name: String) async throws -> String? {
    let out = try await hc("ls", "--json")
    guard let data = out.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let terminals = json["terminals"] as? [[String: Any]]
    else { return nil }
    for terminal in terminals where terminal["name"] as? String == name {
      return terminal["address"] as? String
    }
    return nil
  }

  /// 整串一条的人读摘要（与 bun --chat 输出对拍用）。
  func describe(_ entry: Bridge_V1_ProjectedEntry) -> String {
    let partsOf: [Bridge_V1_Part]
    let head: String
    switch entry.kind {
    case .user(let user):
      head = "user"
      partsOf = [.with { $0.text = user.text }]
    case .assistant(let ai):
      head = "assistant"
      partsOf = ai.parts
    case .notice(let notice):
      head = "notice"
      partsOf = [.with { $0.text = notice.text }]
    case nil:
      head = "?"
      partsOf = []
    }
    var parts: [String] = []
    for part in partsOf {
      switch part.kind {
      case .text(let t): parts.append("text(\(t.prefix(60)))")
      case .tool(let c): parts.append("tool(\(c.name) summary=\(c.summary.prefix(30)) result=\(c.hasResult ? "y" : "n"))")
      case .reasoning(let r): parts.append("thinking(\(r.text.prefix(40)))")
      case .image, nil: break
      }
    }
    return "\(head)[\(entry.id.suffix(6))] \(parts.joined(separator: " "))"
  }

  actor OpenedStream {
    var events: [Bridge_V1_ProjectedEvent] = []
    var error: String?
    var isEmpty: Bool {
      events.isEmpty
    }
    func recordError(_ message: String) {
      error = message
    }
    func append(_ e: Bridge_V1_ProjectedEvent) {
      events.append(e)
    }
    var kinds: [String] {
      events.map { event in
        switch event.kind {
        case .list(let l): "list(\(l.entries.count)条 more=\(l.more))"
        case .appended: "appended"
        case .updated: "updated"
        case .liveDelta: "live_delta"
        case .liveReset: "live_reset"
        case .prompt: "prompt"
        case .resolved: "resolved"
        case nil: "nil"
        }
      }
    }
  }

  /// 开一条流只取首条整串（服务契约：首条必为整串），拿到就取消它。
  /// 终端表是事件归约（最终一致）：created 事件与 core 侧可见性有毫秒级窗口，open 撞上 NOT_FOUND
  /// 就退避重试（手机端同语义）。
  func firstList(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, terminal: String
  ) async throws -> Bridge_V1_ProjectedList? {
    let opened = OpenedStream()
    let watching = Task {
      for _ in 0..<30 {
        do {
          try await chat.openProjected(
            request: .init(message: .with { $0.terminal = terminal }), options: options
          ) { stream in
            for try await event in stream.messages { await opened.append(event) }
          }
          return
        } catch is CancellationError {
          return
        } catch {
          await opened.recordError(String(describing: error))
          try? await Task.sleep(for: .seconds(1))
        }
      }
    }
    defer { watching.cancel() }
    #expect(try await waitUntil(.seconds(30)) { await opened.isEmpty == false }, "30 秒内没等到首条整串")
    let events = await opened.events
    guard case .list(let list)? = events.first?.kind else { return nil }
    return list
  }

  /// 会话文件现在投影出的整串（与打开会话同一个读法）；读不了按空算。
  func projectedEntries(path: URL) -> [ProjectedEntry] {
    (try? readProjectionRead(path: path.path).projection.entries) ?? []
  }

  @Test func liveOpenReadsTheRealSession() async throws {
    // 真链路：HcClient（真 hc）→ HcChatSource（真 ~/.claude，打开时整读一次）→ BridgeServer
    let hcClient = HcClient(options: .init(command: [Self.hcBin, "connect"]))
    let chatSource = HcChatSource(hc: hcClient)
    // 真 hasTranscript 装配（05 票 mac app 同款）
    let agents = HcAgentSource(hc: hcClient, hasTranscript: { pid in
      resolveSession(pid: pid)?.transcriptPath != nil
    })
    await agents.start()

    // 起一个真 claude（交互模式才写会话；本仓库目录已信任）
    _ = try await hc(
      "run", "--bg", "--name", "swift03claude", "--cwd", Self.repoRoot,
      NSHomeDirectory() + "/.bun/bin/claude"
    )
    var claude: String? = nil
    defer {
      // 兜底清理（异常路径）；成功路径在测试尾部显式 await 杀
      if let c = claude { Task { try? await self.hc("kill", c) } }
    }
    claude = try await address(named: "swift03claude", timeout: .seconds(20))
    #expect(claude != nil)
    // 就绪闸门：booting 中的 claude 会丢 send（hc skill 明示）；等它上报过状态
    var ready = false
    for _ in 0..<300 where !ready {
      ready = await hcState(of: claude ?? "") == "idle"
      try await Task.sleep(for: .milliseconds(300))
    }
    #expect(ready)

    let server = try await BridgeServer.start(agents: agents, chat: chatSource)
    defer { server.stop() }
    defer { Task { await agents.stop() } }

    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { grpc in
      let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
      let terminalId = claude ?? ""
      // 现在这个终端的会话（号 + 文件）；还没落盘时文件是 nil
      func session() async -> ResolvedSession? {
        await resolveSession(pid: await hcClient.get(terminalId)?.foreground?.pid ?? 0)
      }
      /// 重新打开一次，整串里的条目（人读摘要，供对拍）。
      func reopenedSummary() async throws -> [String] {
        try await firstList(chat, terminal: terminalId)?.entries.map { self.describe($0) } ?? []
      }

      // ① 空会话也是一条整串
      #expect(try await reopenedSummary().isEmpty)
      // ② 说一句话，等这一轮落盘（user + assistant 都在文件里）
      try await hc("send", terminalId, "你好，请只回一个字：好")
      #expect(try await waitUntil(.seconds(120)) {
        guard let path = await session()?.transcriptPath else { return false }
        return self.projectedEntries(path: path).count >= 2
      })
      // ③ 重新打开：整串里是这一轮（对拍证据，与 herdr-chat-dump --chat 人读输出人工核对）
      let firstRound = try await reopenedSummary()
      for line in firstRound { print("LIVE 对拍 \(line)") }
      #expect(firstRound.count >= 2, "重开整串应含第一轮 user+assistant，实际 \(firstRound)")

      // ④ /clear：开着的流不会自己清空；重新打开看到的是新会话（空）
      let oldSessionId = await session()?.sessionId
      try await hc("send", terminalId, "/clear")
      #expect(try await waitUntil(.seconds(60)) {
        let sid = await session()?.sessionId
        return sid != nil && sid != oldSessionId
      })
      #expect(try await reopenedSummary().isEmpty, "/clear 之后重新打开应是空会话")
    }
    // 成功路径：显式杀干净
    _ = try? await hc("kill", claude ?? "")
  }

  // MARK: - 04 票写路径 live（Send/Interrupt/Label）

  private struct ProbeNotSpawnedError: Error {}

  /// 04 票三个写路径用例共用的装配（与 03 live 测试同款：真 hc + 真 ~/.claude +
  /// 05 票 mac app 同款 hasTranscript）。
  func withLiveWorld(_ body: (BridgeServer, HcClient) async throws -> Void) async throws {
    let hcClient = HcClient(options: .init(command: [Self.hcBin, "connect"]))
    let chatSource = HcChatSource(hc: hcClient)
    let agents = HcAgentSource(hc: hcClient, hasTranscript: { pid in
      resolveSession(pid: pid)?.transcriptPath != nil
    })
    await agents.start()
    let server = try await BridgeServer.start(agents: agents, chat: chatSource)
    do {
      try await body(server, hcClient)
    } catch {
      server.stop()
      await agents.stop()
      throw error
    }
    server.stop()
    await agents.stop()
  }

  /// hc get --json → status.state（就绪判定用；宽匹配整段 JSON 会误中 title/cwd 里的字样）。
  func hcState(of terminal: String) async -> String? {
    guard let out = try? await hc("get", "--json", terminal),
      let data = out.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let status = json["status"] as? [String: Any]
    else { return nil }
    return status["state"] as? String
  }

  /// 起真 claude 探针（交互模式才写会话）并等它上报过状态（booting 中的会丢 send）；
  /// 名字带 UUID 前缀防同名胜留终端（03 票踩坑；hc --name 只收 a-z 0-9 - _ .，
  /// UUID 大写十六进制必须 lowercased）。成功与异常路径都同步收尾——fire-and-forget
  /// 的 kill 在测试进程退出时可能没送达，会残留在用户真机上。
  func withClaudeProbe(_ label: String, _ body: (String) async throws -> Void) async throws {
    let name = "swift04\(label)-\(UUID().uuidString.prefix(6).lowercased())"
    _ = try await hc(
      "run", "--bg", "--name", name, "--cwd", Self.repoRoot,
      NSHomeDirectory() + "/.bun/bin/claude"
    )
    guard let terminal = try await address(named: name, timeout: .seconds(20)) else {
      throw ProbeNotSpawnedError()
    }
    var ready = false
    for _ in 0..<300 where !ready {
      ready = await hcState(of: terminal) == "idle"
      try await Task.sleep(for: .milliseconds(300))
    }
    #expect(ready, "claude 探针未就绪（90s 内没上报 idle）")
    guard ready else {
      _ = try? await hc("kill", terminal)
      return
    }
    do {
      try await body(terminal)
    } catch {
      _ = try? await hc("kill", terminal)
      throw error
    }
    _ = try? await hc("kill", terminal)
  }

  /// hc get --json → labels[key]（「Mac 侧 hc 读到同一份」的独立验证口，不走 bridge）。
  /// nil = 键不存在或输出不可解析。
  func hcLabel(of terminal: String, key: String) async throws -> String? {
    let out = try await hc("get", "--json", terminal)
    guard let data = out.data(using: .utf8),
      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let labels = json["labels"] as? [String: Any]
    else { return nil }
    return labels[key] as? String
  }

  @Test func liveSendReplyShowsUpOnReopen() async throws {
    try await withLiveWorld { server, hcClient in
      try await withClaudeProbe("send") { terminal in
        try await withGRPCClient(
          transport: .http2NIOPosix(
            target: .ipv4(host: server.host, port: server.port),
            transportSecurity: .plaintext
          )
        ) { grpc in
          let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
          /// 重新打开一次，整串的条数。
          func reopenedCount() async throws -> Int {
            try await firstList(chat, terminal: terminal)?.entries.count ?? 0
          }
          /// 现在这个会话文件投影出的条数（没落盘 = 0）。
          func messageCount() async -> Int {
            guard let path = await resolveSession(
              pid: await hcClient.get(terminal)?.foreground?.pid ?? 0
            )?.transcriptPath else { return 0 }
            return self.projectedEntries(path: path).count
          }

          #expect(try await reopenedCount() == 0)  // 空会话整串

          // ① 第一句经 gRPC Send 发出（jsonl 落盘的触发者是 bridge 的写路径）
          _ = try await chat.send(
            .with { $0.terminal = terminal; $0.text = "你好，请只回一个字：好" }, options: options
          )
          // ② 等第一轮完整落盘（user#1 + assistant#1 都在 jsonl 里才算回复完；
          //    状态闸门不可用：回合完成后 hc 上报 done 而非 idle，初态 idle 只在开机时出现）
          #expect(try await waitUntil(.seconds(120)) { await messageCount() >= 2 })
          // ③ 重新打开：整串里有第一轮（没有 Mods 上报，流上不实时出现，重开才看到）
          #expect(try await reopenedCount() >= 2, "重开整串应含第一轮 user+assistant")

          // ④ 写路径主体：再发一句，回复落盘后重开能看到
          _ = try await chat.send(
            .with { $0.terminal = terminal; $0.text = "只回复两个字：透传" }, options: options
          )
          #expect(try await waitUntil(.seconds(120)) { await messageCount() >= 4 })
          #expect(try await reopenedCount() >= 4, "重开整串应含两轮")
        }
      }
    }
  }

  @Test func liveInterruptStopsWorkingSession() async throws {
    try await withLiveWorld { server, hcClient in
      try await withClaudeProbe("brk") { terminal in
        try await withGRPCClient(
          transport: .http2NIOPosix(
            target: .ipv4(host: server.host, port: server.port),
            transportSecurity: .plaintext
          )
        ) { grpc in
          let chat = Bridge_V1_ChatService.Client(wrapping: grpc)
          // 纯文本长任务（不碰工具权限）：三遍数数让生成持续到 interrupt 落地
          _ = try await chat.send(
            .with {
              $0.terminal = terminal
              $0.text = "从1慢慢数到150，每个数字单独一行，全部数完后从头再完整重复两遍（共三遍）。不要使用任何工具，不要提前结束。"
            }, options: options
          )
          let working = try await waitUntil(.seconds(60)) {
            await hcClient.get(terminal)?.status?.state == .working
          }
          #expect(working, "长任务应让会话进入 working")
          guard working else { return }

          _ = try await chat.interrupt(.with { $0.terminal = terminal }, options: options)
          // 打断生效 = 脱离 working 落回终态（实测 interrupt 后 hc 上报 done：
          // 回合被掐也算「这轮结束」；idle 是完整回复后的常态——两者都收）
          let settled = try await waitUntil(.seconds(60)) {
            let state = await hcClient.get(terminal)?.status?.state
            return state == .idle || state == .done
          }
          #expect(settled, "interrupt 后应脱离 working 落回终态")
          let finalState = await hcClient.get(terminal)?.status?.state
          print("LIVE interrupt 后状态 \(finalState?.raw ?? "nil")")

          // 自然跑完会有 3 个「150」行；被掐 < 3（区分打断生效 vs 任务自己跑完）
          let pid = await hcClient.get(terminal)?.foreground?.pid ?? 0
          let transcript = resolveSession(pid: pid)?.transcriptPath
          #expect(transcript != nil, "长任务会话应有 transcript")
          if let transcript {
            let entries = try readProjectionRead(path: transcript.path).projection.entries
            let lastAssistant: [ChatPart] = entries.reversed().lazy.compactMap {
              if case .assistant(let parts) = $0.kind { return parts } else { return nil }
            }.first ?? []
            let text = lastAssistant.compactMap {
              if case .text(let t) = $0 { return t } else { return nil }
            }.joined(separator: "\n")
            let fullPasses = text.components(separatedBy: "\n")
              .filter { $0.trimmingCharacters(in: .whitespaces) == "150" }.count
            print("LIVE interrupt 完成度：150 行 ×\(fullPasses)（满额 3 = 自然跑完）")
            #expect(fullPasses < 3, "三遍没数完才证明 interrupt 掐掉了生成")
          }
        }
      }
    }
  }

  @Test func liveLabelRoundTrip() async throws {
    try await withLiveWorld { server, _ in
      try await withClaudeProbe("lbl") { terminal in
        try await withGRPCClient(
          transport: .http2NIOPosix(
            target: .ipv4(host: server.host, port: server.port),
            transportSecurity: .plaintext
          )
        ) { grpc in
          let agents = Bridge_V1_AgentsService.Client(wrapping: grpc)
          // 设置 → Mac 侧 hc 读到同一份（自定义键，只测 Label 透传本身）
          _ = try await agents.label(
            .with { $0.terminal = terminal; $0.labels = ["bridge.probe": "swift04板"] }, options: options
          )
          var macRead: String? = nil
          let setSeen = try await waitUntil(.seconds(30)) {
            macRead = try? await self.hcLabel(of: terminal, key: "bridge.probe")
            return macRead == "swift04板"
          }
          #expect(setSeen, "hc get 应读到 labels[bridge.probe]=swift04板，实际 \(macRead ?? "nil")")

          // 删除（空串）→ Mac 侧也清掉
          _ = try await agents.label(
            .with { $0.terminal = terminal; $0.labels = ["bridge.probe": ""] }, options: options
          )
          let goneSeen = try await waitUntil(.seconds(30)) {
            let value = try? await self.hcLabel(of: terminal, key: "bridge.probe")
            return value == nil || value?.isEmpty == true
          }
          #expect(goneSeen, "空串 label 删除后 hc get 不应再有 bridge.probe")
        }
      }
    }
  }
}
