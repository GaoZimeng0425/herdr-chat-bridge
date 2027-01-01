import Foundation

/// 终端 → Claude 会话文件的映射（移植 bridge/src/session/resolver.ts，技术方案 §4.1）：
///   foreground.pid → sessions/<pid>.json 拿 sessionId，
///   再在 projects 的每个目录下找 <sessionId>.jsonl（glob，不拼目录名）。
/// 目录名是 cwd 编码出来的且非公开约定，所以只 glob 不拼路径。
public struct ResolvedSession: Equatable, Sendable {
  public var pid: Int32
  public var sessionId: String
  /// jsonl 尚未落盘时为 nil（只显示状态不显示聊天）
  public var transcriptPath: URL?

  public init(pid: Int32, sessionId: String, transcriptPath: URL?) {
    self.pid = pid
    self.sessionId = sessionId
    self.transcriptPath = transcriptPath
  }
}

public func defaultClaudeDir() -> URL {
  FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
}

public func resolveSession(pid: Int32, claudeDir: URL? = nil) -> ResolvedSession? {
  guard let sessionId = sessionId(pid: pid, claudeDir: claudeDir) else {
    return nil  // 缺文件/坏文件：当没起来
  }
  return ResolvedSession(
    pid: pid, sessionId: sessionId,
    transcriptPath: findTranscript(claudeDir: claudeDir ?? defaultClaudeDir(), sessionId: sessionId)
  )
}

/// pid → 会话号：只读 `sessions/<pid>.json`，不去找会话文件。实时会话台把每份上报对到终端时要查它，
/// 走最便宜的这一步（找会话文件要遍历 projects 下的目录）。
public func sessionId(pid: Int32, claudeDir: URL? = nil) -> String? {
  let dir = claudeDir ?? defaultClaudeDir()
  return readSessionId(pidFile: dir.appendingPathComponent("sessions/\(pid).json"))
}

/// 反向解析（09 票 hook 负载只带 session_id）：扫 sessions/*.json，返回 sessionId
/// 相符的 pid（同一会话可能被多个进程 resume，全给调用方按终端表挑）。
/// 与 `resolveSession` 共用同一份 pid 文件解析。
public func pids(forSession sessionId: String, claudeDir: URL? = nil) -> [Int32] {
  let sessionsDir = (claudeDir ?? defaultClaudeDir()).appendingPathComponent("sessions")
  guard
    !sessionId.isEmpty,
    let names = try? FileManager.default.contentsOfDirectory(atPath: sessionsDir.path)
  else { return [] }
  return names.compactMap { name in
    guard name.hasSuffix(".json"), let pid = Int32(name.dropLast(".json".count)) else { return nil }
    let file = sessionsDir.appendingPathComponent(name)
    return readSessionId(pidFile: file) == sessionId ? pid : nil
  }.sorted()
}

/// pid → 会话所在的目录（`sessions/<pid>.json` 的 cwd）。终端登记的目录是它打开时的那个，在里面换了目录再起 Claude
/// 就对不上，以这里为准。没有文件、没写、不是绝对路径 → nil（调用方退回终端登记的目录）。
public func sessionDirectory(pid: Int32, claudeDir: URL? = nil) -> String? {
  let file = (claudeDir ?? defaultClaudeDir()).appendingPathComponent("sessions/\(pid).json")
  guard let cwd = readPidFile(file)?["cwd"] as? String, cwd.hasPrefix("/") else { return nil }
  return cwd
}

private func readSessionId(pidFile: URL) -> String? {
  guard let sessionId = readPidFile(pidFile)?["sessionId"] as? String, !sessionId.isEmpty else { return nil }
  return sessionId
}

private func readPidFile(_ file: URL) -> [String: Any]? {
  guard let data = try? Data(contentsOf: file) else { return nil }
  return (try? JSONSerialization.jsonObject(with: firstTopLevelObject(data))) as? [String: Any]
}

/// Claude 偶发原地覆写 pid 文件、新内容比旧的短 → 合法 JSON 后留残尾（实测多一个 `}`）。
/// 截出首个完整顶层对象（跳过字符串内的括号与转义）；找不到闭合就原样返回，交给严格解析判坏。
private func firstTopLevelObject(_ data: Data) -> Data {
  var depth = 0
  var inString = false
  var escaped = false
  for (offset, byte) in data.enumerated() {
    if inString {
      if escaped {
        escaped = false
      } else if byte == UInt8(ascii: "\\") {
        escaped = true
      } else if byte == UInt8(ascii: "\"") {
        inString = false
      }
      continue
    }
    switch byte {
    case UInt8(ascii: "\""): inString = true
    case UInt8(ascii: "{"): depth += 1
    case UInt8(ascii: "}"):
      depth -= 1
      if depth == 0 {
        return data.prefix(offset + 1)
      }
    default: break
    }
  }
  return data
}

private func findTranscript(claudeDir: URL, sessionId: String) -> URL? {
  let projectsDir = claudeDir.appendingPathComponent("projects")
  guard let entries = try? FileManager.default.contentsOfDirectory(atPath: projectsDir.path) else {
    return nil
  }
  for dir in entries {
    let candidate = projectsDir.appendingPathComponent(dir).appendingPathComponent("\(sessionId).jsonl")
    if FileManager.default.fileExists(atPath: candidate.path) {
      return candidate
    }
  }
  return nil
}

