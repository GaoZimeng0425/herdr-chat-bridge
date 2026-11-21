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

  /// 生成→系统解码器读回：不依赖摄像头，客观证明出码内容没坏。
  @Test func qrRoundTrips() throws {
    let image = try #require(QrCode.image(for: Self.golden))
    let decoded = try #require(QrCode.decode(image))
    #expect(decoded == Self.golden)
  }
}
