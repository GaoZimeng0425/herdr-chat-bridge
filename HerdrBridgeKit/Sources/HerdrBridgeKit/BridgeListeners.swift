import RemoteLinkCore
import RemoteLinkHost

/// 在 remote-link 给的地址上起 gRPC 服务端：每个地址一个，共用同一套源，鉴权各按各的网。
public struct BridgeListeners: ListenerFactory {
  private let whois: WhoisVerifier
  private let versions: @Sendable () -> (bridge: String, hc: String)
  private let serve: @Sendable (BridgeServer.Config) async throws -> BridgeServer

  public init(
    whois: WhoisVerifier,
    versions: @escaping @Sendable () -> (bridge: String, hc: String),
    serve: @escaping @Sendable (BridgeServer.Config) async throws -> BridgeServer
  ) {
    self.whois = whois
    self.versions = versions
    self.serve = serve
  }

  /// 只有 Tailscale 查得到对端是谁；飞连与局域网只认「令牌对 + 来源在放行的网段」
  static func verifiesPeers(on address: NetAddress) -> Bool {
    !address.isLoopback && TailscaleNetwork().admits(address)
  }

  public func listen(on address: NetAddress, port: Int, gate: Gate) async throws -> any LinkListener {
    let peerVerify: (@Sendable (String) async throws -> Bool)? = Self.verifiesPeers(on: address) ? whois.verify : nil
    let auth = AuthServerInterceptor.Config(gate: gate, peerVerify: peerVerify, versions: versions)
    return BridgeListener(server: try await serve(.init(host: address.description, port: port, auth: auth)))
  }
}

private struct BridgeListener: LinkListener {
  let server: BridgeServer

  var port: Int { server.port }

  func stop() async { await server.shutDown() }
}
