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

/// 重叠的调用排成一次一件（地址变化的风暴里别同时起两个服务端）：正在处理时又来的，
/// 合并成「处理完这件再处理一次」。
@Suite
struct CoalescerTests {

  /// 第一件还在处理时又来了五次：五次合并成一次补跑；任何时刻只有一件在处理。
  /// 不靠计时：第一件被闸门按住，等后五次都排完（都被合并了）才放行，机器多慢都一样
  @Test func overlappingCallsCollapseIntoOneFollowUpRun() async throws {
    let coalescer = Coalescer()
    let inFlight = InFlight()
    let gate = Gate()
    let work: @Sendable () async -> Void = {
      inFlight.enter()
      await gate.wait()
      inFlight.exit()
    }
    async let first: Void = coalescer.run(work)
    while inFlight.total == 0 { try? await Task.sleep(for: .milliseconds(1)) }  // 等第一件真的进了处理
    var later: [Task<Void, Never>] = []
    for _ in 0 ..< 5 { later.append(Task { await coalescer.run(work) }) }
    for task in later { await task.value }
    await gate.open()
    await first
    #expect(inFlight.total == 2)
    #expect(inFlight.peak == 1)
  }

  /// 不重叠的调用照常一次一件、各跑一次
  @Test func callsThatDoNotOverlapEachRunOnce() async {
    let coalescer = Coalescer()
    let inFlight = InFlight()
    for _ in 0 ..< 3 {
      await coalescer.run {
        inFlight.enter()
        inFlight.exit()
      }
    }
    #expect(inFlight.total == 3)
    #expect(inFlight.peak == 1)
  }
}

/// 进出的计数：一共进了几次、同时在里面最多几个
final class InFlight: @unchecked Sendable {
  private let lock = NSLock()
  private var now = 0
  private(set) var total = 0
  private(set) var peak = 0

  func enter() {
    lock.lock()
    defer { lock.unlock() }
    now += 1
    total += 1
    peak = max(peak, now)
  }

  func exit() {
    lock.lock()
    defer { lock.unlock() }
    now -= 1
  }
}

/// 一次性闸门：`wait` 挂到 `open` 为止
actor Gate {
  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    if isOpen { return }
    await withCheckedContinuation { continuation in waiters.append(continuation) }
  }

  func open() {
    let toResume = waiters
    waiters = []
    isOpen = true
    for waiter in toResume { waiter.resume() }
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
