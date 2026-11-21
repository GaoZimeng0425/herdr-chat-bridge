import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// zcode 写路径 live 集成（票 04 验收项）——默认跳过，
/// `ZCODE_LIVE=1 swift test --filter ZcodeWriteLiveTests` 才跑：真钥匙串 + 真凭据店
/// + 真 zcode.cjs + 真库，对 spike 自建会话走「手机发消息 → CLI 写库 → 增量回推」
/// 全链路（bridge 侧的完整验收；手机 UI 眼验另记）。
/// 串行：两个用例共用同一 spike 会话，并行会互相盖尾行（interrupt 留下的
/// user/NULL 尾行会让另一个用例的 settle 轮询永远等不到 finish）。
@Suite(
  .serialized,
  .enabled(if: ProcessInfo.processInfo.environment["ZCODE_LIVE"] == "1")
)
struct ZcodeWriteLiveTests {

  private func waitUntil(
    _ timeout: Duration = .seconds(30),
    _ condition: () async throws -> Bool
  ) async throws -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
      if try await condition() { return true }
      try await Task.sleep(for: .milliseconds(400))
    }
    return try await condition()
  }

  /// 真 writer：真 node 解释器 + live 四 env（钥匙串→env 副本→builtin/personal）。
  private func makeChat() throws -> (chat: ZcodeChatSource, writer: ZcodeWriter, poller: ZcodePoller) {
    let node = try #require(ZcodeCliLocator.nodePath(), "找不到 node 解释器（fnm/homebrew/PATH）")
    let support = FileManager.default.temporaryDirectory
      .appendingPathComponent("zcode-write-live-\(UUID().uuidString)", isDirectory: true)
    let factory = ZcodeTurnEnvFactory(deps: ZcodeTurnEnvFactory.liveDeps(supportDirectory: support))
    let poller = ZcodePoller(dbPath: ZcodeDb.defaultPath())
    let writer = ZcodeWriter(config: .init(
      command: [node, ZcodeCliLocator.cliPath],
      envFactory: factory,
      acceptTimeout: .seconds(60),
      log: { print("writer: \($0)") }
    ))
    let chat = ZcodeChatSource(
      dbPath: ZcodeDb.defaultPath(),
      log: { print("chat: \($0)") },
      poller: poller,
      writer: writer
    )
    return (chat, writer, poller)
  }

  private func spikeSession() throws -> ZcSessionRow? {
    let db = ZcodeDb(path: ZcodeDb.defaultPath())
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    return (try db.activeSessions(nowMs: nowMs)).first { $0.directory.contains("zcode-spike") }
  }

  /// 验收：手机发消息（这里用 gRPC 同款 source 调用）→ 回复经增量流长出 →
  /// 回合完成回 idle。输入栏 UI 部分由真机眼验。
  @Test func liveSendGrowsReplyViaIncrementalAndReturnsIdle() async throws {
    let (chat, _, _) = try makeChat()
    let session = try #require(try spikeSession(), "spike 会话不存在（先跑 spike 遗留或新建）")

    let opened = try await chat.open(terminal: session.id, limit: 5)

    // 事件收集放后台（短线回复可能一拍全到，前台等「收尾」再断言，防挂死）；
    // 跨线程计数走锁（收集 Task ↔ 测试主体）
    final class Collector: @unchecked Sendable {
      private let lock = NSLock()
      private var appends = 0
      private var text = ""
      var assistantAppends: Int {
        lock.lock(); defer { lock.unlock() }
        return appends
      }
      var lastText: String {
        lock.lock(); defer { lock.unlock() }
        return text
      }
      func record(_ t: String) {
        lock.lock(); defer { lock.unlock() }
        appends += 1
        text = t
      }
    }
    let collected = Collector()
    let collectTask = Task {
      for await event in opened!.events.stream {
        if case .append(let message) = event, message.role == .assistant {
          collected.record(message.parts.map(\.text).joined())
          print("live 增量：assistant 追加 #\(collected.assistantAppends)")
        }
      }
    }
    defer { collectTask.cancel(); opened!.events.cancel() }

    try await chat.send(terminal: session.id, text: "请回复一段三句话的话，介绍河流三角洲")

    // 回合完成回 idle：db 信号收尾（assistant + finish 落定），忙闸重开。
    // 增量事件比 db 迟一拍（轮询周期 2s）——settle 后再给收集器几个周期。
    let db = ZcodeDb(path: ZcodeDb.defaultPath())
    let settled = try await waitUntil(.seconds(120)) {
      if let signal = try db.lastMessageSignals()[session.id] {
        return !zcodeTurnInFlight(lastRole: signal.role, lastFinish: signal.finish)
      }
      return false
    }
    #expect(settled, "回合 120s 内没收尾（lastFinish 未落）")
    _ = try await waitUntil(.seconds(15)) { collected.assistantAppends >= 1 }
    let outcome = (try db.session(id: session.id))?.lastOutcome
    print("live 回合收尾：lastOutcome=\(outcome ?? "nil")，assistant 增量 \(collected.assistantAppends) 拍，尾文「\(collected.lastText.prefix(40))」")
    #expect(outcome == "completed")
    #expect(collected.assistantAppends >= 1, "增量流上没见到 assistant 回复")
  }

  /// 验收：自己 spawn 的回合可打断（SIGTERM）——db 终态 interrupted、presence
  /// 残留行按死 pid 失效（不幻影 working）、忙闸随后重开。
  @Test func liveInterruptOwnTurnSettlesAsInterrupted() async throws {
    let (chat, writer, _) = try makeChat()
    let session = try #require(try spikeSession(), "spike 会话不存在")
    _ = try await chat.open(terminal: session.id, limit: 1)  // 订阅（不必用）
    try await chat.send(
      terminal: session.id,
      text: "写一篇 900 字的关于河流三角洲的散文，慢慢写，写完整。"
    )
    // 等回合真正跑起来（db 出现 assistant 流式尾行）再打断
    let db = ZcodeDb(path: ZcodeDb.defaultPath())
    let streaming = try await waitUntil(.seconds(60)) {
      if let signal = try db.lastMessageSignals()[session.id] {
        return signal.role == "assistant" && signal.finish == nil
      }
      return false
    }
    #expect(streaming, "60s 内没等到 assistant 流式（回合没跑起来？）")

    try await chat.interrupt(terminal: session.id)
    let reaped = try await waitUntil(.seconds(20)) { !(await writer.isBusy(session.id)) }
    #expect(reaped, "打断后 writer 还在途")

    // db 终态：interrupted；presence 死 pid 不算在场（幻影 working 修复的实证）
    let outcomeSettled = try await waitUntil(.seconds(30)) {
      (try db.session(id: session.id))?.lastOutcome == "interrupted"
    }
    #expect(outcomeSettled, "打断后 lastOutcome 未落 interrupted")
    let stillPresent = try await waitUntil(.seconds(10)) {
      !(try db.presenceSessionIds().contains(session.id))
    }
    #expect(stillPresent, "死 pid 的 presence 行仍算在场（探活失效）")
  }
}
