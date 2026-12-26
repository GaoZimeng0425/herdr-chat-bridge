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
    /// 收方向（客户端→服务端）最大消息字节（05 票验收：显式配置，防默认 ~4MB
    /// 掐掉大 Send；发送方向的上限由各客户端自己的收向配置决定，06/07 票同款）。
    public var maxRequestPayloadBytes: Int
    /// nil = 不鉴权（01 票契约测试用）；mac app 经 ``BridgeListeners`` 恒配令牌与来源准入，Tailscale 上另有 whois。
    public var auth: AuthServerInterceptor.Config?

    public init(
      host: String = "127.0.0.1",
      port: Int = 0,
      keepalive: Keepalive = Keepalive(),
      maxRequestPayloadBytes: Int = 32 * 1024 * 1024,
      auth: AuthServerInterceptor.Config? = nil
    ) {
      self.host = host
      self.port = port
      self.keepalive = keepalive
      self.maxRequestPayloadBytes = maxRequestPayloadBytes
      self.auth = auth
    }
  }

  public struct Keepalive: Sendable {
    /// 服务端 PING 周期（读空闲后）。
    public var pingInterval: Duration
    /// PING 无响应的判死超时。注意 grpc-swift-2 的实现是「判死 → GOAWAY + 等对端
    /// ACK 关停 PING」——黑洞对端回不了 ACK，**不会硬关 TCP**（库源码核实：
    /// keepalive timeout / maxIdle / maxAge 三条超时路径全部走 graceful，唯一
    /// 硬关是 too_many_pings 的 enhance-your-calm）。残留代价与兜底见 05 票工单。
    public var pingTimeout: Duration
    /// 允许客户端无调用 PING 的最小间隔（低于此计 strike；手机端 15s keepalive
    /// 因此配 10s 放宽，不触发断连 churn——对应验收有正反两条测试钉住）。
    public var minClientPingInterval: Duration
    /// 无打开流的连接的空闲回收时限（连接建立/最后一个流关闭起算；打开流即取消，
    /// 手机端 Watch 流常开不受影响）。同样只走 graceful：对会回 ACK 的正常空闲
    /// 连接完成回收；黑洞连接不硬关（TCP 兜底）。
    public var maxIdleTime: Duration?

    public init(
      pingInterval: Duration = .seconds(30),
      pingTimeout: Duration = .seconds(20),
      minClientPingInterval: Duration = .seconds(10),
      maxIdleTime: Duration? = .seconds(60)
    ) {
      self.pingInterval = pingInterval
      self.pingTimeout = pingTimeout
      self.minClientPingInterval = minClientPingInterval
      self.maxIdleTime = maxIdleTime
    }
  }

  public let host: String
  public let port: Int

  private let transport: HTTP2ServerTransport.Posix
  private let serveTask: Task<Void, Error>

  /// 起服务端并等监听地址就绪（port=0 时由内核分配）。
  /// commands：命令面板清单源（command-palette 01）；nil = 不挂 CommandsService
  /// （客户端 List 得 UNIMPLEMENTED），测试不关心清单时省事。
  /// usage：账户用量板（session-info 03），Watch 流据此推 usage；nil = 不推。
  /// sessionCreator：新建会话的下游（new-space-and-session 01）；nil = 新建一律回
  /// FAILED_PRECONDITION（这台 Mac 上没有配 Herdr）。sessionLog 是它的新建日志出口。
  /// 09 票：两段满载竞态都收进这里——①serve 是分离 Task，其启动可晚于地址查询
  /// （曾 1/20 抛 serverIsStopped）；②同端口重启时旧 listener 的释放滞后于
  /// graceful shutdown（bind 一次 EADDRINUSE 即 serve 死掉，对着空转重试无效）。
  /// 修法=失败整体重建 transport/server（有界 5 次×~1s），生产菜单「停止→启动」
  /// 同吃这个健壮性。
  public static func start(
    agents: any AgentSource,
    chat: any ChatSource,
    commands: (any CommandSource)? = nil,
    usage: AccountUsageBoard? = nil,
    sessionCreator: (any SessionCreator)? = nil,
    sessionLog: (@Sendable (String) -> Void)? = nil,
    tabCloser: (any TabCloser)? = nil,
    freshSessionWait: FreshSessionWait = FreshSessionWait(),
    config: Config = Config()
  ) async throws -> BridgeServer {
    let fresh = FreshSessions(wait: freshSessionWait)
    for attempt in 0..<5 {
      try Task.checkCancellation()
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
          transportConfig.connection.maxIdleTime = config.keepalive.maxIdleTime
          transportConfig.rpc.maxRequestPayloadSize = config.maxRequestPayloadBytes
        }
      )
      var services: [any RegistrableRPCService] = [
        ChatService(source: chat, fresh: fresh),
        AgentsService(source: agents, usage: usage, sessionCreator: sessionCreator, tabCloser: tabCloser,
          log: sessionLog, fresh: fresh),
      ]
      if let commands {
        services.append(CommandsService(agents: agents, commands: commands))
      }
      let server = GRPCServer(
        transport: transport,
        services: services,
        interceptors: config.auth.map { [AuthServerInterceptor(config: $0)] } ?? []
      )
      let serveTask = Task { try await server.serve() }
      for _ in 0..<50 {  // 每次尝试 ~1s 等监听就绪
        if let address = try? await server.listeningAddress, let ipv4 = address.ipv4 {
          return BridgeServer(
            host: ipv4.host,
            port: ipv4.port,
            transport: transport,
            serveTask: serveTask
          )
        }
        if Task.isCancelled { break }
        try? await Task.sleep(for: .milliseconds(20))
      }
      serveTask.cancel()  // 本尝试失败（bind 被拒/未就绪）：拆掉换下一轮
      if attempt < 4 { try? await Task.sleep(for: .milliseconds(250)) }
    }
    throw RPCError(code: .internalError, message: "bridge 未拿到监听地址（serve 失败？端口被占？）")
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

  /// 停机：关监听（新连接被拒），在飞的流以 UNAVAILABLE 收尾。只发起、不等；要等端口放出来用 ``shutDown()``。
  public func stop() {
    transport.beginGracefulShutdown()
  }

  /// 停机并等到连接断完、端口放出来才返回。先优雅停；`grace` 内没停完（对端没了、回不了 ACK，或流式 handler 不收尾）
  /// 就硬断，硬断也最多再等 `grace`，不会一直挂着。
  public func shutDown(grace: Duration = .seconds(2)) async {
    stop()
    if await serveEnds(within: grace) { return }
    serveTask.cancel()
    _ = await serveEnds(within: grace)
  }

  /// 在单独的任务里等：调用方多半正在被取消（HostLink 停机），取消会让等待当场返回
  private func serveEnds(within limit: Duration) async -> Bool {
    let serveTask = serveTask
    return await Task {
      let (ended, sink) = AsyncStream.makeStream(of: Bool.self)
      let serving = Task {
        _ = await serveTask.result
        sink.yield(true)
      }
      let clock = Task {
        try? await Task.sleep(for: limit)
        sink.yield(false)
      }
      defer {
        serving.cancel()
        clock.cancel()
      }
      for await result in ended { return result }
      return false
    }.value
  }
}
