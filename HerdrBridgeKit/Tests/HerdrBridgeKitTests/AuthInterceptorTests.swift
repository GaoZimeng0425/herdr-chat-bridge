import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// 鉴权拦截器——对齐 WS 时代的 token/whois 语义（错/无 token → UNAUTHENTICATED，
/// 对端未通过/whois 失败 → PERMISSION_DENIED，loopback 放行），最高 seam 上钉住。
@Suite
struct AuthInterceptorTests {

  /// grpc remotePeer 串 → 裸 IP 的解析形状（格式演进时这里先红）。
  @Test func peerStringParsing() {
    #expect(AuthServerInterceptor.ip(fromPeer: "ipv4:100.64.0.1:52341") == "100.64.0.1")
    #expect(AuthServerInterceptor.ip(fromPeer: "ipv6:[::1]:9") == "::1")
    #expect(AuthServerInterceptor.ip(fromPeer: "ipv6:[::ffff:127.0.0.1]:51") == "::ffff:127.0.0.1")
    #expect(AuthServerInterceptor.ip(fromPeer: "ipv6:fe80::1:9") == "fe80::1")
    // 不认识的形状原样返回 → 交给对端校验拒（fail-closed）
    #expect(AuthServerInterceptor.ip(fromPeer: "unix:/tmp/sock") == "unix:/tmp/sock")
    #expect(AuthServerInterceptor.ip(fromPeer: "<unknown>") == "<unknown>")
  }

  var options: CallOptions {
    var options = CallOptions.defaults
    options.timeout = .seconds(15)
    return options
  }

  func watchRequest(token: String?) -> GRPCCore.ClientRequest<Bridge_V1_WatchRequest> {
    var metadata = Metadata()
    if let token { metadata.addString(token, forKey: "authorization") }
    return GRPCCore.ClientRequest(message: Bridge_V1_WatchRequest(), metadata: metadata)
  }

  func labelRequest(token: String, value: String) -> GRPCCore.ClientRequest<Bridge_V1_LabelRequest> {
    var metadata = Metadata()
    metadata.addString(token, forKey: "authorization")
    return GRPCCore.ClientRequest(
      message: .with {
        $0.terminal = "nope"  // 未知终端：鉴权过了才轮到 NOT_FOUND
        $0.labels["herdr.seen"] = value
      },
      metadata: metadata
    )
  }

  /// 起带鉴权的服务端 + 客户端跑 body。peerVerify 传 nil 时只验 token。
  func withAuthedServer<R: Sendable>(
    admission: (any Admission)? = nil,
    peerVerify: (@Sendable (String) async throws -> Bool)? = nil,
    isLoopback: @escaping @Sendable (String) -> Bool = isLoopbackIP,
    versions: @escaping @Sendable () -> (bridge: String, hc: String) = { ("0.2.0", "0.1.21") },
    _ body: (GRPCClient<HTTP2ClientTransport.Posix>) async throws -> R
  ) async throws -> R {
    let config = BridgeServer.Config(
      auth: .init(
        token: "secret-token", admission: admission, peerVerify: peerVerify, isLoopback: isLoopback,
        versions: versions)
    )
    let server = try await BridgeServer.start(
      agents: InMemoryAgentSource(), chat: InMemoryChatSource(), config: config
    )
    do {
      let result = try await withGRPCClient(
        transport: .http2NIOPosix(
          target: .ipv4(host: server.host, port: server.port),
          transportSecurity: .plaintext
        )
      ) { client in
        try await body(client)
      }
      server.stop()
      return result
    } catch {
      server.stop()
      throw error
    }
  }

