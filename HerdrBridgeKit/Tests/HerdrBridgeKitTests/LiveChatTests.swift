import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 读路径 live 集成（工单 03 验收项）——默认跳过，`HC_LIVE=1 swift test --filter LiveChatTests`
/// 才跑：对真 claude 终端走完整链路（真 hc + 真 ~/.claude），验证 Open 快照、
/// 实时增量、会话切换 reset；快照摘要打印出来与 bun bridge `--chat` 人读输出对拍。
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
    return String(data: data, encoding: .utf8) ?? ""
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

  /// 消息的人读摘要（与 bun --chat 输出对拍用）。
  func describe(_ m: Herdr_Chat_V1_ChatMessage) -> String {
    let head = m.role == .user ? "user" : "assistant"
    var parts: [String] = []
    for part in m.parts {
      switch part.kind {
      case .text(let t): parts.append("text(\(t.prefix(60)))")
      case .tool(let c): parts.append("tool(\(c.name) summary=\(c.summary.prefix(30)) result=\(c.hasResult ? "y" : "n"))")
      case nil: break
      }
    }
    return "\(head)[\(m.id.suffix(6))] \(parts.joined(separator: " "))"
  }

  actor OpenedStream {
    var events: [Herdr_Chat_V1_ChatEvent] = []
    var error: String?
    var isEmpty: Bool {
      events.isEmpty
    }
    func recordError(_ message: String) {
      error = message
    }
    func append(_ e: Herdr_Chat_V1_ChatEvent) {
      events.append(e)
    }
    var kinds: [String] {
      events.map { event in
        switch event.kind {
        case .snapshot(let s): "snapshot(\(s.messages.count)条 more=\(s.more))"
        case .append(let m): "append(\(m.role == .user ? "user" : "assistant"))"
        case .update: "update"
        case .reset: "reset"
        case .prompt: "prompt"
        case nil: "nil"
        }
      }
    }
  }

  @Test func liveOpenIncrementalAndSessionSwitch() async throws {
    // 真链路：HcClient（真 hc）→ ChatHub（真 ~/.claude）→ HcChatSource → BridgeServer
    let hcClient = HcClient(options: .init(command: [Self.hcBin, "connect"]))
    let hub = ChatHub(options: .init())  // 真实默认间隔（2s 轮询 + 500ms 会话监视）
    let chatSource = HcChatSource(hc: hcClient, hub: hub)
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
      let out = (try? await self.hc("get", "--json", claude ?? "")) ?? ""
      ready = out.contains("idle")
      try await Task.sleep(for: .milliseconds(300))
    }
    #expect(ready)

    let server = try await BridgeServer.start(agents: agents, chat: chatSource)
    defer { server.stop() }
    defer { Task { await hub.stop() } }
    defer { Task { await agents.stop() } }

    try await withGRPCClient(
      transport: .http2NIOPosix(
        target: .ipv4(host: server.host, port: server.port),
        transportSecurity: .plaintext
      )
    ) { grpc in
      let chat = Herdr_Chat_V1_ChatService.Client(wrapping: grpc)
      let opened = OpenedStream()
      let terminalId = claude ?? ""
      // 终端表是事件归约（最终一致）：created 事件与 core 侧可见性有毫秒级窗口，
      // open 撞上 NOT_FOUND 就退避重试（手机端同语义）
      let watching = Task {
        for _ in 0..<30 {
          do {
            try await chat.open(
              request: .init(message: .with { $0.terminal = terminalId }), options: options
            ) { stream in
              for try await event in stream.messages {
                await opened.append(event)
              }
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

      // ① 首条快照必到（空会话也是一条快照）
      #expect(try await waitUntil(.seconds(30)) {
        await opened.isEmpty == false
      })
      // jsonl 在首条消息后才落盘：先说一句话落盘，再重开流拿真订阅（bun 同语义：
      // 未落盘会话 = 空页无订阅，重开才有历史）
      try await hc("send", claude ?? "", "你好，请只回一个字：好")
      #expect(try await waitUntil(.seconds(120)) {
        await resolveSession(pid: await hcClient.get(claude ?? "")?.foreground?.pid ?? 0)?
          .transcriptPath != nil
      })
      watching.cancel()
      let reopened = OpenedStream()
      let watching2 = Task {
        for _ in 0..<30 {
          do {
            try await chat.open(
              request: .init(message: .with { $0.terminal = terminalId }), options: options
            ) { stream in
              for try await event in stream.messages {
                await reopened.append(event)
              }
            }
            return
          } catch is CancellationError {
            return
          } catch {
            try? await Task.sleep(for: .seconds(1))
          }
        }
      }
      defer { watching2.cancel() }

      // 发一句话等 append（user 回声 + assistant 回复）
      try await hc("send", claude ?? "", "只回复两个字：对拍")
      #expect(try await waitUntil(.seconds(120)) {
        let kinds = await reopened.kinds
        return kinds.filter { $0.hasPrefix("append(assistant)") }.count >= 1
      })
      let kindsNow = await reopened.kinds
      print("LIVE 事件序列 \(kindsNow)")
      let events = await reopened.events
      for event in events {
        if case .snapshot(let s) = event.kind {
          // 对拍证据：打印快照摘要（与 bun --chat 输出人工核对，记录进工单）
          for m in s.messages {
            print("LIVE 对拍 \(self.describe(m))")
          }
        }
      }

      // ② /clear → 会话切换 → 同流 reset + 新快照
      try await hc("send", claude ?? "", "/clear")
      #expect(try await waitUntil(.seconds(60)) {
        let kinds = await reopened.kinds
        return kinds.contains("reset") && kinds.filter { $0.hasPrefix("snapshot") }.count >= 2
      })
      let finalKinds = await reopened.kinds
      let resetIndex = finalKinds.firstIndex(of: "reset") ?? -1
      let secondSnapshot = finalKinds.dropFirst(resetIndex + 1).firstIndex { $0.hasPrefix("snapshot") } ?? -1
      #expect(resetIndex >= 0 && secondSnapshot > resetIndex)  // reset 后同流来了新快照
    }
    // 成功路径：等 claude 退出后收尾（/clear 后它还在），显式杀干净
    _ = try? await hc("kill", claude ?? "")
  }
}
