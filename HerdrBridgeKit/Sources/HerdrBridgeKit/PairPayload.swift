import Foundation

public struct PairPayloadError: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
  public init(message: String) {
    self.message = message
  }
}

/// 配对码内容（扫码配对）：Mac 菜单栏出二维码、手机扫码直连。单行 JSON，
/// 三端共享 golden 串锁格式（各端测试持有同一份字面量）。非线上协议，
/// 不进 proto——只是一次性的连接信息分发。
public struct PairPayload: Codable, Equatable, Sendable {
  public static let version = 1

  public let v: Int
  public let host: String
  public let port: Int
  public let token: String
  /// 机器名（可选，仅展示用）。
  public let name: String?

  public init(host: String, port: Int, token: String, name: String? = nil) {
    self.v = Self.version
    self.host = host
    self.port = port
    self.token = token
    self.name = name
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
