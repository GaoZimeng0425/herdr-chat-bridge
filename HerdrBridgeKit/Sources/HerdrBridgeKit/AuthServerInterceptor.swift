import Foundation
import GRPCCore

/// 每 RPC 鉴权拦截器（对齐 WS 时代的 token 校验 + tailscale whois 对端校验，spec §Implementation）：
/// - `authorization` metadata 缺失/不等于 token → UNAUTHENTICATED（WS 的 4401）。
/// - 来源准入：来源地址不在 bridge 所在的网的网段里 → PERMISSION_DENIED（WS 的 4403）。回环放行。
/// - Tailscale 下的对端校验：对端 IP 非 loopback 时跑 `tailscale whois`：未通过/失败 → PERMISSION_DENIED。
///   通过的对端按 IP 缓存（连接生命周期内不重复跑；失败不缓存，tailscale 恢复即可进）。
///   飞连下没有可查的，只认「令牌对 + 来源在私网网段」。
/// - 成功路径在响应 metadata 上附 `x-bridge-version` / `x-hc-version`
///   （对齐 WS auth.ok 的 bridgeVersion/hcVersion 回传，01 票拍板用 metadata 而非新 RPC）。
public struct AuthServerInterceptor: ServerInterceptor {

  public struct Config: Sendable {
    public var token: String
    /// 来源准入：按来源地址所在的网段判放不放行（回环放行）。
    /// nil = 不按网段拦（测试只验 whois 时）。
    public var admission: (any Admission)?
    /// 对端校验闭包（ip → 放行否；抛错 = whois 命令失败，按 PERMISSION_DENIED 拒）。
    /// 缺省 nil = 跳过对端校验（本机演示/测试）。生产用 ``liveWhois(expectedUser:)``。
    public var peerVerify: (@Sendable (String) async throws -> Bool)?
    /// IP 是否本机（缺省真判定；测试注入恒 false 以强制走对端校验路径）。
    public var isLoopback: @Sendable (String) -> Bool
    public var versions: @Sendable () -> (bridge: String, hc: String)

    public init(
      token: String,
      admission: (any Admission)? = nil,
      peerVerify: (@Sendable (String) async throws -> Bool)? = nil,
      isLoopback: @escaping @Sendable (String) -> Bool = isLoopbackIP,
      versions: @escaping @Sendable () -> (bridge: String, hc: String) = { ("dev", "") }
    ) {
      self.token = token
      self.admission = admission
      self.peerVerify = peerVerify
      self.isLoopback = isLoopback
      self.versions = versions
    }

    /// 生产对端校验：真 `tailscale whois`（loopback 由 isLoopback 层放行）。
    public static func liveWhois(expectedUser: String? = nil) -> @Sendable (String) async throws -> Bool {
      let whois = WhoisVerifier(expectedUser: expectedUser)
      return { ip in try await whois.verify(ip: ip) }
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
    guard let presented = request.metadata[stringValues: "authorization"].first(where: { _ in true }) else {
      throw RPCError(code: .unauthenticated, message: "missing authorization metadata")
    }
    guard constantTimeEqual(presented, config.token) else {
      throw RPCError(code: .unauthenticated, message: "bad token")
    }
    let admission = config.admission
    let peerVerify = config.peerVerify
    if admission != nil || peerVerify != nil {
      try await peerGate.authorize(
        peer: context.remotePeer,
        admission: admission,
        isLoopback: config.isLoopback,
        verify: peerVerify
      )
    }
    var response = try await next(request, context)
    let versions = config.versions()
    response.metadata.replaceOrAddString(versions.bridge, forKey: "x-bridge-version")
    response.metadata.replaceOrAddString(versions.hc, forKey: "x-hc-version")
    return response
  }
}

/// 常量时间字符串比较（token / 密钥 / 口令比对用，防时序侧信道；长度差异早退属可接受的泄露面）。
/// 鉴权拦截器、hook 端点、Mods 上报入口共用这一份。
func constantTimeEqual(_ a: String, _ b: String) -> Bool {
  let ab = Array(a.utf8)
  let bb = Array(b.utf8)
  guard ab.count == bb.count else { return false }
  var diff: UInt8 = 0
  for i in ab.indices {
    diff |= ab[i] ^ bb[i]
  }
  return diff == 0
}

/// 对端的准入与校验。先按来源地址所在的网段判（``Admission``，回环放行；不放行回 PERMISSION_DENIED，
/// 说法是那种网自己的），再走这种网自己的对端校验（Tailscale 的 whois；飞连没有，`verify` 传 nil）。
/// **生命周期 = server 进程**（非单条连接）：
/// tailnet 里撤销某设备权限后，同 IP 在 bridge 重启前仍过第二层校验
/// （token 每 RPC 仍校验，非直接放行）；要即时收回须重启 bridge 或换 token。
actor PeerGate {
  private var verified: Set<String> = []

  func authorize(
    peer: String,
    admission: (any Admission)?,
    isLoopback: @Sendable (String) -> Bool,
    verify: (@Sendable (String) async throws -> Bool)?
  ) async throws {
    let ip = AuthServerInterceptor.ip(fromPeer: peer)
    if let admission, !admission.admits(ip) {
      throw RPCError(code: .permissionDenied, message: admission.rejection)
    }
    guard let verify else { return }
    if isLoopback(ip) { return }
    if verified.contains(ip) { return }
    do {
      guard try await verify(ip) else {
        throw RPCError(code: .permissionDenied, message: "peer not allowed")
      }
      verified.insert(ip)
    } catch let error as RPCError {
      throw error
    } catch {
      // whois 命令失败（tailscale 不在等）：按权限错误拒，绝不静默放行（对齐 bun 4403）
      throw RPCError(code: .permissionDenied, message: "whois failed")
    }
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
