import Foundation
import HerdrBridgeKit
import Testing

/// 本机在飞连这种网上用哪个地址见人。纯函数收一张表，顺序就是传入的顺序
@Suite
struct LocalAddressesTests {
  private func entry(_ name: String, _ address: String) -> InterfaceAddress {
    InterfaceAddress(name: name, address: address)
  }

  /// 飞连分给这台 Mac 的地址在 utun 上，局域网地址在 en0 上（2026-12-17 实测的形状）
  @Test func theTunnelAddressBeatsTheLanOne() {
    let addresses = [entry("utun4", "192.168.56.114"), entry("en0", "172.28.96.235")]
    #expect(LocalAddresses.tunnelPrivate(addresses) == "192.168.56.114")
    #expect(LocalAddresses.lanPrivate(addresses) == "172.28.96.235")
    #expect(LocalAddresses.advertised(addresses) == "192.168.56.114")
    #expect(LocalAddresses.hasPrivate(addresses))
  }

  @Test func aLanAddressAloneIsAdvertised() {
    let addresses = [entry("en0", "172.28.96.235")]
    #expect(LocalAddresses.tunnelPrivate(addresses) == nil)
    #expect(LocalAddresses.advertised(addresses) == "172.28.96.235")
    #expect(LocalAddresses.hasPrivate(addresses))
  }

  /// 隧道上没有私网地址（Tailscale 的 100.x 不是私网）时退回局域网
  @Test func aTunnelWithoutAPrivateAddressFallsBackToTheLan() {
    let addresses = [entry("utun3", "100.100.1.1"), entry("en0", "192.168.1.2")]
    #expect(LocalAddresses.tunnelPrivate(addresses) == nil)
    #expect(LocalAddresses.advertised(addresses) == "192.168.1.2")
    #expect(LocalAddresses.hasPrivate(addresses))
  }

  /// 两张隧道网卡都有私网地址时按顺序取第一张
  @Test func theFirstTunnelPrivateAddressWins() {
    let addresses = [entry("utun5", "10.8.8.7"), entry("utun6", "192.168.1.9")]
    #expect(LocalAddresses.tunnelPrivate(addresses) == "10.8.8.7")
    #expect(LocalAddresses.lanPrivate(addresses) == nil)
    #expect(LocalAddresses.advertised(addresses) == "10.8.8.7")
  }

  @Test func loopbackAloneIsNothing() {
    let addresses = [entry("lo0", "127.0.0.1")]
    #expect(LocalAddresses.advertised(addresses) == nil)
    #expect(!LocalAddresses.hasPrivate(addresses))
  }

  @Test func anEmptyListIsNothing() {
    #expect(LocalAddresses.advertised([]) == nil)
    #expect(!LocalAddresses.hasPrivate([]))
  }

  @Test func aTunnelPrivateAddressAloneCountsAsPrivate() {
    let addresses = [entry("utun5", "192.168.58.204")]
    #expect(LocalAddresses.hasPrivate(addresses))
    #expect(LocalAddresses.advertised(addresses) == "192.168.58.204")
  }

  /// 读系统的那一步真的读得到这台机器的地址；形状不假，只看它不空、都是 IPv4
  @Test func systemAddressesReadRunningIPv4Interfaces() {
    let addresses = LocalAddresses.systemAddresses()
    #expect(!addresses.isEmpty)
    #expect(addresses.allSatisfy { NetPolicy.isIPAddress($0.address) })
    #expect(addresses.contains { $0.name == "lo0" && $0.address == "127.0.0.1" })
  }

  /// 默认网卡上的私网地址优先（Mac 上连着好几张网卡时按系统选定的那张走）
  @Test func theDefaultInterfacesAddressBeatsTheFirstInOrder() {
    let addresses = [entry("en7", "10.63.199.49"), entry("en0", "172.28.96.60")]
    #expect(LocalAddresses.lanPrivate(addresses, defaultInterface: "en0") == "172.28.96.60")
    #expect(LocalAddresses.advertised(addresses, defaultInterface: "en0") == "172.28.96.60")
    #expect(LocalAddresses.hasPrivate(addresses))
  }

  @Test func withoutADefaultInterfaceTheFirstInOrderIsAdvertised() {
    let addresses = [entry("en7", "10.63.199.49"), entry("en0", "172.28.96.60")]
    #expect(LocalAddresses.lanPrivate(addresses, defaultInterface: nil) == "10.63.199.49")
    #expect(LocalAddresses.advertised(addresses, defaultInterface: nil) == "10.63.199.49")
  }

  /// 默认网卡不在列表里（比如它没有私网地址）时退回按传入顺序取第一个
  @Test func aDefaultInterfaceMissingFromTheListChangesNothing() {
    let addresses = [entry("en7", "10.63.199.49"), entry("en0", "172.28.96.60")]
    #expect(LocalAddresses.lanPrivate(addresses, defaultInterface: "eth9") == "10.63.199.49")
    #expect(LocalAddresses.advertised(addresses, defaultInterface: "eth9") == "10.63.199.49")
  }

  /// 默认网卡的退路排在隧道后面：隧道上有私网地址时根本轮不到它
  @Test func theTunnelStillBeatsTheDefaultInterface() {
    let addresses = [entry("utun4", "192.168.56.114"), entry("en7", "10.63.199.49"), entry("en0", "172.28.96.60")]
    #expect(LocalAddresses.advertised(addresses, defaultInterface: "en0") == "192.168.56.114")
  }

  /// 读系统的那一步真的读得到默认网卡的名字；机器断网时是 nil，这条不断言它一定有
  @Test func defaultInterfaceNameReadsTheSystem() {
    if let name = LocalAddresses.defaultInterfaceName() {
      #expect(!name.hasPrefix("utun"))
      #expect(!name.hasPrefix("lo"))
    }
  }
}
