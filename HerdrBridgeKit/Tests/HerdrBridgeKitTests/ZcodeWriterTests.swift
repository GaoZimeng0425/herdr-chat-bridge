import Foundation
import GRPCCore
import HerdrBridgeKit
import Testing

/// ZcodeWriter（per-turn spawn + stream-json 解析 + 嗅探禁用 + 打断）：
/// 假 CLI 子进程回放录制的帧（fixtures/zcode_stream.jsonl），
/// 验收：发送 → 流式帧解析 → 块级追加 → 终态/usage；非零退出/超时的失败路径。
@Suite
struct ZcodeWriterTests {

  /// 断言通知收集器（跨线程）。
  final class NoteCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    var all: [String] {
      lock.lock(); defer { lock.unlock() }
      return items
    }
    func add(_ s: String) {
      lock.lock(); defer { lock.unlock() }
      items.append(s)
    }
  }

  private func waitUntil(
    _ timeout: Duration = .seconds(5),
    _ condition: @Sendable () async -> Bool
  ) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if await condition() { return true }
      try? await Task.sleep(for: .milliseconds(50))
    }
    return await condition()
  }

  /// 收集一个回合的事件直到 exited 收尾。
  private func collect(_ handle: ZcodeTurnHandle) async -> [ZcodeTurnEvent] {
    var events: [ZcodeTurnEvent] = []
    for await event in handle.events {
      events.append(event)
      if case .exited = event { break }
    }
    return events
  }

  // MARK: - 帧解析（纯逻辑）

  @Test func frameParserShapes() {
    let resumed = ZcStreamFrame.parse(
      Data("{\"type\":\"session.resumed\",\"payload\":{\"messageCount\":8}}".utf8)
    )
    #expect(resumed == .resumed(messageCount: 8))
    let delta = ZcStreamFrame.parse(
      Data(
        "{\"type\":\"model.streaming\",\"payload\":{\"assistantMessageId\":\"m1\",\"delta\":\"hi\",\"done\":false,\"kind\":\"text\"}}"
          .utf8
      )
    )
    #expect(delta == .streaming(messageId: "m1", delta: "hi", done: false))
    let result = ZcStreamFrame.parse(
      Data(
        "{\"type\":\"result\",\"response\":\"ok\",\"usage\":{\"inputTokens\":1,\"outputTokens\":2,\"totalTokens\":3}}"
          .utf8
      )
    )
    #expect(
      result == .result(response: "ok", usage: ZcUsage(inputTokens: 1, outputTokens: 2, totalTokens: 3))
    )
    // 未知类型不炸（.other），坏行 nil
    #expect(
      ZcStreamFrame.parse(Data("{\"type\":\"future.thing\"}".utf8)) == .other(type: "future.thing")
    )
    #expect(ZcStreamFrame.parse(Data("not-json".utf8)) == nil)
  }

  // MARK: - 发送全链路（假 CLI）

  @Test func sendAcceptedAggregatesBlocksAndReportsUsage() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_FRAMES": ZcodeWriteScaffold.framesPath,
      "FAKE_ZCODE_FRAME_GAP_MS": "20",
    ])
    let handle = try await scaffold.writer.send(
      sessionId: "sess_writer_test", directory: "/tmp", text: "你好 zcode"
    )
    let events = await collect(handle)
    // 块级追加：两段 delta 聚到同一 assistantMessageId（spike 02：按 id 聚合、delta 追加）
    let texts = events.compactMap {
      if case .assistantText(let id, let text) = $0, id == "msg_out_1" { return text }
      return nil
    }
    #expect(texts.last == "你好，这里是回复。")
    #expect(texts.count >= 2)
    // 终态 + usage（result 帧）
    guard case .completed(let response, let usage)? = events.first(where: {
      if case .completed = $0 { return true } else { return false }
    }) else {
      Issue.record("缺 completed 事件: \(events)")
      return
    }
    #expect(response == "你好，这里是回复。")
    #expect(usage?.totalTokens == 27_038)
    #expect(events.last == .exited(code: 0))
    // argv 序（-p 吞后续旗标的陷阱：--resume 在前、-p 的值紧跟其后）
    #expect(
      scaffold.argvLines() == [
        "--resume", "sess_writer_test", "-p", "你好 zcode", "--output-format", "stream-json",
      ]
    )
    // 四 env 配方送达子进程；凭据副本可读
    let envLines = scaffold.envLines()
    for name in [
      "ZCODE_CREDENTIALS_FILE", "ZCODE_CREDENTIAL_SECRET",
      "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE", "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE",
    ] {
      #expect(
        envLines.contains { $0 == "\(name)=set" || $0.hasPrefix("\(name)=set|len=") },
        "\(name) 未送达"
      )
    }
    // 回合收尾后不占会话
    #expect(await waitUntil { !(await scaffold.writer.isBusy("sess_writer_test")) })
  }

  @Test func concurrentSendOnSameSessionIsRejected() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_FRAMES": ZcodeWriteScaffold.framesPath,
      "FAKE_ZCODE_FRAME_GAP_MS": "150",  // ~1.4s 回合窗口
    ])
    _ = try await scaffold.writer.send(
      sessionId: "sess_writer_test", directory: "/tmp", text: "第一句"
    )
    do {
      _ = try await scaffold.writer.send(
        sessionId: "sess_writer_test", directory: "/tmp", text: "第二句"
      )
      Issue.record("同会话在途时第二条 send 应被拒")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
    }
  }

  @Test func configFailureSurfacesAndDisablesWritePath() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_EXIT": "1",
      "FAKE_ZCODE_STDERR": "Error: Select a model before sending a message",
    ])
    do {
      _ = try await scaffold.writer.send(
        sessionId: "sess_writer_test", directory: "/tmp", text: "hi"
      )
      Issue.record("CLI 配置性失败应把 send 打成失败")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
      #expect(error.message.contains("Select a model"))
    }
    // 嗅探守卫：识别出的配置失效 → 禁用；后续 send 直接拒绝、不再 spawn
    #expect(await scaffold.writer.disabledReason != nil)
    do {
      _ = try await scaffold.writer.send(
        sessionId: "sess_writer_test", directory: "/tmp", text: "再试"
      )
      Issue.record("禁用后 send 应 UNAVAILABLE")
    } catch let error as RPCError {
      #expect(error.code == .unavailable)
    }
    #expect(scaffold.argvLines().count == 6)  // 只有第一次 spawn 的 argv
  }

  @Test func disableNotificationFiresOnce() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_EXIT": "1",
      "FAKE_ZCODE_STDERR": "Error: Select a model before sending a message",
    ])
    let notes = NoteCollector()
    await scaffold.writer.setOnDisabled { notes.add($0) }
    do { _ = try await scaffold.writer.send(sessionId: "s1", directory: "/tmp", text: "a") }
    catch {}
    do { _ = try await scaffold.writer.send(sessionId: "s2", directory: "/tmp", text: "b") }
    catch {}
    #expect(notes.all.count == 1)  // 通知一次，不刷屏
    #expect(notes.all.first?.contains("Select a model") == true)
  }

  @Test func acceptTimeoutKillsProcessAndFailsSend() async throws {
    let scaffold = try ZcodeWriteScaffold.build(
      extraCliEnv: ["FAKE_ZCODE_HANG": "1"],
      acceptTimeout: .milliseconds(600)
    )
    do {
      _ = try await scaffold.writer.send(
        sessionId: "sess_writer_test", directory: "/tmp", text: "hi"
      )
      Issue.record("无帧挂死应超时失败")
    } catch let error as RPCError {
      #expect(error.code == .deadlineExceeded)
    }
    // 挂死子进程被杀、inFlight 清空
    #expect(await waitUntil { !(await scaffold.writer.isBusy("sess_writer_test")) })
  }

  @Test func interruptSignalsOwnInFlightTurn() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_FRAMES": ZcodeWriteScaffold.framesPath,
      "FAKE_ZCODE_FRAME_GAP_MS": "20",
      "FAKE_ZCODE_TAIL_SLEEP_MS": "8000",  // 帧放完后回合仍长跑
    ])
    let handle = try await scaffold.writer.send(
      sessionId: "sess_writer_test", directory: "/tmp", text: "长任务"
    )
    #expect(await scaffold.writer.interrupt(sessionId: "sess_writer_test") == true)
    var sawExit = false
    var interruptReason = ""
    for await event in handle.events {
      if case .failed(let reason) = event { interruptReason = reason }
      if case .exited = event { sawExit = true; break }
    }
    #expect(sawExit)
    // 我方打断 ≠ 异常终止（评审 P3：文案要能区分主动打断）
    #expect(interruptReason.contains("已打断"))
    #expect(await waitUntil { !(await scaffold.writer.isBusy("sess_writer_test")) })
    // 无在途回合时 interrupt = 无害 no-op
    #expect(await scaffold.writer.interrupt(sessionId: "sess_writer_test") == false)
  }

  @Test func missingEnvFactoryIsUnavailable() async throws {
    let writer = ZcodeWriter(config: ZcodeWriter.Config(
      command: ["/usr/bin/python3", ZcodeWriteScaffold.fakeCliPath],
      envFactory: nil
    ))
    do {
      _ = try await writer.send(sessionId: "s", directory: "/tmp", text: "x")
      Issue.record("无凭据工厂应 UNAVAILABLE")
    } catch let error as RPCError {
      #expect(error.code == .unavailable)
    }
  }

  // MARK: - 受理后失败（评审 P2-2：验收子路径「非零退出的手机端反馈」）

  @Test func postAcceptFailureIsVisibleAndDoesNotDisable() async throws {
    let scaffold = try ZcodeWriteScaffold.build(extraCliEnv: [
      "FAKE_ZCODE_FRAMES": ZcodeWriteScaffold.framesPath,  // 先放帧（受理成立）
      "FAKE_ZCODE_EXIT": "1",  // 帧后异常退出
      "FAKE_ZCODE_STDERR": "provider 5xx unavailable",
    ])
    let handle = try await scaffold.writer.send(
      sessionId: "sess_writer_test", directory: "/tmp", text: "会失败的一句"
    )
    let events = await collect(handle)
    // 受理后失败：failed（原因可见）+ exited(1)，但非结构性错误不禁用写路径
    guard case .failed(let reason)? = events.first(where: {
      if case .failed = $0 { return true } else { return false }
    }) else {
      Issue.record("缺 failed 事件: \(events)")
      return
    }
    #expect(reason.contains("exit 1"))
    #expect(events.last == .exited(code: 1))
    #expect(await scaffold.writer.disabledReason == nil)
    #expect(await waitUntil { !(await scaffold.writer.isBusy("sess_writer_test")) })
  }

  // MARK: - 嗅探守卫识别器（评审 P3：未测分支直测）

  @Test func failureRecognizerFamilies() {
    #expect(
      ZcCliFailureRecognizer.disableReason(
        stderr: "Error: Select a model before sending a message", exitCode: 1
      )?.contains("Select a model") == true
    )
    #expect(
      ZcCliFailureRecognizer.disableReason(stderr: "Unknown option '--output-format'", exitCode: 1)
        != nil
    )
    #expect(
      ZcCliFailureRecognizer.disableReason(
        stderr: "Error: Bundled 与 Active ZCode Built-in Release 均不可用", exitCode: 1
      ) != nil
    )
    #expect(
      ZcCliFailureRecognizer.disableReason(stderr: "credential store unreadable", exitCode: 1)
        != nil
    )
    // 非结构性（provider 抖动等）：不禁用，下一发还有机会
    #expect(
      ZcCliFailureRecognizer.disableReason(stderr: "provider 5xx unavailable", exitCode: 1) == nil
    )
    #expect(ZcCliFailureRecognizer.disableReason(stderr: "", exitCode: 1) == nil)
  }
}
