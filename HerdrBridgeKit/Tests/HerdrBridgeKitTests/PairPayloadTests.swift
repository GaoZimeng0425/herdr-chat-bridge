import Foundation
import Testing
@testable import HerdrBridgeKit

/// 配对码 golden 串：三端（mac 编码 / Android+iOS 解码）测试各持同一份字面量，
/// 改格式 = 三端测试同一个 commit 里一起红。
@Suite struct PairPayloadTests {

  static let golden = """
    {"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}
    """

  @Test func encodesGoldenJson() throws {
    let payload = PairPayload(
      host: "100.119.43.15",
      port: 7790,
      token: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      name: "测试的 Mac"
    )
    #expect(try payload.jsonString() == Self.golden)
  }

  /// multi-network：带全部地址的配对码。`hosts` 按优先级排，第一个就是 `host:port`。Android 的测试持同一份字面量。
  static let goldenWithHosts = """
    {"host":"192.168.56.114","hosts":["192.168.56.114:7790","172.28.96.235:7790"],"name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}
    """

  @Test func encodesEveryAddressInPriorityOrder() throws {
    let payload = PairPayload(
      host: "192.168.56.114",
      port: 7790,
      token: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
      name: "测试的 Mac",
      hosts: ["192.168.56.114:7790", "172.28.96.235:7790"]
    )
    #expect(try payload.jsonString() == Self.goldenWithHosts)
  }

  /// 只认得 v1 老字段的解码器（忽略未知键）读带 `hosts` 的码：`host` / `port` / `token` 一个不变——
  /// 没 upgraded 的手机 app 扫新码仍连得上排第一的那个地址
  @Test func anOlderDecoderIgnoresTheExtraAddresses() throws {
    struct OlderPayload: Decodable, Equatable {
      let host: String
      let port: Int
      let token: String
    }
    let older = try JSONDecoder().decode(OlderPayload.self, from: Data(Self.goldenWithHosts.utf8))
    #expect(older == OlderPayload(
      host: "192.168.56.114", port: 7790,
      token: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"))
  }

  /// 生成→系统解码器读回：不依赖摄像头，客观证明出码内容没坏。
  @Test func qrRoundTrips() throws {
    let image = try #require(QrCode.image(for: Self.golden))
    let decoded = try #require(QrCode.decode(image))
    #expect(decoded == Self.golden)
  }
}
