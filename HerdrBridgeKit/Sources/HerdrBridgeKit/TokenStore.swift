import Foundation

/// 鉴权 token 的读取（或首次生成）——移植 bridge/src/token.ts（技术方案 §5.1）：
/// 32 字节 hex，权限 600。生成后展示一次，配置到手机端。
public struct TokenStoreError: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
  public init(message: String) {
    self.message = message
  }
}

public enum TokenStore {

  public static func defaultTokenPath() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/herdr-chat-bridge/token")
  }

  /// 读取（或首次生成）token；已有文件以文件内容为准（trim）。
  @discardableResult
  public static func ensureToken(at path: URL? = nil) throws -> String {
    let url = path ?? defaultTokenPath()
    if
      let existing = try? String(contentsOf: url, encoding: .utf8),
      !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      return existing.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    // SystemRandomNumberGenerator 在 Apple 平台是 CSPRNG
    var rng = SystemRandomNumberGenerator()
    let token = (0..<32).map { _ in String(format: "%02x", UInt8(rng.next() % 256)) }.joined()
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    guard FileManager.default.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600]) else {
      throw TokenStoreError(message: "token 写入失败: \(url.path)")
    }
    // 防止被 umask 抬高（对齐 bun 的 write + chmod 两步）
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    return token
  }
}
