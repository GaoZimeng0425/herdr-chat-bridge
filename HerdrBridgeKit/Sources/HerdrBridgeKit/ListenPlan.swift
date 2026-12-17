import Foundation

/// 判监听方案要的本机网络事实，现读一遍（技术方案 §7.2）。
public struct ListenFacts: Sendable {
  /// `tailscale ip -4` 的结果；nil = 命令跑不起来（没装 Tailscale）
  public var tailscaleIPs: [String]?
  /// 本机正在运行的网卡上的 IPv4
  public var local: [InterfaceAddress]
  /// 当前默认网络那张网卡
  public var defaultInterface: String?

  public init(tailscaleIPs: [String]?, local: [InterfaceAddress], defaultInterface: String?) {
    self.tailscaleIPs = tailscaleIPs
    self.local = local
    self.defaultInterface = defaultInterface
  }

  /// 现读：`tailscale ip -4` 跑不起来按「没有 Tailscale」算，不抛
  public static func probe(tailscaleIPv4: @Sendable () async throws -> [String]) async -> ListenFacts {
    let ips = try? await tailscaleIPv4()
    return ListenFacts(
      tailscaleIPs: ips,
      local: LocalAddresses.systemAddresses(),
      defaultInterface: LocalAddresses.defaultInterfaceName())
  }
}

/// 不给启动的说法：菜单上原样显示、写日志
public struct ListenRefusal: Error, Sendable, Equatable, CustomStringConvertible {
  public let message: String
  public var description: String { message }

  public init(message: String) {
    self.message = message
  }
}

/// 一个要监听的地址，和它在哪种网上（multi-network）：准入与对端校验按网走，一个绑定一个服务端。
public struct ListenBinding: Sendable, Equatable {
  public enum Kind: Sendable, Equatable {
    /// Tailscale 分的
    case tailscale
    /// 飞连这类 VPN 分给本机的（在隧道网卡上）
    case tunnel
    /// 普通网卡上的局域网地址
    case lan
    /// 配置里写死的回环（本机自测）
    case loopback

    /// 菜单里的叫法
    public var title: String {
      switch self {
      case .tailscale: "Tailscale"
      case .tunnel: "飞连"
      case .lan: "局域网"
      case .loopback: "只监听回环"
      }
    }
  }

  /// 这个地址所在的网；nil = 回环（只给本机自测，不看有没有网）
  public let network: BridgeNetwork?
  public let host: String
  public let kind: Kind

  public init(network: BridgeNetwork?, host: String, kind: Kind) {
    self.network = network
    self.host = host
    self.kind = kind
  }
}

/// 监听方案（技术方案 §7.2）：一组要监听的地址，有哪种网绑哪个、互不排斥，排在前面的优先
/// （配对码按这个顺序带出去，手机照着挨个试）。只绑本机的具体地址，绝不监听所有网卡。
/// 启动时判一次；网卡的地址变了重判，方案换了就让监听跟上。
public struct ListenPlan: Sendable, Equatable {
  /// 按优先级排：Tailscale、飞连的隧道、局域网，有哪个带哪个；至少一个（一样都没有时判方案的一方给 nil，不造空方案）
  public let bindings: [ListenBinding]

  public init(bindings: [ListenBinding]) {
    precondition(!bindings.isEmpty, "监听方案里至少要有一个地址")
    self.bindings = bindings
  }

  /// 要监听的地址，按优先级
  public var hosts: [String] {
    bindings.map(\.host)
  }

  /// 配对码里排第一的地址 = 优先级最高的那个
  public var host: String {
    bindings[0].host
  }

  /// 某个地址在哪种网上（起服务端时按它配鉴权）；不在这个方案里是 nil
  public func network(of host: String) -> BridgeNetwork? {
    bindings.first { NetPolicy.sameAddress($0.host, host) }?.network
  }

  /// 自动判本机在哪些网上、在各网上的地址是什么；一样都没有是 nil。
  /// `tailscale ip -4` 读得到地址就是 Tailscale 之一；隧道网卡上的私网地址是飞连的，默认网卡上的私网地址是局域网的。
  public static func detect(_ facts: ListenFacts) -> ListenPlan? {
    var bindings: [ListenBinding] = []
    // 同一个地址只留排在前面的那个（隧道网卡与普通网卡上可能是同一个地址）
    func add(_ binding: ListenBinding) {
      guard !bindings.contains(where: { NetPolicy.sameAddress($0.host, binding.host) }) else { return }
      bindings.append(binding)
    }
    if let ip = facts.tailscaleIPs?.first {
      add(ListenBinding(network: .tailscale, host: ip, kind: .tailscale))
    }
    if let tunnel = LocalAddresses.tunnelPrivate(facts.local) {
      add(ListenBinding(network: .feilian, host: tunnel, kind: .tunnel))
    }
    if let lan = LocalAddresses.lanPrivate(facts.local, defaultInterface: facts.defaultInterface) {
      add(ListenBinding(network: .feilian, host: lan, kind: .lan))
    }
    return bindings.isEmpty ? nil : ListenPlan(bindings: bindings)
  }

  /// 配置里写死的监听地址（nil = 自动）加上本机的网络 → 监听方案；不给启动时给说法。
  /// 写死的地址得是本机在当前这种网上的地址，它在哪种网上，bridge 就算在哪种网上；写死的只监听它一个。
  public static func resolve(configured host: String?, _ facts: ListenFacts) -> Result<ListenPlan, ListenRefusal> {
    guard let host else {
      guard let plan = detect(facts) else {
        return .failure(ListenRefusal(
          message: "本机既没有 Tailscale 地址、也没有飞连或局域网的私网地址，没有可以监听的地址，拒绝启动；连上其中一个再启动"))
      }
      return .success(plan)
    }
    if NetPolicy.isIPAddress(host) ? NetPolicy.isLoopback(host) : host.lowercased() == "localhost" {
      return .success(ListenPlan(bindings: [ListenBinding(network: nil, host: host, kind: .loopback)]))
    }
    if let ip = facts.tailscaleIPs?.first(where: { NetPolicy.sameAddress($0, host) }) {
      return .success(ListenPlan(bindings: [ListenBinding(network: .tailscale, host: ip, kind: .tailscale)]))
    }
    if NetPolicy.isPrivateIPv4(host),
       let own = facts.local.first(where: { NetPolicy.sameAddress($0.address, host) }) {
      return .success(ListenPlan(bindings: [ListenBinding(
        network: .feilian, host: own.address,
        kind: LocalAddresses.isTunnelInterface(own.name) ? .tunnel : .lan)]))
    }
    return .failure(ListenRefusal(message: Self.notAnAddressOfThisMachine(host)))
  }

  private static func notAnAddressOfThisMachine(_ host: String) -> String {
    "监听 \(host) 不是本机在当前这种网上的地址（Tailscale：tailscale ip -4 的结果；"
      + "飞连：飞连分给这台 Mac 的或局域网的私网地址），拒绝启动；"
      + "不写主机名（如 \":7790\"）就自动判定"
  }
}
