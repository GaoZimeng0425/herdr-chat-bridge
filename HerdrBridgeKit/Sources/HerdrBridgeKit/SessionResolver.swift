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
  let dir = claudeDir ?? defaultClaudeDir()
  let pidFile = dir.appendingPathComponent("sessions/\(pid).json")
  guard let data = try? Data(contentsOf: pidFile) else { return nil }
  guard
    let json = (try? JSONSerialization.jsonObject(with: firstTopLevelObject(data))) as? [String: Any],
    let sessionId = json["sessionId"] as? String,
    !sessionId.isEmpty
  else {
    return nil  // 坏文件：当没起来
  }
  return ResolvedSession(pid: pid, sessionId: sessionId, transcriptPath: findTranscript(claudeDir: dir, sessionId: sessionId))
}

/// jsonl 末行 timestamp（epoch ms）——HcAgentSource 冷启首见 working 的兜底锚
/// （01 票「已工作」计时：bridge 重启后 turn 早已开始，本地时钟会低估）。
/// 尾部 64KB 倒序找最后一条**完整**记录（claude 正在写的半行跳过）；全程不抛错。
public func lastRecordTs(pid: Int32, claudeDir: URL? = nil) -> Int64? {
  guard
    let path = resolveSession(pid: pid, claudeDir: claudeDir)?.transcriptPath,
    let handle = FileHandle(forReadingAtPath: path.path)
  else { return nil }
  defer { try? handle.close() }
  let size = (try? handle.seekToEnd()) ?? 0
  guard size > 0 else { return nil }
  let chunk = min(size, 64 * 1024)
  try? handle.seek(toOffset: size - chunk)
  guard let data = try? handle.read(upToCount: Int(chunk)) else { return nil }
  var lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
  if size > chunk, !lines.isEmpty {
    lines.removeFirst()  // 首行可能是被截断的半行
  }
  // formatter 循环外建一次（每行新建纯属浪费；线程安全按调用点局部处理）
  let isoFrac = ISO8601DateFormatter()
  isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  let iso = ISO8601DateFormatter()
  iso.formatOptions = [.withInternetDateTime]
  for line in lines.reversed() {
    guard
      let r = HcJSON.parse(Data(line.utf8))?.object,
      let ts = r["timestamp"]?.string,
      let date = isoFrac.date(from: ts) ?? iso.date(from: ts)
    else { continue }
    return Int64(date.timeIntervalSince1970 * 1000)
  }
  return nil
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

/// watchSession 的停止句柄。
public final class SessionWatcher: @unchecked Sendable {
  let task: Task<Void, Never>
  init(task: Task<Void, Never>) {
    self.task = task
  }

  public func stop() {
    task.cancel()
  }
}

/// 监听终端的会话位置变化：sessionId 变（/clear、/resume）或 pid 变（Claude 重启），
/// 调用方推 reset。位置由 locate 现查（终端 → foreground.pid → sessions/<pid>.json）。
/// 初次注册立即回调一次当前值；pid 文件消失时回调 nil。按 interval 轮询 + key 去重
/// （间隔即防抖）。
public func watchSession(
  interval: Duration = .milliseconds(500),
  locate: @escaping @Sendable () async -> ResolvedSession?,
  onChange: @escaping @Sendable (ResolvedSession?) async -> Void
) -> SessionWatcher {
  let pollInterval = max(interval, .milliseconds(200))
  let task = Task {
    var lastKey = "\u{0}init"
    while !Task.isCancelled {
      let resolved = await locate()
      let key = resolved.map { "\($0.pid):\($0.sessionId):\($0.transcriptPath?.path ?? "-")" } ?? "null"
      if key != lastKey {
        lastKey = key
        await onChange(resolved)
      }
      try? await Task.sleep(for: pollInterval)
    }
  }
  return SessionWatcher(task: task)
}