  @Test func loopbackPeerSkipsVerificationEntirely() async throws {
    // 真判 loopback（默认 isLoopback）：对端校验配置了也一次都不跑
    let calls = PeerVerifyCounter()
    try await withAuthedServer(peerVerify: { _ in
      await calls.record()
      return true
    }) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      let first: Bridge_V1_AgentEvent? = try await agents.watch(
        request: watchRequest(token: "secret-token"), options: options
      ) { stream in
        var found: Bridge_V1_AgentEvent?
        for try await event in stream.messages {
          found = event
          break
        }
        return found
      }
      #expect(first != nil)
      let n = await calls.n
      #expect(n == 0)
    }
  }

  @Test func missingTokenIsUnauthenticated() async throws {
    try await withAuthedServer { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: nil), options: options) { stream in
          for try await _ in stream.messages {}  // 服务端拒 → 首次读消息时抛
        }
        Issue.record("无 token 应被拒")
      } catch let error as RPCError {
        #expect(error.code == .unauthenticated)
      }
    }
  }

  @Test func wrongTokenIsUnauthenticated() async throws {
    try await withAuthedServer { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "wrong"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("错 token 应被拒")
      } catch let error as RPCError {
        #expect(error.code == .unauthenticated)
      }
    }
  }

  @Test func goodTokenOnLoopbackPassesAndCarriesVersions() async throws {
    try await withAuthedServer { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      let first: Bridge_V1_AgentEvent? = try await agents.watch(
        request: watchRequest(token: "secret-token"), options: options
      ) { stream in
        // 版本回传走响应 metadata（对齐 WS auth.ok 的 bridgeVersion/hcVersion）
        try #expect(Array(stream.metadata[stringValues: "x-bridge-version"]).first == "0.2.0")
        try #expect(Array(stream.metadata[stringValues: "x-hc-version"]).first == "0.1.21")
        var found: Bridge_V1_AgentEvent?
        for try await event in stream.messages {
          found = event
          break
        }
        return found
      }
      #expect(first != nil)  // 首条 = 快照
    }
  }

  @Test func whoisPassedPeerIsAllowedOnceThenCached() async throws {
    // 强制非 loopback → 走对端校验；两次 RPC 只跑一次校验（按 IP 缓存）
    let calls = PeerVerifyCounter()
    try await withAuthedServer(peerVerify: { _ in
      await calls.record()
      return true
    }, isLoopback: { _ in false }) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      // label 打到未知终端：鉴权过了才轮到 NOT_FOUND（两次都如此 = 鉴权全通过）
      for value in ["x", "y"] {
        do {
          _ = try await agents.label(request: labelRequest(token: "secret-token", value: value), options: options)
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
      }
      let n = await calls.n
      #expect(n == 1)  // 第二次走缓存
    }
  }

  @Test func whoisRejectedPeerIsPermissionDenied() async throws {
    // 校验未通过（对应 whois 解析出的用户不匹配）→ PERMISSION_DENIED "peer not allowed"
    try await withAuthedServer(peerVerify: { _ in false }, isLoopback: { _ in false }) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "secret-token"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("whois 未通过对端应被拒")
      } catch let error as RPCError {
        #expect(error.code == .permissionDenied)
        #expect(error.message == "peer not allowed")
      }
    }
  }

  @Test func whoisFailureIsPermissionDenied() async throws {
    // 校验抛错（对应 tailscale 不在 / whois 命令失败）→ PERMISSION_DENIED "whois failed"，绝不静默放行
    try await withAuthedServer(peerVerify: { _ in throw WhoisError(message: "tailscale down") }, isLoopback: { _ in false }) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "secret-token"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("whois 失败对端应被拒")
      } catch let error as RPCError {
        #expect(error.code == .permissionDenied)
        #expect(error.message == "whois failed")
      }
    }
  }

  // MARK: - 准入（tailscale-feilian）：先按来源地址所在的网段判，再走这种网自己的对端校验

  /// 飞连：来源在私网网段、令牌对 → 放行
  @Test func feilianAdmitsAPrivateSourceWithAGoodToken() async throws {
    try await withAuthedServer(admission: SimulatedSource("192.168.56.187", on: .feilian)) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      let first: Bridge_V1_AgentEvent? = try await agents.watch(
        request: watchRequest(token: "secret-token"), options: options
      ) { stream in
        for try await event in stream.messages { return event }
        return nil
      }
      #expect(first != nil)
    }
  }

  /// 令牌先于来源：令牌不对就是 UNAUTHENTICATED，不看来源在哪个网段
  @Test func aWrongTokenIsUnauthenticatedBeforeTheSourceIsJudged() async throws {
    try await withAuthedServer(admission: SimulatedSource("192.168.56.187", on: .feilian)) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "wrong"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("错 token 应被拒")
      } catch let error as RPCError {
        #expect(error.code == .unauthenticated)
      }
    }
  }

  /// 两档互斥：当前是飞连，来源在 Tailscale 网段 → 拒，说法是飞连的
  @Test func feilianRejectsASourceFromTheTailscaleRange() async throws {
    try await withAuthedServer(admission: SimulatedSource("100.64.0.1", on: .feilian)) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "secret-token"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("Tailscale 网段的来源在飞连下应被拒")
      } catch let error as RPCError {
        #expect(error.code == .permissionDenied)
        #expect(error.message == "只接受来自飞连或局域网的连接")
      }
    }
  }

  /// 当前是 Tailscale，来源在私网网段 → 准入就拒了，不劳 whois
  @Test func tailscaleRejectsAPrivateSourceWithoutRunningWhois() async throws {
    let calls = PeerVerifyCounter()
    try await withAuthedServer(
      admission: SimulatedSource("192.168.56.187", on: .tailscale),
      peerVerify: { _ in
        await calls.record()
        return true
      },
      isLoopback: { _ in false }
    ) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      do {
        _ = try await agents.watch(request: watchRequest(token: "secret-token"), options: options) { stream in
          for try await _ in stream.messages {}
        }
        Issue.record("私网网段的来源在 Tailscale 下应被拒")
      } catch let error as RPCError {
        #expect(error.code == .permissionDenied)
        #expect(error.message == "只接受来自 Tailscale 网络的连接")
      }
      let n = await calls.n
      #expect(n == 0)
    }
  }

  /// 当前是 Tailscale，来源在它的网段 → 准入放行后照旧过 whois，过了按来源缓存
  @Test func tailscaleRunsWhoisForASourceInItsRangeOnceThenCaches() async throws {
    let calls = PeerVerifyCounter()
    try await withAuthedServer(
      admission: SimulatedSource("100.64.0.1", on: .tailscale),
      peerVerify: { _ in
        await calls.record()
        return true
      },
      isLoopback: { _ in false }
    ) { client in
      let agents = Bridge_V1_AgentsService.Client(wrapping: client)
      for value in ["x", "y"] {
        do {
          _ = try await agents.label(request: labelRequest(token: "secret-token", value: value), options: options)
        } catch let error as RPCError {
          #expect(error.code == .notFound)
        }
      }
      let n = await calls.n
      #expect(n == 1)
    }
  }
}

/// 测试用：不管真来源是哪，一律按「来源是 `address`」判，用的是那种网自己的准入
struct SimulatedSource: Admission {
  let address: String
  let network: BridgeNetwork

  init(_ address: String, on network: BridgeNetwork) {
    self.address = address
    self.network = network
  }

  func admits(_ address: String) -> Bool { network.admission.admits(self.address) }

  var rejection: String { network.admission.rejection }
}

/// 计数器：peerVerify 闭包到底跑了几次。
actor PeerVerifyCounter {
  private(set) var n = 0
  func record() { n += 1 }
}
