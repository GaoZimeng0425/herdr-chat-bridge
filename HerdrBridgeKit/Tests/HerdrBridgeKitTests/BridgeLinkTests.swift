import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import RemoteLinkCore
import RemoteLinkHost
import Testing

/// bridge 接上 remote-link 的那几处：配置里写死的地址怎么变成网、gRPC 服务端怎么听怎么停。
/// 在哪听、换网跟上、令牌怎么存在 remote-link 里测。
@Suite
struct BridgeLinkTests {

  /// gRPC 的包里也有一个 Endpoint
  typealias Address = RemoteLinkCore.Endpoint

  // MARK: - 写死的监听地址

  let interfaces = LocalInterfaces(
    entries: [("utun4", "100.119.43.15"), ("utun6", "172.28.96.235"), ("en0", "192.168.56.114"), ("en5", "192.168.7.2")]
      .map { LocalInterface(name: $0.0, address: NetAddress($0.1)!) },
    defaultName: "en0")

  func bound(_ host: String?) -> [String] {
    BridgeConfig(listenHost: host).networks.compactMap { network in
      network.address(on: interfaces).map { "\(network.id.rawValue) \($0)" }
    }
  }

  @Test func anUnconfiguredHostListensOnEveryNetwork() {
    #expect(bound(nil) == ["tailscale 100.119.43.15", "tunnel 172.28.96.235", "lan 192.168.56.114"])
  }

  /// 写死的只听它一个，按它所在的那种网放行；不是默认网卡上的也认
  @Test(arguments: [
    ("100.119.43.15", "tailscale"), ("172.28.96.235", "tunnel"), ("192.168.56.114", "lan"), ("192.168.7.2", "lan"),
  ])
  func aConfiguredHostListensOnlyThere(host: String, network: String) {
    #expect(bound(host) == ["\(network) \(host)"])
  }

  @Test(arguments: ["127.0.0.1", "localhost"])
  func aConfiguredLoopbackStaysOnThisMachine(host: String) {
    #expect(bound(host) == ["loopback 127.0.0.1"])
  }

  /// 不是本机的地址、所有网卡、主机名：一个都不听，绝不退回自动
  @Test(arguments: ["192.168.58.204", "0.0.0.0", "::", "my-mac.local"])
  func anythingElseIsNeverBound(host: String) {
    #expect(bound(host).isEmpty)
  }

  /// 从 Tailscale 地址进来的要另过一道 whois，别的网没有这个可查
  @Test(arguments: [
    ("100.119.43.15", true), ("fd7a:115c:a1e0::1", true), ("172.28.96.235", false), ("192.168.56.114", false), ("127.0.0.1", false),
  ])
  func onlyTailscalePeersAreLookedUp(host: String, isLookedUp: Bool) throws {
    #expect(BridgeListeners.verifiesPeers(on: try #require(NetAddress(host))) == isLookedUp)
  }

  // MARK: - gRPC 服务端跟着 HostLink 起停

