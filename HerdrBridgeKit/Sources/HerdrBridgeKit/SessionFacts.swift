import Foundation

/// 会话信息（session-info 02）里只有会话文件算得出的几项，口径见 proto `SessionInfoReply`。
struct SessionFacts: Equatable, Sendable {
  var startedAtMs: Int64 = 0
  var inputTokens: Int64 = 0
  var cacheReadTokens: Int64 = 0
  var permissionMode = ""
  var skills: [String] = []
  var outputTokens: Int64 = 0
  var compactions: Int32 = 0
  var cacheExpiresAtMs: Int64 = 0
}

/// 一个会话文件读到哪儿、累计到什么程度（session-info 02 增量续读）：下次从 offset 接着读新追加的完整行。
struct SessionFactsScan: Sendable {
  fileprivate(set) var tally = SessionFactsTally()
  /// 已读完的字节数（总落在行首）
  fileprivate(set) var offset: UInt64 = 0
  var facts: SessionFacts { tally.facts }
}

/// 顺读会话文件（1MB 一块）取齐 `SessionFacts`：给了上一次的进度就从那里续读，文件比上次读到的短（被截短重写）
/// 就从头重算。每行先按字节看 type 与 timestamp，只完整解析助手行与权限模式行，压缩边界只数个数；坏行、未知类型跳过；
/// 末尾不完整的半行留到下次。读不了（文件不存在、无权限）= 进度原样（从头时即全空）。
func scanSessionFacts(path: URL, resuming previous: SessionFactsScan? = nil) -> SessionFactsScan {
  var scan = previous ?? SessionFactsScan()
  if let size = fileSize(path), size < scan.offset { scan = SessionFactsScan() }
  scan.offset = forEachLineForward(path: path, from: scan.offset) { scan.tally.visit($0) }
  return scan
}

private func fileSize(_ path: URL) -> UInt64? {
  (try? FileManager.default.attributesOfItem(atPath: path.path)[.size] as? NSNumber)?.uint64Value
}

/// 逐行累计；同一 message.id 的多行（一次回复的各个块）usage 逐字段取最大，最后再求和（同 claude-hud）。
struct SessionFactsTally: Sendable {
  private struct Usage: Sendable {
    var input: Int64 = 0
    var read: Int64 = 0
    var output: Int64 = 0
  }

  private var startedAtMs: Int64?
  private var usageById: [String: Usage] = [:]
  private var idless = Usage()
  private var compactions: Int32 = 0
  /// 最近一次写缓存用的时长档（毫秒）；0 = 还没写过
  private var cacheLifeMs: Int64 = 0
  private var cacheExpiresAtMs: Int64 = 0
  private var permissionMode = ""
  private var skills: [String] = []
  private var seenSkills: Set<String> = []

  var facts: SessionFacts {
    let byId = usageById.values
    return SessionFacts(
      startedAtMs: startedAtMs ?? 0,
      inputTokens: idless.input + byId.reduce(0) { $0 + $1.input },
      cacheReadTokens: idless.read + byId.reduce(0) { $0 + $1.read },
      permissionMode: permissionMode,
      skills: skills,
      outputTokens: idless.output + byId.reduce(0) { $0 + $1.output },
      compactions: compactions,
      cacheExpiresAtMs: cacheExpiresAtMs
    )
  }

  mutating func visit(_ line: Data) {
    if startedAtMs == nil, let ts = topLevelStringField("timestamp", in: line) {
      startedAtMs = parseIsoMs(ts)
    }
    let type = topLevelStringField("type", in: line, earlyExit: { _ in true })
    if type == "system" {
      if topLevelStringField("subtype", in: line) == "compact_boundary" { compactions += 1 }
      return
    }
    guard type == nil || type == "assistant" || type == "permission-mode" else { return }
    guard let record = HcJSON.parse(line) else { return }
    switch record["type"]?.string {
    case "permission-mode":
      if let mode = record["permissionMode"]?.string, !mode.isEmpty { permissionMode = mode }
    case "assistant":
      guard record["isSidechain"]?.bool != true, let message = record["message"] else { return }
      countUsage(message)
      trackCache(message, at: record["timestamp"]?.string)
      collectSkills(message)
    default:
      return
    }
  }

  private mutating func countUsage(_ message: HcJSON) {
    guard let usage = message["usage"] else { return }
    let read = tokenCount(usage["cache_read_input_tokens"])
    let input = tokenCount(usage["input_tokens"]) + tokenCount(usage["cache_creation_input_tokens"]) + read
    let output = tokenCount(usage["output_tokens"])
    guard let id = message["id"]?.string, !id.isEmpty else {
      idless = Usage(input: idless.input + input, read: idless.read + read, output: idless.output + output)
      return
    }
    let previous = usageById[id] ?? Usage()
    usageById[id] = Usage(
      input: max(previous.input, input), read: max(previous.read, read), output: max(previous.output, output))
  }

  /// 提示缓存的到期时刻：写缓存的回复定时长档（1 小时 / 5 分钟），之后每条读到或写了缓存的回复都把它往后续一档。
  private mutating func trackCache(_ message: HcJSON, at timestamp: String?) {
    guard let usage = message["usage"] else { return }
    let written = usage["cache_creation"]
    if tokenCount(written?["ephemeral_1h_input_tokens"]) > 0 {
      cacheLifeMs = 60 * 60 * 1000
    } else if tokenCount(written?["ephemeral_5m_input_tokens"]) > 0 {
      cacheLifeMs = 5 * 60 * 1000
    }
    let touched = tokenCount(usage["cache_read_input_tokens"]) + tokenCount(usage["cache_creation_input_tokens"]) > 0
    guard touched, cacheLifeMs > 0, let at = timestamp.flatMap(parseIsoMs) else { return }
    cacheExpiresAtMs = at + cacheLifeMs
  }

  private mutating func collectSkills(_ message: HcJSON) {
    guard let blocks = message["content"]?.array else { return }
    for block in blocks where block["type"]?.string == "tool_use" && block["name"]?.string == "Skill" {
      guard let skill = block["input"]?["skill"]?.string, !skill.isEmpty, !seenSkills.contains(skill) else { continue }
      seenSkills.insert(skill)
      skills.append(skill)
    }
  }
}

private func tokenCount(_ value: HcJSON?) -> Int64 {
  guard let number = value?.int64, number > 0 else { return 0 }
  return number
}

/// 从 offset 起顺读完整行（1MB 一块；块尾的半行留给下一块拼接），逐行交给 visit；返回读完的最后一个
/// 完整行之后的偏移（文件末尾没有换行的半行不算，留给下次）。读失败即停，返回已读到的位置。
private func forEachLineForward(path: URL, from start: UInt64, _ visit: (Data) -> Void) -> UInt64 {
  guard let handle = FileHandle(forReadingAtPath: path.path) else { return start }
  defer { try? handle.close() }
  guard (try? handle.seek(toOffset: start)) != nil else { return start }
  var consumed = start
  var carry = Data()
  while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
    var buffer = carry + chunk
    guard let lastNewline = buffer.lastIndex(of: UInt8(ascii: "\n")) else {
      carry = buffer
      continue
    }
    carry = Data(buffer[buffer.index(after: lastNewline)...])
    buffer = buffer[buffer.startIndex..<lastNewline]
    consumed += UInt64(buffer.count + 1)
    for line in buffer.split(separator: UInt8(ascii: "\n")) { visit(Data(line)) }
  }
  return consumed
}
