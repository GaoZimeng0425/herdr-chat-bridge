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

/// 监听方案（技术方案 §7.2）：绑哪个地址、按哪种网准入。只绑一个地址，绝不监听所有网卡。
/// 启动时判一次；网卡的地址变了重判，方案换了就换个地址重听。
public struct ListenPlan: Sendable, Equatable {
  /// bridge 所在的网，准入与对端校验跟着它走；nil = 只监听回环（本机自测）
  public let network: BridgeNetwork?
  public let host: String

  public init(network: BridgeNetwork?, host: String) {
    self.network = network
    self.host = host
  }

  /// 自动判本机在哪种网上、在那种网上的地址是什么；两样都没有是 nil。
  /// `tailscale ip -4` 读得到地址就是 Tailscale，否则看本机有没有私网地址，有就是飞连。
  public static func detect(_ facts: ListenFacts) -> ListenPlan? {
    if let ip = facts.tailscaleIPs?.first {
      return ListenPlan(network: .tailscale, host: ip)
    }
    if let address = LocalAddresses.advertised(facts.local, defaultInterface: facts.defaultInterface) {
      return ListenPlan(network: .feilian, host: address)
    }
    return nil
  }

  /// 配置里写死的监听地址（nil = 自动）加上本机的网络 → 监听方案；不给启动时给说法。
  /// 写死的地址得是本机在当前这种网上的地址，它在哪种网上，bridge 就算在哪种网上。
  public static func resolve(configured host: String?, _ facts: ListenFacts) -> Result<ListenPlan, ListenRefusal> {
    guard let host else {
      guard let plan = detect(facts) else {
        return .failure(ListenRefusal(
          message: "本机既没有 Tailscale 地址、也没有飞连或局域网的私网地址，没有可以监听的地址，拒绝启动；连上其中一个再启动"))
      }
      return .success(plan)
    }
    if NetPolicy.isIPAddress(host) ? NetPolicy.isLoopback(host) : host.lowercased() == "localhost" {
      return .success(ListenPlan(network: nil, host: host))
    }
    if let ip = facts.tailscaleIPs?.first(where: { NetPolicy.sameAddress($0, host) }) {
      return .success(ListenPlan(network: .tailscale, host: ip))
    }
    if NetPolicy.isPrivateIPv4(host),
       let own = facts.local.first(where: { NetPolicy.sameAddress($0.address, host) }) {
      return .success(ListenPlan(network: .feilian, host: own.address))
    }
    return .failure(ListenRefusal(message: Self.notAnAddressOfThisMachine(host)))
  }

  private static func notAnAddressOfThisMachine(_ host: String) -> String {
    "监听 \(host) 不是本机在当前这种网上的地址（Tailscale：tailscale ip -4 的结果；"
      + "飞连：飞连分给这台 Mac 的或局域网的私网地址），拒绝启动；"
      + "不写主机名（如 \":7790\"）就自动判定"
  }
}
