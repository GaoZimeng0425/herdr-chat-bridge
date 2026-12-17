import Foundation

/// 配对码格式（扫码配对）：Mac 菜单栏出二维码、手机扫码直连。单行紧凑 JSON（键序稳定），
/// 非线上协议，不进 proto。Swift 服务端与客户端共用这一份定义（两者都不再各持一份镜像）。
public struct PairPayload: Codable, Equatable, Sendable {
  public static let version = 1

  public let v: Int
  public let host: String
  public let port: Int
  public let token: String
  /// 机器名（可选，仅展示用）。
  public let name: String?
  /// 这台 Mac 全部能连的地址（`host:port`），按优先级排，第一个就是 `host:port`（multi-network）：
  /// 手机照着挨个试，换网不用重新配对。没有别的地址时是 nil、不出现在 JSON 里；旧 app 忽略它、只用 `host`。
  public let hosts: [String]?

  public init(host: String, port: Int, token: String, name: String? = nil, hosts: [String]? = nil) {
    self.v = Self.version
    self.host = host
    self.port = port
    self.token = token
    self.name = name
    self.hosts = hosts
  }

  /// 紧凑 JSON（sortedKeys：键序稳定，golden 测试与 QR 内容可逐字比对）。
  public func jsonString() throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(self)
    guard let string = String(data: data, encoding: .utf8) else {
      throw PairPayloadError(message: "配对码 JSON 编码失败")
    }
    return string
  }
}

public struct PairPayloadError: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
  public init(message: String) { self.message = message }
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