  /// 只活在内存里的令牌
  final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    func load() throws -> String? { lock.withLock { token } }
    func save(_ token: String) throws { lock.withLock { self.token = token } }
  }

  func makeLink() -> HostLink {
    HostLink(
      options: .init(port: 0, networks: [LoopbackNetwork()], name: "测试的 Mac"),
      listeners: BridgeListeners(
        whois: WhoisVerifier(command: ["/usr/bin/false"]), versions: { ("0.2.0", "") },
        serve: { try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource(), config: $0) }),
      tokens: MemoryTokens())
  }

  /// 听上以后的配对信息；10 秒没听上就抛
  func listening(_ link: HostLink) async throws -> Pairing {
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
      if let pairing = try await link.pairing() { return pairing }
      try await Task.sleep(for: .milliseconds(20))
    }
    throw RPCError(code: .deadlineExceeded, message: "10 秒没听上：\(link.state)")
  }

  /// 拿这个令牌连上去读 Watch 的首条，`afterFirst` 之后读到流结束；返回流收尾的状态码
  @discardableResult
  func watch(
    _ endpoint: Address, token: String, afterFirst: @escaping @Sendable () async throws -> Void
  ) async throws -> RPCError.Code? {
    var metadata = Metadata()
    metadata.addString(token, forKey: "authorization")
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    let request = GRPCCore.ClientRequest(message: Bridge_V1_WatchRequest(), metadata: metadata)
    do {
      try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: endpoint.host, port: endpoint.port), transportSecurity: .plaintext)
      ) { [options] client in
        try await Bridge_V1_AgentsService.Client(wrapping: client).watch(request: request, options: options) { stream in
          var isFirst = true
          for try await _ in stream.messages where isFirst {
            isFirst = false
            try await afterFirst()
          }
        }
      }
      return nil
    } catch let error as RPCError {
      return error.code
    }
  }

  /// 换令牌：拿旧令牌连着的流断掉，旧令牌再连被拒，新令牌连得上
  @Test func rotatingTheTokenDropsTheOldConnections() async throws {
    let link = makeLink()
    await link.start()
    let old = try await listening(link)
    let ended = try await watch(old.endpoints[0], token: old.token) { try await link.rotateToken() }
    #expect(ended == .unavailable)

    let new = try await listening(link)
    #expect(new.token != old.token)
    let refused = try await watch(new.endpoints[0], token: old.token) {}
    #expect(refused == .unauthenticated)
    let reached = Reached()
    _ = try await watch(new.endpoints[0], token: new.token) {
      await reached.mark()
      await link.stop()
    }
    #expect(await reached.yes)
  }

  actor Reached {
    private(set) var yes = false
    func mark() { yes = true }
  }

  /// 对端不回话，优雅停等不到它，要等到硬断。HostLink 停机时调用方已经被取消，那时也得等连接断完、端口放出来才返回
  @Test(arguments: [false, true])
  func shuttingDownWaitsUntilASilentPeerIsCutOff(cancelled: Bool) async throws {
    let server = try await BridgeServer.start(agents: InMemoryAgentSource(), chat: InMemoryChatSource())
    let peer = try SilentPeer(port: server.port)
    defer { peer.close() }
    let stopping = Task {
      if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
      await server.shutDown(grace: .milliseconds(500))
    }
    await stopping.value
    #expect(peer.isCutOff)
    #expect(Self.canBind(port: server.port))
  }

  /// 打过 HTTP/2 招呼、之后什么都不回的对端
  struct SilentPeer {
    private let descriptor = socket(AF_INET, SOCK_STREAM, 0)

    /// 收到服务端的第一段字节才返回：那时它已经认下这条连接。最多等 5 秒
    init(port: Int) throws {
      var limit = timeval(tv_sec: 5, tv_usec: 0)
      setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
      let connected = withLoopback(port: port) { connect(descriptor, $0, $1) }
      let emptySettings: [UInt8] = [0, 0, 0, 4, 0, 0, 0, 0, 0]
      let greeting = Array("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8) + emptySettings
      var buffer = [UInt8](repeating: 0, count: 1024)
      guard connected == 0, send(descriptor, greeting, greeting.count, 0) == greeting.count,
        recv(descriptor, &buffer, buffer.count, 0) > 0
      else { throw RPCError(code: .unavailable, message: "没连上：errno \(errno)") }
    }

    /// 服务端把连接断了；还连着时不等
    var isCutOff: Bool {
      var buffer = [UInt8](repeating: 0, count: 1024)
      while true {
        let count = recv(descriptor, &buffer, buffer.count, MSG_DONTWAIT)
        if count <= 0 { return count == 0 || errno == ECONNRESET }
      }
    }

    func close() { Darwin.close(descriptor) }
  }

  static func canBind(port: Int) -> Bool {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var yes: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    return withLoopback(port: port) { bind(descriptor, $0, $1) } == 0
  }
}

private func withLoopback(port: Int, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
  var address = sockaddr_in()
  address.sin_family = sa_family_t(AF_INET)
  address.sin_port = in_port_t(port).bigEndian
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  return withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
  }
}
