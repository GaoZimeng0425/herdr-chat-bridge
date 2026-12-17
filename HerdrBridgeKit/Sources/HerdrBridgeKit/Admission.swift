import Foundation

/// 谁能连进来：按来源地址判。bridge 在哪种网上，就问那种网的准入（技术方案 §5.1）。
public protocol Admission: Sendable {
  func admits(_ address: String) -> Bool
  /// 不放行时回给对方的说法
  var rejection: String { get }
}

/// bridge 所在的网。自动判：`tailscale ip -4` 读得到地址就是 Tailscale，否则本机有私网地址就是飞连。
/// 加一种网只要加一个实现 ``Admission`` 的类型，在这里登记。
public enum BridgeNetwork: String, Sendable, CaseIterable {
  case tailscale
  case feilian

  /// 菜单里的叫法
  public var title: String {
    switch self {
    case .tailscale: "Tailscale"
    case .feilian: "飞连"
    }
  }

  /// 这种网的准入
  public var admission: any Admission {
    switch self {
    case .tailscale: TailscaleNetwork()
    case .feilian: FeilianNetwork()
    }
  }
}

/// Tailscale 网络：放行 `100.64.0.0/10` 和 `fd7a:115c:a1e0::/48`
public struct TailscaleNetwork: Admission {
  public init() {}

  public func admits(_ address: String) -> Bool {
    NetPolicy.isAllowed(address, trusted: trusts)
  }

  public var rejection: String { "只接受来自 Tailscale 网络的连接" }

  /// 在不在 Tailscale 网段里，回环不算
  func contains(_ raw: String) -> Bool {
    NetPolicy.lies(raw, within: trusts)
  }

  private func trusts(_ address: NetPolicy.Address) -> Bool {
    switch address {
    case .v4(let bytes): NetPolicy.isTailscaleV4(bytes)
    case .v6(let bytes): NetPolicy.isTailscaleV6(bytes)
    }
  }
}

/// 飞连网络：放行 IPv4 私网。飞连分给设备的地址取在公司自己选的私网网段里，
/// 两台在同一个局域网里时也是这些网段
public struct FeilianNetwork: Admission {
  public init() {}

  public func admits(_ address: String) -> Bool {
    NetPolicy.isAllowed(address, trusted: trusts)
  }

  public var rejection: String { "只接受来自飞连或局域网的连接" }

  /// 纯 IPv6 不是私网，飞连只分 IPv4 地址
  private func trusts(_ address: NetPolicy.Address) -> Bool {
    if case .v4(let bytes) = address { return NetPolicy.isPrivateV4(bytes) }
    return false
  }
}
