import Foundation

/// mac app 的启动配置：兼容读取 bun bridge 的 `~/.config/herdr-chat-bridge/config.json`
/// （05 票收编后用户/手机端无需动配置）。缺文件/坏 JSON → 全默认值（对齐 bun
/// loadConfig 的 ENOENT 走默认，外加 app 不该因配置坏就崩）。historyLimit 键被
/// 忽略——Swift 版由 ChatService 固定默认 50。
public struct BridgeConfig: Sendable, Equatable {

  /// bun 默认 listen（**本机部署假设**：这是部署机的 Tailscale IP，沿袭 bun
  /// config.ts 的字面默认；其他机器上会被 checkListenHost 拦下并提示配置 listen）。
  public var listenHost: String
  public var listenPort: Int
  /// 可选：tailscale whois 登录名精确匹配（nil = 同 tailnet 任意设备放行）。
  public var tailnetUser: String?
  /// GUI app 的 PATH 很短（launchd）：默认命令解析成绝对路径（存在时）。
  public var hcCommand: [String]
  /// PermissionRequest hook 本机端点端口（09 票，只绑 127.0.0.1；改了要在菜单里重装 hook，
  /// 脚本里写死了端口）。
  public var hookPort: Int

  public init(
    listenHost: String = "100.119.43.15",
    listenPort: Int = 7790,
    tailnetUser: String? = nil,
    hcCommand: [String] = ["hc", "connect"],
    hookPort: Int = 7791
  ) {
    self.listenHost = listenHost
    self.listenPort = listenPort
    self.tailnetUser = tailnetUser
    self.hcCommand = hcCommand
    self.hookPort = hookPort
  }

  public static func defaultConfigPath() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/herdr-chat-bridge/config.json")
  }

  /// 读取（或全默认）。`listen` 形如 "host:port"；解析不动 listen 就落默认。
  public static func load(
    path: URL? = nil,
    hcDefaultPath: String = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".local/bin/hc").path
  ) -> BridgeConfig {
    let url = path ?? defaultConfigPath()
    guard
      let data = try? Data(contentsOf: url),
      let fields = try? JSONDecoder().decode(Fields.self, from: data)
    else {
      return defaultConfig(hcDefaultPath: hcDefaultPath)
    }
    var config = defaultConfig(hcDefaultPath: hcDefaultPath)
    if let listen = fields.listen {
      let parts = listen.split(separator: ":", maxSplits: 1)
      if let port = parts.count == 2 ? Int(parts[1]) : nil, !parts[0].isEmpty {
        config.listenHost = String(parts[0])
        config.listenPort = port
      }
    }
    if let tailnetUser = fields.tailnetUser, !tailnetUser.isEmpty {
      config.tailnetUser = tailnetUser
    }
    if let hcCommand = fields.hcCommand, hcCommand.count >= 2 {
      config.hcCommand = hcCommand
    }  // count < 2（如只配了 ["hc"]）静默落默认：runProcess 需要完整命令行
    if let hookPort = fields.hookPort, (1...65535).contains(hookPort) {
      config.hookPort = hookPort
    }
    return config
  }

  private static func defaultConfig(hcDefaultPath: String) -> BridgeConfig {
    // 绝对路径存在才替换（测试注入路径不存在 → 保持 ["hc","connect"]）
    guard FileManager.default.isExecutableFile(atPath: hcDefaultPath) else {
      return BridgeConfig()
    }
    return BridgeConfig(hcCommand: [hcDefaultPath, "connect"])
  }

  private struct Fields: Decodable {
    var listen: String?
    var tailnetUser: String?
    var hcCommand: [String]?
    var hookPort: Int?
  }
}
