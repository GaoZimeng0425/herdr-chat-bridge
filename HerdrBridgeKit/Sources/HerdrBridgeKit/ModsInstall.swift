import Foundation

/// Mods 的落点与写给它的配置（mods-live-channel 02）。
///
/// bridge 每次启动在回环端口上起上报入口，把端口与口令写进 Mods 目录里的生成文件；Mods 读它
/// （每次请求模型前重读，所以端口不必固定）。Mods 文件本身的安装、更新与卸载在 04 票：
/// `root` 就是本地 marketplace（`.claude-plugin/marketplace.json` + `plugins/<名字>/`），
/// Mods 目录是其中那个插件目录。
public struct ModsLocation: Sendable {

  public static let pluginName = "herdr-chat-bridge"

  /// marketplace 目录。
  public var root: URL
  /// 本地口令：与 bridge 的 token、hook 密钥同处，只给本用户读。
  public var tokenURL: URL

  public init(root: URL, tokenURL: URL) {
    self.root = root
    self.tokenURL = tokenURL
  }

  /// 默认落点：`~/.config/herdr-chat-bridge/mods` 与 `~/.config/herdr-chat-bridge/mods-token`。
  public static func standard() -> ModsLocation {
    let support = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/herdr-chat-bridge")
    return ModsLocation(root: support.appendingPathComponent("mods"), tokenURL: support.appendingPathComponent("mods-token"))
  }

  /// Mods 目录（Mods 里 `$.plugin.root` 指的就是它）。
  public var pluginDir: URL { root.appendingPathComponent("plugins/\(ModsLocation.pluginName)") }

  /// 写给 Mods 的上报配置。
  public var endpointConfigURL: URL { pluginDir.appendingPathComponent("endpoint.json") }
}

/// 本地口令：Mods 每次上报都带它，bridge 只收带对口令的（本机其它程序不能随便往 bridge 里塞内容）。
public enum ModsToken {

  /// 读取（或首次生成）口令：32 字节 hex，权限 600。已有文件以文件内容为准（trim）。
  @discardableResult
  public static func ensure(at url: URL) throws -> String {
    if let existing = try? String(contentsOf: url, encoding: .utf8) {
      let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    let token = randomHexToken()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard FileManager.default.createFile(atPath: url.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])
    else {
      throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
    }
    // 防止被 umask 抬高
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    return token
  }
}

/// 32 字节随机数的 hex（SystemRandomNumberGenerator 在 Apple 平台是 CSPRNG）。
func randomHexToken() -> String {
  var rng = SystemRandomNumberGenerator()
  return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
}

/// 写给 Mods 的上报配置：Mods 拿 `url` 和 `token` 往上报入口 POST。
public struct ModsEndpointConfig: Codable, Equatable, Sendable {
  public var v: Int
  public var url: String
  public var token: String

  public init(port: Int, token: String) {
    v = 1
    url = "http://127.0.0.1:\(port)\(ModsIngestEndpoint.reportPath)"
    self.token = token
  }

  /// 原子写、权限 600（里面是口令）。内容没变就不重写（Mods 不必重读）；权限不对则照旧收紧。
  public func write(to url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(self) + Data("\n".utf8)
    let fm = FileManager.default
    if (try? Data(contentsOf: url)) != data {
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
    }
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  public static func read(from url: URL) throws -> ModsEndpointConfig {
    try JSONDecoder().decode(ModsEndpointConfig.self, from: Data(contentsOf: url))
  }
}
