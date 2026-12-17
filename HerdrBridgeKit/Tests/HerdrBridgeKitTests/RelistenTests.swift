import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 换个地址重听（技术方案 §7.2）：先起新的再停旧的；新的起不来旧的不动。
@Suite
struct RelistenTests {

  /// 能不能从一个服务端上拿到 Watch 的首条（起没起、还听不听）
  func serves(_ server: BridgeServer) async -> Bool {
    do {
      return try await withGRPCClient(
        transport: .http2NIOPosix(target: .ipv4(host: "127.0.0.1", port: server.port), transportSecurity: .plaintext)
      ) { client in
        var options = CallOptions.defaults
        options.timeout = .seconds(3)
        return try await Bridge_V1_AgentsService.Client(wrapping: client).watch(
          request: GRPCCore.ClientRequest(message: Bridge_V1_WatchRequest()), options: options
        ) { stream in
          for try await _ in stream.messages { return true }
          return false
        }
      }
    } catch {
      return false
    }
  }

  func startServer() async throws -> BridgeServer {
    try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource())
  }

  /// 两个随机端口当两个地址。起新的那一刻旧的还得能连（先起后停），换完旧的连不上、新的连得上
  @Test func theNewOneIsUpBeforeTheOldOneIsStopped() async throws {
    let old = try await startServer()
    #expect(await serves(old))
    let oldServedWhileStarting = FireCount()
    let new = try await relisten(from: old, on: "127.0.0.1") { _ in
      if await serves(old) { oldServedWhileStarting.record() }
      return try await startServer()
    }
    #expect(oldServedWhileStarting.n > 0)
    #expect(new.port != old.port)
    #expect(await serves(new))
    #expect(!(await serves(old)))
    new.stop()
  }

  /// 新的起不来：错原样抛出，旧的原样听着
  @Test func aFailedStartLeavesTheOldOneListening() async throws {
    struct NoPort: Error {}
    let old = try await startServer()
    await #expect(throws: NoPort.self) {
      _ = try await relisten(from: old, on: "127.0.0.1") { _ in throw NoPort() }
    }
    #expect(await serves(old))
    old.stop()
  }

  @Test func relisteningFromNothingJustStarts() async throws {
    let started = try await relisten(from: nil, on: "127.0.0.1") { _ in try await startServer() }
    #expect(await serves(started))
    started.stop()
  }
}

/// 系统通知「网卡的 IPv4 变了」时叫一声（飞连重连、换 Wi-Fi、Tailscale 起停）。
/// 通知只能由系统发出——别的进程用 SCDynamicStoreNotifyValue 替系统喊一声送达不了（2026-12-17 实测，
/// 精确键、正则键、私有键都不行），真让网卡地址变要 root 或会打断网络，所以「地址变了会叫」
/// 自动化测试钉不住，留给部署后重连飞连时核验。这里钉的是生命周期：不过度释放、不漏。
@Suite
struct NetworkAddressWatcherTests {

  @Test func startStopAndStartAgainIsSafe() {
    let fires = FireCount()
    let watcher = NetworkAddressWatcher { fires.record() }
    watcher.start()
    watcher.start()  // 重复 start 不叠着登记
    watcher.stop()
    watcher.stop()  // 重复 stop 无事
    watcher.start()  // 停了还能再起
    watcher.stop()
    #expect(fires.n == 0)
  }

  /// stop 在 watcher 自己的队列上还回那一份引用：没有别的东西抓着它，就该被释放
  @Test func stoppingLetsTheWatcherGo() async throws {
    var watcher: NetworkAddressWatcher? = NetworkAddressWatcher {}
    weak var weakWatcher = watcher
    watcher?.start()
    watcher?.stop()
    watcher = nil
    for _ in 0 ..< 40 where weakWatcher != nil {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(weakWatcher == nil)
  }
}

final class FireCount: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var n: Int {
    lock.lock()
    defer { lock.unlock() }
    return count
  }
  func record() {
    lock.lock()
    defer { lock.unlock() }
    count += 1
  }
}
