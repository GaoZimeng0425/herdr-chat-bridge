import GRPCCore
import RemoteLinkCore

/// 每 RPC 鉴权拦截器（对齐 WS 时代的 token 校验 + tailscale whois 对端校验，spec §Implementation）：
/// - 令牌与来源准入由 remote-link 的 ``Gate`` 判：`authorization` metadata 缺失或不对 → UNAUTHENTICATED；
///   来源不在这个监听地址所在的网的网段里 → PERMISSION_DENIED。回环放行。
/// - Tailscale 下的对端校验：对端 IP 非 loopback 时跑 `tailscale whois`：未通过/失败 → PERMISSION_DENIED。
///   通过的对端按 IP 缓存（连接生命周期内不重复跑；失败不缓存，tailscale 恢复即可进）。
///   飞连与局域网没有可查的，只认「令牌对 + 来源在私网网段」。
/// - 成功路径在响应 metadata 上附 `x-bridge-version` / `x-hc-version`
///   （对齐 WS auth.ok 的 bridgeVersion/hcVersion 回传，01 票拍板用 metadata 而非新 RPC）。
public struct AuthServerInterceptor: ServerInterceptor {

  public struct Config: Sendable {
    /// 令牌对不对、来源在不在放行的网段里
    public var gate: Gate
    /// 对端校验闭包（ip → 放行否；抛错 = whois 命令失败，按 PERMISSION_DENIED 拒）。
    /// 缺省 nil = 跳过对端校验（这种网上没有可查的）。
    public var peerVerify: (@Sendable (String) async throws -> Bool)?
    /// IP 是否本机（缺省真判定；测试注入恒 false 以强制走对端校验路径）。
    public var isLoopback: @Sendable (String) -> Bool
    public var versions: @Sendable () -> (bridge: String, hc: String)

    public init(
      gate: Gate,
      peerVerify: (@Sendable (String) async throws -> Bool)? = nil,
      isLoopback: @escaping @Sendable (String) -> Bool = isLoopbackIP,
      versions: @escaping @Sendable () -> (bridge: String, hc: String) = { ("dev", "") }
    ) {
      self.gate = gate
      self.peerVerify = peerVerify
      self.isLoopback = isLoopback
      self.versions = versions
    }
  }

  private let config: Config
  private let peerGate = PeerGate()

  public init(config: Config) {
    self.config = config
  }

  public func intercept<Input: Sendable, Output: Sendable>(
    request: StreamingServerRequest<Input>,
    context: ServerContext,
    next: @Sendable (
      _ request: StreamingServerRequest<Input>,
      _ context: ServerContext
    ) async throws -> StreamingServerResponse<Output>
  ) async throws -> StreamingServerResponse<Output> {
    let presented = request.metadata[stringValues: "authorization"].first(where: { _ in true })
    let source = Self.ip(fromPeer: context.remotePeer)
    if let rejection = config.gate.rejection(source: source, token: presented) { throw RPCError(rejection) }
    if let verify = config.peerVerify, !config.isLoopback(source) {
      try await peerGate.authorize(source, verify: verify)
    }
    var response = try await next(request, context)
    let versions = config.versions()
    response.metadata.replaceOrAddString(versions.bridge, forKey: "x-bridge-version")
    response.metadata.replaceOrAddString(versions.hc, forKey: "x-hc-version")
    return response
  }
}

extension RPCError {
  /// 客户端照状态码认出是哪一种（换不换地址、要不要重新配对），文字只给人看
  fileprivate init(_ rejection: LinkRejection) {
    switch rejection {
    case .unauthorized: self.init(code: .unauthenticated, message: "令牌不对或没带")
    case .forbiddenSource: self.init(code: .permissionDenied, message: "来源不在放行的网段里")
    }
  }
}

/// 这种网自己的对端校验（Tailscale 的 whois），通过的按来源缓存。
/// **生命周期 = 这个地址上的服务端**（非单条连接）：
/// tailnet 里撤销某设备权限后，同 IP 在 bridge 重启前仍过第二层校验
/// （令牌与来源准入每 RPC 仍判，非直接放行）；要即时收回须重启 bridge 或换 token。
actor PeerGate {
  private var verified: Set<String> = []

  func authorize(_ ip: String, verify: @Sendable (String) async throws -> Bool) async throws {
    if verified.contains(ip) { return }
    let allowed: Bool
    do {
      allowed = try await verify(ip)
    } catch {
      // whois 命令失败（tailscale 不在等）：按权限错误拒，绝不静默放行（对齐 bun 4403）
      throw RPCError(code: .permissionDenied, message: "whois failed")
    }
    guard allowed else { throw RPCError(code: .permissionDenied, message: "peer not allowed") }
    verified.insert(ip)
  }
}

extension AuthServerInterceptor {
  /// grpc-swift 的 remotePeer 形如 `ipv4:100.64.0.1:52341` / `ipv6:[::ffff:127.0.0.1]:9` /
  /// `unix:/path` / `<unknown>`；取裸 IP（其余原样返回，交给 whois 拒，fail-closed）。
  public static func ip(fromPeer peer: String) -> String {
    if peer.hasPrefix("ipv4:") {
      let rest = peer.dropFirst("ipv4:".count)
      if let colon = rest.lastIndex(of: ":") {
        return String(rest[rest.startIndex..<colon])
      }
    }
    if peer.hasPrefix("ipv6:") {
      var rest = peer.dropFirst("ipv6:".count)
      if rest.hasPrefix("[") { rest = rest.dropFirst() }
      if let close = rest.firstIndex(of: "]") {
        return String(rest[rest.startIndex..<close])
      }
      if let colon = rest.lastIndex(of: ":") {
        return String(rest[rest.startIndex..<colon])
      }
    }
    return peer
  }
}
