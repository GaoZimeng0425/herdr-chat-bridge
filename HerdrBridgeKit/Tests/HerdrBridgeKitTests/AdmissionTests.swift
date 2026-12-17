import Foundation
import HerdrBridgeKit
import Testing

/// 准入按「网」问：bridge 在哪种网上，就放行那种网的网段（回环两种都放行）
@Suite
struct AdmissionTests {

  @Test func eachNetworkRejectsInItsOwnWords() {
    #expect(BridgeNetwork.tailscale.admission.rejection == "只接受来自 Tailscale 网络的连接")
    #expect(BridgeNetwork.feilian.admission.rejection == "只接受来自飞连或局域网的连接")
  }

  /// 两档互斥：同一张地址最多只有一种网放行。回环两种都放行，不在这张表里
  @Test(arguments: [
    "100.64.0.1", "100.127.255.255", "fd7a:115c:a1e0::1", "::ffff:100.64.0.1",
    "10.0.0.1", "172.16.0.1", "192.168.1.5", "::ffff:192.168.1.5",
  ])
  func theTwoNetworksNeverAdmitTheSameAddress(host: String) {
    #expect(BridgeNetwork.allCases.filter { $0.admission.admits(host) }.count == 1)
  }

  @Test(arguments: [
    "100.109.120.118", "100.64.0.1", "100.127.255.255", "fd7a:115c:a1e0::be2d:7877",
    "127.0.0.1", "::1", "::ffff:100.109.120.118", "::ffff:646d:7876", "[fd7a:115c:a1e0::1]",
    "fd7a:115c:a1e0::1%en0", " 100.64.0.1 ", "0:0:0:0:0:ffff:100.109.120.118",
  ])
  func tailscaleAllowsItsOwnRangesAndLoopback(host: String) {
    #expect(BridgeNetwork.tailscale.admission.admits(host))
  }

  @Test(arguments: [
    "", "192.168.1.5", "10.0.0.2", "100.63.255.255", "100.128.0.1", "::ffff:192.168.1.5",
    "fd7a:115c:a1e1::1", "fd00::1", "fe80::1", "example.ts.net", "localhost", "0.0.0.0",
    "[fd7a:115c:a1e0::1]:7790", "100.64.0.1:7790",
  ])
  func tailscaleRejectsEverythingElse(host: String) {
    #expect(!BridgeNetwork.tailscale.admission.admits(host))
  }

  /// 飞连放行 IPv4 私网加回环，含 IPv4-mapped IPv6 按 IPv4 判
  @Test(arguments: [
    "10.0.0.1", "10.255.255.254", "172.16.0.1", "172.31.255.255", "192.168.0.1", "192.168.255.255",
    "::ffff:192.168.1.5", "172.28.96.60", "192.168.58.204", "192.168.56.114", "127.0.0.1", "::1",
  ])
  func feilianAllowsPrivateRangesAndLoopback(host: String) {
    #expect(BridgeNetwork.feilian.admission.admits(host))
  }

  /// 两档互斥：Tailscale 网段、链路本地、公网、域名在飞连档一律不放行
  @Test(arguments: [
    "9.255.255.255", "11.0.0.0", "172.15.255.255", "172.32.0.0", "192.167.1.1", "192.169.1.1",
    "::ffff:100.64.0.1", "100.64.0.1", "100.127.255.255", "fd7a:115c:a1e0::1", "169.254.1.1",
    "8.8.8.8", "example.com", "",
  ])
  func feilianRejectsEverythingOutsideThePrivateRanges(host: String) {
    #expect(!BridgeNetwork.feilian.admission.admits(host))
  }

  /// grpc 的 remotePeer 认不出的形状（unix 套接字、未知）两种网都不放行
  @Test(arguments: ["unix:/tmp/sock", "<unknown>"])
  func unparseablePeersAreAdmittedByNoNetwork(peer: String) {
    #expect(BridgeNetwork.allCases.allSatisfy { !$0.admission.admits(peer) })
  }
}
