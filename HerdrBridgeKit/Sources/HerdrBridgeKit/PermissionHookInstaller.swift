import Foundation

/// hook 安装器的文件 I/O 层（09 票）：合并/撤回交给 `PermissionHookSettings` 纯函数，
/// 这里只管落盘纪律——写 settings.json 前整份备份、原子写、首次安装留安装前快照
/// （卸载时字节级复原用），以及 hook 脚本与密钥文件的生成和清理。
/// 脚本、密钥、端点套接字同在 `supportDir`（属主独占 700）。
public struct PermissionHookInstaller: Sendable {

  public var settingsURL: URL
  /// 脚本、密钥、套接字所在目录（默认 `~/.config/herdr-chat-bridge`，与 token 同处）。
  public var supportDir: URL

  public init(settingsURL: URL, supportDir: URL) {
    self.settingsURL = settingsURL
    self.supportDir = supportDir
  }

  public static func standard() -> PermissionHookInstaller {
    let home = FileManager.default.homeDirectoryForCurrentUser
    return PermissionHookInstaller(
      settingsURL: home.appendingPathComponent(".claude/settings.json"),
      supportDir: home.appendingPathComponent(".config/herdr-chat-bridge")
    )
  }

  public var scriptURL: URL { supportDir.appendingPathComponent("\(PermissionHookSettings.marker).sh") }
  public var secretURL: URL { supportDir.appendingPathComponent("hook-secret") }
  /// bridge 的 hook 端点（`HookEndpoint`）。
  public var socketURL: URL { supportDir.appendingPathComponent("hook.sock") }
  /// 每次改写前的整份备份（覆盖式，总是「上一次写之前」的样子）。
  public var backupURL: URL { sibling(suffix: ".herdr-chat-bridge.bak") }
  /// 首次安装前的原文件（卸载复原的依据，卸载后删除）。
  public var pristineURL: URL { sibling(suffix: ".herdr-chat-bridge.pristine") }

  public var command: String { "'\(scriptURL.path)'" }

  public func isInstalled() -> Bool {
    guard let data = try? Data(contentsOf: settingsURL), let parsed = HcJSON.parse(data) else { return false }
    return PermissionHookSettings.isInstalled(parsed)
  }

  public func install() throws {
    try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
    _ = try HookSecret.ensure(at: secretURL)
    try writeScript()

    let current = try? Data(contentsOf: settingsURL)
    let parsed: HcJSON
    if let current {
      guard let value = HcJSON.parse(current) else {
        throw PermissionHookSettings.Malformed(description: "\(settingsURL.path) 不是合法 JSON，拒绝改写")
      }
      parsed = value
    } else {
      parsed = [:]
    }
    let merged = try PermissionHookSettings.install(into: parsed, command: command)
    guard merged != parsed else { return }

    if !PermissionHookSettings.isInstalled(parsed) {
      // 文件原本不存在时快照记为零字节（合法 JSON 不会为空），卸载时据此删文件
      try writeFile(current ?? Data(), to: pristineURL, permissions: 0o600)
    }
    try replaceSettings(with: PermissionHookSettings.render(merged), previous: current)
  }

  public func uninstall() throws {
    if let current = try? Data(contentsOf: settingsURL) {
      guard let parsed = HcJSON.parse(current) else {
        throw PermissionHookSettings.Malformed(description: "\(settingsURL.path) 不是合法 JSON，拒绝改写")
      }
      if PermissionHookSettings.isInstalled(parsed) {
        let pristine = (try? Data(contentsOf: pristineURL)).map {
          $0.isEmpty ? PermissionHookSettings.Pristine.absent : .bytes($0)
        }
        let restored = try PermissionHookSettings.uninstalledBytes(current: current, pristine: pristine)
        if let restored {
          try replaceSettings(with: restored, previous: current)
        } else {
          try writeFile(current, to: backupURL, permissions: 0o600)
          try FileManager.default.removeItem(at: settingsURL)
        }
      }
    }
    for url in [pristineURL, scriptURL, secretURL] {
      try? FileManager.default.removeItem(at: url)
    }
  }

