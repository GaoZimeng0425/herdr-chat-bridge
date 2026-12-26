import RemoteLinkCore
import Testing
@testable import HerdrBridgeKit

/// 手机上装着的旧 app 只认这两串格式：编码出来的要一字不差。Android 的测试持同一份字面量。
@Suite struct PairingCodeTests {

  static let token = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

  static let golden = """
    {"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}
    """

  /// `hosts` 按优先级排，第一个就是 `host:port`；更旧的 app 忽略它、只用 `host`
  static let goldenWithHosts = """
    {"host":"192.168.56.114","hosts":["192.168.56.114:7790","172.28.96.235:7790"],"name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}
    """

  @Test(arguments: [
    (["100.119.43.15:7790"], golden),
    (["192.168.56.114:7790", "172.28.96.235:7790"], goldenWithHosts),
  ])
  func encodesWhatOlderAppsCanRead(addresses: [String], expected: String) throws {
    let pairing = try #require(Pairing(
      token: Self.token, endpoints: addresses.compactMap { Endpoint($0) }, name: "测试的 Mac"))
    #expect(PairingCode.encode(pairing) == expected)
    #expect(PairingCode.decode(expected) == .ok(pairing))
  }

  /// 生成→系统解码器读回：不依赖摄像头，客观证明出码内容没坏。
  @Test func qrRoundTrips() throws {
    let image = try #require(QrCode.image(for: Self.golden))
    let decoded = try #require(QrCode.decode(image))
    #expect(decoded == Self.golden)
  }
}
