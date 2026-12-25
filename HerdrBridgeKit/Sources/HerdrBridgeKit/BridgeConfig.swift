import Foundation

/// mac app 的启动配置：兼容读取 bun bridge 的 `~/.config/herdr-chat-bridge/config.json`
/// （05 票收编后用户/手机端无需动配置）。缺文件/坏 JSON → 全默认值（对齐 bun
/// loadConfig 的 ENOENT 走默认，外加 app 不该因配置坏就崩）。historyLimit 键被
/// 忽略——Swift 版由 ChatService 固定默认 50。
public struct BridgeConfig: Sendable, Equatable {

  /// 监听地址。nil = 自动：本机连着哪几种网就在哪几个地址上听，见 ``networks``。
  public var listenHost: String?
  public var listenPort: Int
  /// 可选：tailscale whois 登录名精确匹配（nil = 同 tailnet 任意设备放行）。
  public var tailnetUser: String?
  /// GUI app 的 PATH 很短（launchd）：默认命令解析成绝对路径（存在时）。
  public var hcCommand: [String]
  /// Herdr 窗口程序的命令（new-space-and-session 01：新建会话走它）；定位与 hc 同一套——
  /// 加载时常见位置有就用绝对路径（GUI 进程的 PATH 很短）。
  public var herdrAppCommand: [String]

  public init(
    listenHost: String? = nil,
    listenPort: Int = 7790,
    tailnetUser: String? = nil,
    hcCommand: [String] = ["hc", "connect"],
    herdrAppCommand: [String] = ["herdr-app"]
  ) {
    self.listenHost = listenHost
    self.listenPort = listenPort
    self.tailnetUser = tailnetUser
    self.hcCommand = hcCommand
    self.herdrAppCommand = herdrAppCommand
  }

  public static func defaultConfigPath() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/herdr-chat-bridge/config.json")
  }

  /// 手机配对用的令牌，换库以前生成的照样认
  public static func defaultTokenPath() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/herdr-chat-bridge/token")
  }

  /// 读取（或全默认）。`listen` 形如 "host:port"，只写端口（":port"）时主机自动判定；
  /// 解析不动 listen 就落默认。
  public static func load(
    path: URL? = nil,
    hcDefaultPath: String = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".local/bin/hc").path,
    herdrAppDefaultPaths: [String] = [
      "/Applications/Herdr.app/Contents/MacOS/Herdr",
      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/herdr-app").path,
    ]
  ) -> BridgeConfig {
    let url = path ?? defaultConfigPath()
    guard
      let data = try? Data(contentsOf: url),
      let fields = try? JSONDecoder().decode(Fields.self, from: data)
    else {
      return defaultConfig(hcDefaultPath: hcDefaultPath, herdrAppDefaultPaths: herdrAppDefaultPaths)
    }
    var config = defaultConfig(hcDefaultPath: hcDefaultPath, herdrAppDefaultPaths: herdrAppDefaultPaths)
    if let listen = fields.listen {
      let parts = listen.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
      if let port = parts.count == 2 ? Int(parts[1]) : nil {
        config.listenHost = parts[0].isEmpty ? nil : String(parts[0])
        config.listenPort = port
      }
    }
    if let tailnetUser = fields.tailnetUser, !tailnetUser.isEmpty {
      config.tailnetUser = tailnetUser
    }
    if let hcCommand = fields.hcCommand, hcCommand.count >= 2 {
      config.hcCommand = hcCommand
    }  // count < 2（如只配了 ["hc"]）静默落默认：runProcess 需要完整命令行
    if let herdrAppCommand = fields.herdrAppCommand, let first = herdrAppCommand.first, !first.isEmpty {
      config.herdrAppCommand = herdrAppCommand
    }  // 空命令落默认：可执行文件路径是第一个词
    return config
  }

  private static func defaultConfig(hcDefaultPath: String, herdrAppDefaultPaths: [String]) -> BridgeConfig {
    var config = BridgeConfig()
    // 绝对路径存在才替换（测试注入路径不存在 → 保持字面默认）
    if FileManager.default.isExecutableFile(atPath: hcDefaultPath) {
      config.hcCommand = [hcDefaultPath, "connect"]
    }
    if let found = herdrAppDefaultPaths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
      config.herdrAppCommand = [found]
    }
    return config
  }

  private struct Fields: Decodable {
    var listen: String?
    var tailnetUser: String?
    var hcCommand: [String]?
    var herdrAppCommand: [String]?
  }
}
