import RemoteLinkCore

extension BridgeConfig {
  /// 要在哪几种网上听，按优先级。配置里写死了地址就只认那一个：它在哪种网上就按哪种网放行。
  /// 写的既不是 IP 也不是 localhost 时一种都没有，照「没有地址可听」报。
  public var networks: [any LinkNetwork] {
    let automatic: [any LinkNetwork] = [TailscaleNetwork(), PrivateTunnelNetwork(), LocalAreaNetwork()]
    guard let listenHost else { return automatic }
    let pinned = NetAddress(listenHost)
    if pinned?.isLoopback ?? HostName.same(listenHost, "localhost") { return [LoopbackNetwork()] }
    guard let pinned else { return [] }
    return automatic.map { PinnedNetwork(base: $0, pinned: pinned) }
  }
}

/// 只在本机真有这个地址时才算连着的一种网
private struct PinnedNetwork: LinkNetwork {
  let base: any LinkNetwork
  let pinned: NetAddress

  var id: NetworkID { base.id }

  func admits(_ source: NetAddress) -> Bool { base.admits(source) }

  func address(on interfaces: LocalInterfaces) -> NetAddress? {
    base.address(on: LocalInterfaces(
      entries: interfaces.entries.filter { $0.address == pinned }, defaultName: interfaces.defaultName))
  }
}
