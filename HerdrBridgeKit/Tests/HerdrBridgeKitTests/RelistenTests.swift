import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 让监听的地址跟上一组地址（技术方案 §7.2）：先起缺的，再停多的；缺的有一个起不来，这一轮新起的都停掉、原来的不动。
/// 测试里用假地址名，`serve` 把它翻成回环上的一个真服务端（都绑 127.0.0.1，靠端口分）。
@Suite
struct RelistenTests {

  /// 这个端口上能不能拿到 Watch 的首条（起没起、还听不听）
  func serves(port: Int) async -> Bool {
    do {
      return try await withGRPCClient(
        transport: .http2NIOPosix(target: .ipv4(host: "127.0.0.1", port: port), transportSecurity: .plaintext)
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

  func serves(_ server: BridgeServer) async -> Bool { await serves(port: server.port) }

  func startServer() async throws -> BridgeServer {
    try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource())
  }

  /// 假地址名一律翻成回环上的一个真服务端
  func serve(_ host: String) async throws -> BridgeServer { try await startServer() }

  @Test func startingFromNothingBindsEveryHost() async throws {
    let listeners = try await relisten(from: [], on: ["a", "b"], serve: serve)
    #expect(listeners.map(\.host) == ["a", "b"])
    for listener in listeners {
      let up = await serves(listener.server)
      #expect(up)
    }
  }

  /// 多了一个地址：只起新的那个，原来的那个原样听着
  @Test func addingAHostStartsOnlyTheNewOne() async throws {
    let first = try await relisten(from: [], on: ["a"], serve: serve)
    let both = try await relisten(from: first, on: ["a", "b"], serve: serve)
    #expect(both.map(\.host) == ["a", "b"])
    #expect(both[0].server.port == first[0].server.port)
    let a = await serves(both[0].server)
    let b = await serves(both[1].server)
    #expect(a)
    #expect(b)
  }

  /// 少了一个地址：只停那个多的，留下的原样听着
  @Test func droppingAHostStopsOnlyThatOne() async throws {
    let both = try await relisten(from: [], on: ["a", "b"], serve: serve)
    let kept = try await relisten(from: both, on: ["a"], serve: serve)
    #expect(kept.map(\.host) == ["a"])
    let a = await serves(kept[0].server)
    let b = await serves(both[1].server)
    #expect(a)
    #expect(!b)
  }

  /// 换地址：起新的那一刻旧的还得能连（先起后停），换完旧的连不上、新的连得上
  @Test func theNewOneIsUpBeforeTheOldOneIsStopped() async throws {
    let first = try await relisten(from: [], on: ["a"], serve: serve)
    let old = first[0].server
    let oldServedWhileStarting = FireCount()
    let next = try await relisten(from: first, on: ["b"]) { _ in
      if await serves(old) { oldServedWhileStarting.record() }
      return try await startServer()
    }
    #expect(oldServedWhileStarting.n > 0)
    #expect(next.map(\.host) == ["b"])
    let n = await serves(next[0].server)
    let o = await serves(old)
    #expect(n)
    #expect(!o)
  }

  /// 缺的地址里有一个起不来：错原样抛出，这一轮已经起来的停掉，原来的照旧听着
  @Test func aFailedStartLeavesTheOldOnesListeningAndStopsTheNewOnes() async throws {
    struct NoPort: Error {}
    let started = PortsStarted()
    let first = try await relisten(from: [], on: ["a"]) { host in
      let server = try await startServer()
      await started.add(host, server.port)
      return server
    }
    await #expect(throws: NoPort.self) {
      _ = try await relisten(from: first, on: ["a", "b", "c"]) { host in
        if host == "c" { throw NoPort() }
        let server = try await startServer()
        await started.add(host, server.port)
        return server
      }
    }
    let a = await serves(port: started.port(of: "a"))
    let b = await serves(port: started.port(of: "b"))
    #expect(a)
    #expect(!b)
  }

  /// 同一个服务端被停两次（重听与停机都要停它）不出事
  @Test func stoppingTwiceIsHarmless() async throws {
    let listeners = try await relisten(from: [], on: ["a"], serve: serve)
    listeners[0].stop()
    listeners[0].stop()
    let a = await serves(listeners[0].server)
    #expect(!a)
  }
}

/// 测试里记「哪个假地址起在了哪个端口」
actor PortsStarted {
  private var ports: [String: Int] = [:]

  func add(_ host: String, _ port: Int) { ports[host] = port }

  func port(of host: String) -> Int { ports[host] ?? 0 }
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
