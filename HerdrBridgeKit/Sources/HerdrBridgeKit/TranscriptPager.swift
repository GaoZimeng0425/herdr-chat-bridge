import Foundation

/// 翻历史的不透明游标（stateless-bridge 05）：sessionId + 字节偏移。
/// 偏移指向该页最旧消息**首条记录的行首**；客户端只原样带回，不解析。
struct HistoryCursor: Equatable, Sendable {
  let sessionId: String
  let offset: Int

  private static let version = "v1"

  /// base64url("v1|<sessionId>|<offset>")：不透明，防客户端拿它当消息 id 用。
  var encoded: String {
    Data("\(Self.version)|\(sessionId)|\(offset)".utf8).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  /// 解不开（含旧客户端传来的消息 id）→ nil，由调用方按「游标失效」处理。
  /// 偏移取最后一个 `|` 之后：sessionId 里即使含 `|` 也解得开。
  init?(encoded: String) {
    var b64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
    let prefix = Self.version + "|"
    guard
      let data = Data(base64Encoded: b64),
      case let text = String(decoding: data, as: UTF8.self),
      text.hasPrefix(prefix),
      case let rest = text.dropFirst(prefix.count),
      let bar = rest.lastIndex(of: "|"),
      case let sessionId = rest[..<bar], !sessionId.isEmpty,
      let offset = Int(rest[rest.index(after: bar)...]), offset > 0
    else { return nil }
    self.init(sessionId: String(sessionId), offset: offset)
  }

  init(sessionId: String, offset: Int) {
    self.sessionId = sessionId
    self.offset = offset
  }
}

/// 一页历史：messages 旧 → 新；olderOffset = 再往前一页的切点（nil = 已到文件头）。
struct TranscriptPage: Equatable, Sendable {
  var messages: [ChatMsg]
  var olderOffset: Int?
}

/// 归一化消息 + 各自首条记录的字节偏移（快照游标从这里取切点）。
struct IndexedTranscript: Equatable, Sendable {
  var messages: [ChatMsg]
  var offsets: [Int]

  static let empty = IndexedTranscript(messages: [], offsets: [])

  /// 取最新 limit 条（limit<=0 = 全量），附更早一页的切点。
  func lastPage(limit: Int) -> TranscriptPage {
    guard limit > 0, messages.count > limit else { return TranscriptPage(messages: messages, olderOffset: nil) }
    let start = messages.count - limit
    return TranscriptPage(messages: Array(messages[start...]), olderOffset: offsets[start])
  }
}

/// 游标是否仍指向这份文件的一个行首（文件被截断重写后偏移越界或落在行中 → 失效）。
func isLineStart(_ offset: Int, in path: URL) -> Bool {
  guard offset > 0, let handle = FileHandle(forReadingAtPath: path.path) else { return false }
  defer { try? handle.close() }
  guard let size = try? handle.seekToEnd(), offset <= Int(size) else { return false }
  try? handle.seek(toOffset: UInt64(offset - 1))
  return (try? handle.read(upToCount: 1)) == Data([UInt8(ascii: "\n")])
}

/// 从 end（文件末尾或游标偏移）往前按块读，攒够 limit 条完整消息或读到文件头为止。
///
/// 分组规则与 ``normalizeRecords`` 同源（``messageGroupKey``）：只有「开消息」的记录计组，
/// 只含 tool_result / isMeta 的 user 记录与非 user/assistant 记录不计（spike 01：同一
/// message.id 的记录之间只会夹这些）。看到第 limit+1 个组即停——它前面的组必然完整。
/// 跨块拼行用块列表、找到换行再拼（`chunk + buf` 遇 MB 级单行会退化成平方）。
func readPageBackward(
  path: URL, terminal: String, end: Int, limit: Int, chunkSize: Int = 64 * 1024
) -> TranscriptPage {
  // 整次翻页一个自动释放池：倒读的每一块、逐行解析产生的延迟释放对象在返回前放掉，不挂在调用线程上
  autoreleasepool {
    guard limit > 0, end > 0, let handle = FileHandle(forReadingAtPath: path.path) else {
      return TranscriptPage(messages: [], olderOffset: nil)
    }
    defer { try? handle.close() }
    var collected: [(offset: Int, line: String)] = []  // 新 → 旧
    var groups = Set<String>()
    // 收一行（行首偏移 start）；遇到第 limit+1 个组返回 false 停读（这行属于更早一页）
    let stoppedEarly = forEachLineBackward(handle, end: end, chunkSize: chunkSize) { bytes, start in
      let line = String(decoding: bytes.last == UInt8(ascii: "\r") ? bytes.dropLast() : bytes, as: UTF8.self)
      guard !line.isEmpty else { return true }
      if let key = messageGroupKey(line), !groups.contains(key) {
        if groups.count == limit { return false }
        groups.insert(key)
      }
      collected.append((start, line))
      return true
    }
    let ordered = Array(collected.reversed())
    let indexed = normalizeIndexed(ordered.map(\.line), terminal: terminal)
    return TranscriptPage(
      messages: indexed.messages,
      olderOffset: stoppedEarly ? indexed.firstLines.first.map { ordered[$0].offset } : nil
    )
  }
}

/// 从 end 往前逐行回调（新 → 旧，带行首偏移）；body 返回 false 即停，此时返回 true。
/// 跨块拼行用块列表、找到换行再拼（`chunk + buf` 遇 MB 级单行会退化成平方）。
func forEachLineBackward(
  _ handle: FileHandle, end: Int, chunkSize: Int, _ body: (Data, Int) -> Bool
) -> Bool {
  var pieces: [Data] = []  // 当前未完成行的片段，新 → 旧
  var pos = end
  func joined() -> Data {
    defer { pieces = [] }
    return pieces.reversed().reduce(into: Data()) { $0.append($1) }
  }
  while pos > 0 {
    let size = min(chunkSize, pos)
    pos -= size
    guard
      (try? handle.seek(toOffset: UInt64(pos))) != nil,
      let chunk = try? handle.read(upToCount: size), chunk.count == size
    else { return false }
    var segmentEnd = chunk.count
    for i in stride(from: chunk.count - 1, through: 0, by: -1)
    where chunk[chunk.startIndex + i] == UInt8(ascii: "\n") {
      pieces.append(chunk.subdata(in: (i + 1)..<segmentEnd))
      segmentEnd = i
      if !body(joined(), pos + i + 1) { return true }
    }
    pieces.append(chunk.subdata(in: 0..<segmentEnd))
  }
  return !pieces.isEmpty && !body(joined(), 0)
}
