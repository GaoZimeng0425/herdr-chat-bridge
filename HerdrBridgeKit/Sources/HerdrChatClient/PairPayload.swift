import Foundation

/// 配对码内容（扫码配对，解码侧）：Mac 菜单栏二维码里的单行 JSON。
/// 与 HerdrBridgeKit 的编码侧是两份实现（HerdrChatClient 不链服务端 target，
/// 是包的既有分层）；三端测试持有同一份 golden 串锁同步。
/// 非线上协议，不进 proto——只是一次性的连接信息分发。
public struct PairPayload: Decodable, Equatable, Sendable {
  public static let version = 1

  public let v: Int
  public let host: String
  public let port: Int
  public let token: String
  /// 机器名（可选，仅展示用）。
  public let name: String?
}

/// 解码结果：ok / 版本太新（提示升级 app）/ 不是配对码（扫到了别的码）。
public enum PairParseOutcome: Equatable, Sendable {
  case ok(PairPayload)
  case newerVersion
  case notPairCode
}

public func parsePairPayload(_ string: String) -> PairParseOutcome {
  guard let data = string.data(using: .utf8) else { return .notPairCode }
  // JSONDecoder 默认忽略未知键：向后兼容，v1 解码器跳过将来加的字段
  guard let payload = try? JSONDecoder().decode(PairPayload.self, from: data) else {
    return .notPairCode
  }
  guard payload.v == PairPayload.version else { return .newerVersion }
  guard !payload.host.isEmpty, payload.port > 0, !payload.token.isEmpty else {
    return .notPairCode
  }
  return .ok(payload)
}
