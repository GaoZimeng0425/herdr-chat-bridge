import GRPCNIOTransportHTTP2
import GRPCCore

/// Mac 侧 gRPC 服务端：plaintext h2c（Tailscale 链路已加密）+ keepalive 参数。
/// 02 票在此基础上加鉴权/whois 拦截器；05 票由 mac app 内嵌启动。
public struct BridgeServer: Sendable {
  /// 监听与 keepalive 参数。默认值对齐 WS 时代实测调参：
  /// 服务端 PING 周期 30s、超时 20s；手机客户端 keepalive 15s，
  /// 故允许无调用 PING 且最小间隔 10s（否则客户端空闲 PING 会被判违规断连）。
  public struct Config: Sendable {
    public var host: String
    public var port: Int  // 0 = 随机端口（测试用）
    public var keepalive: Keepalive

    public init(
      host: String = "127.0.0.1",
      port: Int = 0,
      keepalive: Keepalive = Keepalive()
    ) {
      self.host = host
      self.port = port
      self.keepalive = keepalive
    }
  }

  public struct Keepalive: Sendable {
    /// 服务端 PING 周期（读空闲后）。
    public var pingInterval: Duration
    /// PING 无响应的判死超时。
    public var pingTimeout: Duration
    /// 允许客户端无调用 PING 的最小间隔（低于此计 strike）。
    public var minClientPingInterval: Duration

    public init(
      pingInterval: Duration = .seconds(30),
      pingTimeout: Duration = .seconds(20),
      minClientPingInterval: Duration = .seconds(10)
    ) {
      self.pingInterval = pingInterval
      self.pingTimeout = pingTimeout
      self.minClientPingInterval = minClientPingInterval
    }
  }

  public let host: String
  public let port: Int

  private let transport: HTTP2ServerTransport.Posix
  private let serveTask: Task<Void, Error>

  /// 起服务端并等监听地址就绪（port=0 时由内核分配）。
  public static func start(
    agents: any AgentSource,
    chat: any ChatSource,
    config: Config = Config()
  ) async throws -> BridgeServer {
    let transport = HTTP2ServerTransport.Posix(
      address: .ipv4(host: config.host, port: config.port),
      transportSecurity: .plaintext,
      config: .defaults { transportConfig in
        transportConfig.connection.keepalive = .init(
          time: config.keepalive.pingInterval,
          timeout: config.keepalive.pingTimeout,
          clientBehavior: .init(
            minPingIntervalWithoutCalls: config.keepalive.minClientPingInterval,
            allowWithoutCalls: true
          )
        )
      }
    )
    let server = GRPCServer(
      transport: transport,
      services: [
        ChatService(source: chat),
        AgentsService(source: agents),
      ]
    )
    let serveTask = Task { try await server.serve() }
    guard let address = try await server.listeningAddress, let ipv4 = address.ipv4 else {
      throw RPCError(code: .internalError, message: "bridge 未拿到监听地址（serve 失败？）")
    }
    return BridgeServer(
      host: ipv4.host,
      port: ipv4.port,
      transport: transport,
      serveTask: serveTask
    )
  }

  private init(
    host: String,
    port: Int,
    transport: HTTP2ServerTransport.Posix,
    serveTask: Task<Void, Error>
  ) {
    self.host = host
    self.port = port
    self.transport = transport
    self.serveTask = serveTask
  }

  /// 优雅停机（测试 teardown；05 票的 app 场景服务端随进程走）。
  /// 有界等待：连接全关 serve() 才返回，超时 5s 先行返回（残留由进程退出收尾）。
  public func stop() async {
    transport.beginGracefulShutdown()
    await withTaskGroup(of: Void.self) { group in
      group.addTask { _ = try? await self.serveTask.value }
      group.addTask { try? await Task.sleep(for: .seconds(5)) }
      await group.next()
      group.cancelAll()
    }
  }
}
