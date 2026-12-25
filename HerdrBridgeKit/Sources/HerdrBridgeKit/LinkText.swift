import RemoteLinkCore
import RemoteLinkHost

extension NetworkID {
  /// 菜单、二维码小窗与日志里的叫法
  public var title: String {
    switch self {
    case .tailscale: "Tailscale"
    case .tunnel: "飞连"
    case .lan: "局域网"
    case .loopback: "只监听回环"
    default: rawValue
    }
  }
}

extension HostState {
  /// 正在听的地址，按优先级
  public var bindings: [Binding] {
    if case .listening(let bindings, _) = self { bindings } else { [] }
  }

  /// 该听而没听成的地址
  public var failures: [ListenFailure] {
    switch self {
    case .listening(_, let failures), .unavailable(.listenFailed(let failures)): failures
    case .stopped, .unavailable: []
    }
  }

  /// 一个地址都没听成时的说法：菜单原样显示、写日志
  public func problem(configuredHost: String?) -> String? {
    guard case .unavailable(let problem) = self else { return nil }
    return switch problem {
    case .noAddress:
      configuredHost.map {
        "本机现在没有 \($0) 这个地址，等它回来自动恢复；配置里 listen 只写端口（如 \":7790\"）就自动判定"
      } ?? "本机没有可监听的地址 · 连上 Tailscale、飞连或局域网后自动恢复"
    case .listenFailed(let failures):
      "\(failures.map { "\($0.address)" }.joined(separator: "、")) 都听不了，多半是端口被占；原因见日志，腾出来以后停止再启动"
    case .tokenStore(let reason):
      "令牌读不出来或存不进去：\(reason)；检查 ~/.config/herdr-chat-bridge/token 的权限后停止再启动"
    }
  }
}
