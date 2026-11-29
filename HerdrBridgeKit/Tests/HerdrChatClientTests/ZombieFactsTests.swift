import Foundation
import GRPCCore
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing
@testable import HerdrChatClient

/// 06 票真机踩坑的 iOS 复刻实证：服务端优雅停机 + 同端口重启后，grpc-swift-2 客户端在
/// 流自身终止之外的恢复面。本文件先钉 **库行为事实**（探针），BridgeClientService 的恢复
/// 纪律（租约重发 + 传输层重建）以这些事实为依据；正式验收在 RecoveryDisciplineTests。
///
/// FACT-1 的服务端一侧已经变了：早期停机后在飞的流会僵尸挂死（GOAWAY 不杀在流，服务端也
/// 不收尾）；现在 bridge 停机时服务端以 UNAVAILABLE（`stream_cancelled`）结束在飞的流。
/// 客户端的重开逻辑不依赖哪一种，仍按「出错和正常结束都能恢复」设计——所以 FACT-1 只打印
/// 留痕、不断言。
@Suite struct ZombieFactsTests {

  /// 收集 Watch 事件 + 流终止留痕的探针盒。
  actor Probe {
    var events: [String] = []
    var ended = false
    var endError: String?

    func append(_ s: String) { events.append(s) }
    func finish(_ err: String?) {
      ended = true
      endError = err
    }
  }

  func makeServer(port: Int) async throws -> (BridgeServer, InMemoryAgentSource, InMemoryChatSource) {
    let agents = InMemoryAgentSource(agents: [
      Bridge_V1_Agent.with { $0.terminal = "t1"; $0.title = "题"; $0.state = .idle }
    ])
    let chat = InMemoryChatSource()
    let server = try await BridgeServer.start(agents: agents, chat: chat, config: .init(port: port))
    return (server, agents, chat)
  }

  func authedWatchRequest() -> GRPCCore.ClientRequest<Bridge_V1_WatchRequest> {
    .init(message: Bridge_V1_WatchRequest())
  }

  /// 探针①：Watch 流在「服务端优雅停机 → 同端口重启」下的自发行为。
  @Test func watchStreamBehaviourAcrossServerRestart() async throws {
    let (server1, _, _) = try await makeServer(port: 0)
    let port = server1.port
    let probe = Probe()

    let client = GRPCClient(
      transport: try .http2NIOTS(
        target: .ipv4(host: "127.0.0.1", port: port), transportSecurity: .plaintext))
    let runTask = Task { try await client.runConnections() }
    defer { runTask.cancel() }

    let watchTask = Task {
      do {
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        try await agents.watch(request: authedWatchRequest()) { stream in
          for try await event in stream.messages {
            await probe.append(event.kind != nil ? "event" : "empty")
          }
          await probe.finish(nil)  // 流正常结束（停机时服务端现在以 UNAVAILABLE 收尾，走下面的 catch）
        }
      } catch {
        await probe.finish("\(error)")
      }
    }
    defer { watchTask.cancel() }

    // 基线：快照到达（连接健康）——探针地基先钉住
    #expect(await waitUntil("首条快照") { await probe.events.count >= 1 })

    // 菜单「停止→启动」等价物：旧服务端优雅停机，同端口新服务端
    server1.stop()
    _ = try await makeServer(port: port)

    // 观察窗 6s：流是否自发终止？（早期是僵尸、不终止；现在停机即以 UNAVAILABLE 结束。只留痕）
    try await Task.sleep(for: .seconds(6))
    let snapshot = await (probe.events.count, probe.ended, probe.endError)
    print("ZOMBIE-FACT-1 stream after 6s: events=\(snapshot.0) ended=\(snapshot.1) err=\(snapshot.2 ?? "-")")

    // 同一 client 上再发一条新 Watch：能否连上新服务端？
    let second = Probe()
    let secondTask = Task {
      do {
        let agents = Bridge_V1_AgentsService.Client(wrapping: client)
        try await agents.watch(request: authedWatchRequest()) { stream in
          for try await event in stream.messages {
            await second.append("event")
          }
          await second.finish(nil)
        }
      } catch {
        await second.finish("\(error)")
      }
    }
    defer { secondTask.cancel() }

    let gotSecond = await waitUntil("新 Watch 快照", timeout: 6) { await second.events.count >= 1 }
    let secondFacts = await (second.events.count, second.ended, second.endError)
    print("ZOMBIE-FACT-2 new RPC on same client: snapshot=\(gotSecond) events=\(secondFacts.0) ended=\(secondFacts.1) err=\(secondFacts.2 ?? "-")")
    // FACT-2 是租约纪律的支柱（新 RPC 自发换新连接）；库升级若失效，这里先红
    #expect(gotSecond, "FACT-2 失效：新 RPC 拿不到新服务端快照——租约重发纪律的地基变了，重看恢复设计")
  }

  // —— 测试工具 ——

  func waitUntil(
    _ what: String, timeout: TimeInterval = 5, _ cond: @Sendable () async -> Bool
  ) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await cond() { return true }
      try? await Task.sleep(for: .milliseconds(50))
    }
    return false
  }
}