  /// 已安装时把脚本与 settings.json 里的本条目刷成当前版本（bridge 升级后启动时调，如脚本或
  /// timeout 变了；两边都没变不写文件，原 pristine 快照与他人的 hook 不动；没装就什么都不做）。
  public func refreshIfInstalled() throws {
    guard isInstalled() else { return }
    let currentScript = try? String(contentsOf: scriptURL, encoding: .utf8)
    if currentScript != renderedScript {
      try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
      try writeScript()
    }
    // isInstalled() 刚读过且解析成功，这里读不到 = 两次读之间被改坏了，与 install() 同样拒绝改写
    guard let current = try? Data(contentsOf: settingsURL), let parsed = HcJSON.parse(current) else {
      throw PermissionHookSettings.Malformed(description: "\(settingsURL.path) 不是合法 JSON，拒绝改写")
    }
    let merged = try PermissionHookSettings.install(into: parsed, command: command)
    guard merged != parsed else { return }
    try replaceSettings(with: PermissionHookSettings.render(merged), previous: current)
  }

  // MARK: - 内部

  private var renderedScript: String {
    PermissionHookScript.render(socketPath: socketURL.path, secretPath: secretURL.path)
  }

  private func writeScript() throws {
    try writeFile(Data(renderedScript.utf8), to: scriptURL, permissions: 0o700)
  }

  private func sibling(suffix: String) -> URL {
    settingsURL.deletingLastPathComponent().appendingPathComponent(settingsURL.lastPathComponent + suffix)
  }

  private func replaceSettings(with data: Data, previous: Data?) throws {
    if let previous {
      try writeFile(previous, to: backupURL, permissions: 0o600)
    }
    try FileManager.default.createDirectory(
      at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true
    )
    try data.write(to: settingsURL, options: .atomic)
  }

  private func writeFile(_ data: Data, to url: URL, permissions: Int) throws {
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
  }
}

/// hook 脚本（09 票）。阻塞式：bridge 的响应体原样当 hook stdout（空 = 不给 decision）。
/// - 连不上端点（套接字不在 / 没人听）→ curl 在 connect 阶段立刻失败，`exit 0` 不给
///   decision，终端照常弹框；
/// - 密钥经 `-H @文件` 传给 curl，不出现在进程参数里（`ps` 看不到）；
/// - 鉴权失败等 HTTP 错误码 → `-f` 不输出响应体，同样不给 decision；
/// - 阻塞期间 Claude 打断时只给本脚本（sh）发 SIGTERM：trap 把 curl 一起带走，
///   连接随之关闭，bridge 据此判 cancelled（curl 放后台才能让 sh 在 wait 里接信号；
///   后台进程的 stdin 默认是 /dev/null，所以负载经 fd 3 转交）。
public enum PermissionHookScript {
  public static func render(socketPath: String, secretPath: String) -> String {
    let secret = shellQuote(secretPath)
    let socket = shellQuote(socketPath)
    return """
    #!/bin/sh
    # \(PermissionHookSettings.marker)：由 HerdrChatBridge 菜单栏 app 生成，卸载请走菜单。
    # bridge 不在时立即退出、不给 decision，Claude 照常在终端弹框。
    [ -r \(secret) ] || exit 0
    exec 3<&0
    curl_pid=
    trap '[ -n "$curl_pid" ] && kill "$curl_pid" 2>/dev/null; exit 0' TERM INT HUP
    /usr/bin/curl -sf --connect-timeout 2 --max-time \(PermissionHookSettings.timeoutSeconds) \\
      --unix-socket \(socket) -H @\(secret) -H 'Content-Type: application/json' \\
      --data-binary @- 'http://localhost\(HookEndpoint.permissionRequestPath)' <&3 2>/dev/null &
    curl_pid=$!
    wait "$curl_pid"
    exit 0

    """
  }

  static func shellQuote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }
}

/// hook 密钥：安装时生成，文件内容就是 curl `-H @文件` 要的那行请求头。
/// bridge 每次请求现读（安装/重装后无需重启 bridge 就生效）。
public enum HookSecret {
  public static let header = "X-Herdr-Hook-Secret"

  @discardableResult
  public static func ensure(at url: URL) throws -> String {
    if let existing = load(from: url) { return existing }
    let secret = randomHexToken()
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("\(header): \(secret)\n".utf8).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    return secret
  }

  /// 读出密钥值；文件缺失或格式不对 → nil（端点据此拒绝一切请求）。
  public static func load(from url: URL) -> String? {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    let prefix = "\(header):"
    guard let line = text.split(separator: "\n").first, line.hasPrefix(prefix) else { return nil }
    let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    return value.isEmpty ? nil : value
  }
}
