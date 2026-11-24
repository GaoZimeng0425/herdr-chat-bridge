import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 12：读屏兜底端到端。
/// 同 10 票的 seam（fake hc + 临时 claude 目录 + loopback gRPC + hook 端点）：fake hc 报 blocked、
/// 屏幕由 FAKE_SCREEN_FILE 现读、按键记进 FAKE_REQ_LOG；断言只落在 gRPC 流/响应与 hc 收到的请求上。
@Suite
struct ScreenFallbackTests {

  let pa = PermissionApprovalTests()
  let fast = PendingApprovals.Options(
    timeout: .seconds(60), resultPollInterval: .milliseconds(50),
    leaveBlockedGrace: .milliseconds(200), screenFallbackDelay: .milliseconds(100)
  )

  /// 测试的外部旋钮：屏幕文件（可随时改写）、hc 请求账本、hc 事件触发器。
  struct Rig {
    let screen: URL
    let requests: URL
    let trigger: URL
    let frames: URL

    init(screen text: String) throws {
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent("scr-\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      screen = dir.appendingPathComponent("screen.txt")
      requests = dir.appendingPathComponent("requests.ndjson")
      trigger = dir.appendingPathComponent("go")
      frames = dir.appendingPathComponent("frames.ndjson")
      try text.write(to: screen, atomically: true, encoding: .utf8)
      let leave: HcJSON = [
        "jsonrpc": "2.0", "method": "event", "params": [
          "seq": 101, "terminal": "t1", "type": "status",
          "data": ["status": ["app": "claude-code", "state": "idle"], "reported": true],
        ],
      ]
      try (String(decoding: leave.encoded(), as: UTF8.self) + "\n").write(to: frames, atomically: true, encoding: .utf8)
    }

    var env: [String: String] {
      [
        "FAKE_SCREEN_FILE": screen.path, "FAKE_REQ_LOG": requests.path,
        "FAKE_FRAMES": frames.path, "FAKE_FRAMES_WAIT_FILE": trigger.path,
      ]
    }

    /// hc 推一条 status：blocked → idle。
    func leaveBlocked() { FileManager.default.createFile(atPath: trigger.path, contents: nil) }

    /// hc 收到的 terminal.keys 按键序列（按到达顺序）。
    func pressedKeys() -> [[String]] {
      let text = (try? String(contentsOf: requests, encoding: .utf8)) ?? ""
      return text.split(separator: "\n").compactMap { line in
        guard let json = HcJSON.parse(Data(line.utf8)), json["method"]?.string == "terminal.keys",
          case .array(let keys)? = json["params"]?["keys"]
        else { return nil }
        return keys.compactMap(\.string)
      }
    }
  }

  var trustScreen: String {
    get throws {
      let url = try #require(Bundle.module.resourceURL?.appendingPathComponent("screens/trust-folder.txt"))
      return try String(contentsOf: url, encoding: .utf8)
    }
  }

  func answer(
    _ chat: Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>, requestId: String, option: Int32
  ) async throws {
    _ = try await chat.answerPrompt(
      .with {
        $0.terminal = "t1"
        $0.requestID = requestId
        $0.screen = .with { $0.option = option }
      },
      options: pa.base.options
    )
  }

  // MARK: - 推送与作答

  @Test func blockedWithoutHookPushesScreenPromptAndAnswerPressesKeys() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        guard case .screen(let screen)? = shown.content else {
          Issue.record("应为屏幕兜底类，实际 \(String(describing: shown.content))")
          return
        }
        #expect(screen.screen.contains("Is this a project you created or one you trust?"))
        #expect(!screen.screen.hasSuffix("\n"))
        #expect(screen.options.map(\.label) == ["No, exit", "Yes, I trust this folder"])

