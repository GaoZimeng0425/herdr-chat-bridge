import Foundation
import HerdrBridgeKit
import Testing

/// 地址的比较与规范化（tailscale-feilian）：用例表与 RemoteSync 的 NetPolicyTests（在它的 ProtocolTests.swift 里）是同一组
@Suite
struct NetPolicyTests {

  @Test(arguments: [
    ("::ffff:127.0.0.1", "127.0.0.1"),
    ("::ffff:646d:7876", "100.109.120.118"),
    ("127.0.0.1", "127.0.0.1"),
    ("[FD7A:115C:A1E0:0000:0000:0000:0000:0001]", "fd7a:115c:a1e0::1"),
    (" Pad.Tail.ts.net ", "pad.tail.ts.net"),
    ("fd7a:115c:a1e0:0:0:0:0:1", "fd7a:115c:a1e0::1"),
    ("::ffff:7f00:1", "127.0.0.1"),
    ("::1", "::1"),
    ("0:0:0:0:0:0:0:1", "::1"),
    ("0:0:0:0:0:0:0:0", "::"),
    ("fd7a:115c:a1e0:be2d:7877:0:0:0", "fd7a:115c:a1e0:be2d:7877::"),
    ("1:0:0:2:0:0:3:4", "1::2:0:0:3:4"),
    ("0:0:0:0:0:ffff:127.0.0.1", "127.0.0.1"),
    ("1:2:3:4:5:6:1.2.3.4", "1:2:3:4:5:6:102:304"),
    ("127.0.0.0001", "127.0.0.1"),
    ("1:0:2:3:4:5:6:7", "1:0:2:3:4:5:6:7"),
    ("192.168.056.114", "192.168.56.114"),
  ])
  func canonicalAddress(input: String, expected: String) {
    #expect(NetPolicy.canonicalAddress(input) == expected)
  }

  @Test func sameAddressIgnoresNotation() {
    #expect(NetPolicy.sameAddress("::ffff:7f00:1", "127.0.0.1"))
    #expect(NetPolicy.sameAddress("fd7a:115c:a1e0:0:0:0:0:1", "[fd7a:115c:a1e0::1]"))
    #expect(!NetPolicy.sameAddress("127.0.0.1", "127.0.0.2"))
    #expect(NetPolicy.sameAddress("Pad.ts.net", "pad.ts.net"))
  }

  @Test func loopbackIsTheWholeRangeInBothFamilies() {
    #expect(NetPolicy.isLoopback("127.0.0.1"))
    #expect(NetPolicy.isLoopback("127.0.0.2"))
    #expect(NetPolicy.isLoopback("::1"))
    #expect(NetPolicy.isLoopback("::ffff:127.0.0.1"))
    #expect(!NetPolicy.isLoopback("192.168.56.114"))
    #expect(!NetPolicy.isLoopback("100.119.43.15"))
  }

  @Test(arguments: [
    "192.168.58.204", "10.1.2.3", "172.16.0.1", "::ffff:192.168.1.5",
  ])
  func privateIPv4IncludesTheMappedForm(host: String) {
    #expect(NetPolicy.isPrivateIPv4(host))
  }

  /// 飞连只分 IPv4：纯 IPv6（哪怕是私网段的 ULA）不算私网地址
  @Test(arguments: ["fd00::1", "fe80::1", "100.119.43.15", "8.8.8.8", "172.32.0.1", "example.com"])
  func nothingElseIsPrivateIPv4(host: String) {
    #expect(!NetPolicy.isPrivateIPv4(host))
  }
}
