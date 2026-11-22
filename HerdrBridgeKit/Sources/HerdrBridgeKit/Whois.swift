import Foundation

public struct WhoisError: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
  public init(message: String) {
    self.message = message
  }
}

/// `tailscale whois <ip>` 的解析与判定（移植 bridge/src/ws/whois.ts；技术方案 §5.1
/// 的第二层校验）。输出是人读格式，User 段的 Name 行即对端账号。
/// loopback 是本机自己，直接放行；命令失败抛错——由调用方按权限错误拒绝，绝不静默放行。
public struct WhoisVerifier: Sendable {
  /// 缺省 ["tailscale","whois"]；测试注入 fake 脚本。
  public let command: [String]
  /// 配了就要求 whois 的登录名与之完全一致（只放行自己 tailnet 账号的设备）。
  public let expectedUser: String?

  public init(command: [String] = ["tailscale", "whois"], expectedUser: String? = nil) {
    self.command = command
    self.expectedUser = expectedUser
  }

  public func verify(ip: String) async throws -> Bool {
    if isLoopbackIP(ip) { return true }
    let text = try await runProcess(command + [ip])
    guard let user = Self.parseUser(text) else { return false }  // 解析不出用户：当未知对端
    if let expected = expectedUser {
      return user == expected
    }
    return true
  }

  /// 从 whois 人读输出里取 User 段的 Name。
  public static func parseUser(_ text: String) -> String? {
    let regex = try? NSRegularExpression(pattern: #"^User:\s*\n\s+Name:\s+(\S+)"#, options: [.anchorsMatchLines])
    guard
      let regex,
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let range = Range(match.range(at: 1), in: text)
    else { return nil }
    return String(text[range])
  }
}

public func isLoopbackIP(_ ip: String) -> Bool {
  ip == "127.0.0.1" || ip == "::1" || ip == "::ffff:127.0.0.1"
}

/// 启动时校验监听地址（技术方案 §7）：非 loopback 的监听地址必须等于
/// `tailscale ip -4` 之一；对不上拒绝启动（返回 false），绝不退回监听所有网卡。
public func checkListenHost(
  _ host: String,
  ips: () async throws -> [String] = { try await tailscaleIPv4() }
) async -> Bool {
  if host == "127.0.0.1" || host == "localhost" || host == "::1" { return true }
  guard let list = try? await ips() else { return false }  // tailscale 不可用：不允许绑非 loopback
  return list.contains(host)
}

public func tailscaleIPv4(binary: String = "tailscale") async throws -> [String] {
  let text = try await runProcess([binary, "ip", "-4"])
  return text.split(whereSeparator: \.isWhitespace).map(String.init)
}

/// 跑一个短命子进程拿 stdout；非零退出抛 ``WhoisError``。
/// 09 票：terminationHandler 形（run 前挂回调）——原「先读完再 waitUntilExit」的
/// 退出通知路径在满载并行下会丢通知（sample 栈实锤 1.5h 挂死）；退出回调时进程
/// 已退、stdout 写端已关，此处读到 EOF 必然立刻返回（顺带排干，无管道缓冲互卡）。
func runProcess(_ command: [String]) async throws -> String {
  try await withCheckedThrowingContinuation { continuation in
    let process = Process()
    process.executableURL = URL(fileURLWithPath: command[0])
    process.arguments = Array(command.dropFirst())
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    process.terminationHandler = { process in
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      if process.terminationStatus == 0 {
        continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
      } else {
        continuation.resume(throwing: WhoisError(message: "\(command[0]) exit \(process.terminationStatus)"))
      }
    }
    do {
      try process.run()
    } catch {
      continuation.resume(throwing: WhoisError(message: "spawn \(command[0]): \(error)"))
    }
  }
}