        // 选项越界 / 载荷类型不符 → INVALID_ARGUMENT，不按键
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 5) } == .invalidArgument)
        #expect(await pa.code { try await pa.answer(chat, requestId: shown.requestID, allow: true) } == .invalidArgument)
        #expect(rig.pressedKeys().isEmpty)

        try await answer(chat, requestId: shown.requestID, option: 1)
        #expect(rig.pressedKeys() == [["down", "enter"]])
        await pa.eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.requestID == shown.requestID)
        #expect(await log.resolved.first?.outcome == .answered)
        // 再答：已处理，不再按键
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 1) } == .aborted)
        #expect(rig.pressedKeys().count == 1)
      }
    }
  }

  @Test func unparseableScreenShowsRawTextWithoutOptions() async throws {
    let rig = try Rig(screen: "Something unexpected happened\nPress any key\n")
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        #expect(shown.screen.screen == "Something unexpected happened\nPress any key")
        #expect(shown.screen.options.isEmpty)
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 0) } == .invalidArgument)
        #expect(rig.pressedKeys().isEmpty)
      }
    }
  }

  @Test func screenChangedBeforeAnswerAbortsWithoutKeys() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        // 电脑上已经处理掉、换成了别的框
        try " ❯ 1. Allow\n   2. Deny\n".write(to: rig.screen, atomically: true, encoding: .utf8)
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 1) } == .aborted)
        #expect(rig.pressedKeys().isEmpty)
        await pa.eventually("旧卡 resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .answeredElsewhere)
      }
    }
  }

  @Test func cursorMovedOnComputerIsHonouredAtAnswerTime() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        // 有人在电脑上把光标移到了第二项（选项不变）
        let moved = try trustScreen
          .replacingOccurrences(of: " ❯ No, exit", with: "   No, exit")
          .replacingOccurrences(of: "   Yes, I trust this folder", with: " ❯ Yes, I trust this folder")
        try moved.write(to: rig.screen, atomically: true, encoding: .utf8)
        try await answer(chat, requestId: shown.requestID, option: 0)
        #expect(rig.pressedKeys() == [["up", "enter"]])
      }
    }
  }

  @Test func answeredScreenIsNotReRaisedWhileTerminalStillReportsBlocked() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        try await answer(chat, requestId: shown.requestID, option: 1)
        // hc 的状态更新晚到（屏幕上还是旧框）：冷却期内不能再弹一张同样的卡
        try await Task.sleep(for: .milliseconds(700))
        #expect(await log.prompts.count == 1)
      }
    }
  }

  @Test func failedKeyPressKeepsPromptForRetry() async throws {
    let rig = try Rig(screen: try trustScreen)
    let env = rig.env.merging(["FAKE_FAIL_METHODS": "terminal.keys"]) { _, new in new }
    try await pa.withWorld(hcEnv: env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 1) } == .unavailable)
        // 卡还在，可以再试（不是「已处理」）
        #expect(await pa.code { try await answer(chat, requestId: shown.requestID, option: 1) } == .unavailable)
        #expect(await log.resolved.isEmpty)
      }
    }
  }

  // MARK: - 结束信号

  @Test func hcLeavingBlockedResolvesAnsweredElsewhere() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        rig.leaveBlocked()
        await pa.eventually("prompt.resolved") { await log.resolved.count == 1 }
        #expect(await log.resolved.first?.outcome == .answeredElsewhere)
        try await Task.sleep(for: .milliseconds(400))
        #expect(await log.prompts.count == 1)  // 离开 blocked 后不再兜底
      }
    }
  }

  @Test func hookRequestSupersedesScreenPrompt() async throws {
    let rig = try Rig(screen: try trustScreen)
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: fast) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        await pa.eventually("屏幕兜底 prompt.shown") { await log.prompts.count == 1 }
        let screenPrompt = try #require(await log.prompts.first)
        let hook = try pa.postHook(world)
        await pa.eventually("hook 卡出现、兜底卡撤掉") {
          let (shown, resolved) = (await log.prompts.count, await log.resolved.count)
          return shown == 2 && resolved == 1
        }
        #expect(await log.resolved.first?.requestID == screenPrompt.requestID)
        #expect(await log.resolved.first?.outcome == .cancelled)
        let hookPrompt = try #require(await log.prompts.last)
        #expect(hookPrompt.permission.toolName == "Bash")
        try await pa.answer(chat, requestId: hookPrompt.requestID, allow: true)
        #expect(await pa.reply(of: hook).status == 200)
      }
    }
  }

  @Test func hookPendingMeansNoScreenFallback() async throws {
    let rig = try Rig(screen: try trustScreen)
    let slow = PendingApprovals.Options(
      timeout: .seconds(60), resultPollInterval: .milliseconds(50),
      leaveBlockedGrace: .milliseconds(200), screenFallbackDelay: .milliseconds(600)
    )
    try await pa.withWorld(hcEnv: rig.env, approvalOptions: slow) { world in
      try await pa.client(world) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = pa.openStream(chat, log: log)
        defer { stream.cancel() }
        let hook = try pa.postHook(world)
        await pa.eventually("hook 卡") { await log.prompts.count == 1 }
        try await Task.sleep(for: .milliseconds(900))
        #expect(await log.prompts.count == 1)
        #expect(await log.prompts.first?.permission.toolName == "Bash")
        hook.terminate()
      }
    }
  }

  // MARK: - ReadScreen

  @Test func readScreenPassesThroughHcRead() async throws {
    let rig = try Rig(screen: "line one\nline two\n")
    try await pa.withWorld(hcEnv: rig.env) { world in
      try await pa.client(world) { chat, _ in
        let reply = try await chat.readScreen(.with { $0.terminal = "t1"; $0.lines = 30 }, options: pa.base.options)
        #expect(reply.screen == "line one\nline two\n")
        let request = (try? String(contentsOf: rig.requests, encoding: .utf8))?
          .split(separator: "\n").compactMap { HcJSON.parse(Data($0.utf8)) }
          .first { $0["method"]?.string == "terminal.read" }
        #expect(request?["params"]?["lines"] == .number(30))
      }
    }
  }
}
