import Foundation

public struct TranscriptDelta: Equatable, Sendable {
  public var appended: [ChatMsg]
  public var updated: [ChatMsg]
  /// 文件被截断/重写：调用方应先推 chat.reset 再用 appended 重建
  public var reset: Bool

  public init(appended: [ChatMsg], updated: [ChatMsg], reset: Bool) {
    self.appended = appended
    self.updated = updated
    self.reset = reset
  }
}

/// 一个 Claude 会话 jsonl 的增量读取器（移植 bridge/src/transcript/reader.ts，
/// 技术方案 §4.3）。记字节偏移，只读新增；半行缓存等写完；文件变小视为重写从头读。
/// 归一化只喂新出现的完整记录（``TranscriptNormalizer`` 是唯一合并逻辑，与首读共用），
/// 再按消息 id 与上次快照 diff 出 appended / updated；没有新记录进来时什么都不做。
/// 纯同步逻辑、非线程安全：每份实例只归一条 Open 流的私有游标（TranscriptFollower）或一次当场查询所有。
public final class TranscriptReader {

  public let filePath: String
  public let terminal: String

  private var normalizer: TranscriptNormalizer
  private var partial = Data()
  private var offset: Int = 0
  private var snapshot: [String: ChatMsg] = [:]  // message id → 上次形态

  public init(filePath: String, terminal: String) {
    self.filePath = filePath
    self.terminal = terminal
    self.normalizer = TranscriptNormalizer(terminal: terminal)
  }

  /// 首次打开：全量读，返回归一化消息。
  public func readAll() -> [ChatMsg] {
    rewind()
    _ = consume()
    rememberSnapshot()
    return normalizer.messages
  }

  /// 最近一次归一化的全量消息（reset 事件携带新快照用）。
  public var currentMessages: [ChatMsg] {
    normalizer.messages
  }

  /// 全量消息 + 各自首条记录的字节偏移（快照按 limit 截断时取更早一页的切点）。
  var currentTranscript: IndexedTranscript {
    IndexedTranscript(messages: normalizer.messages, offsets: normalizer.marks)
  }

  /// 增量：读取新增字节，返回新增/变化的消息。
  public func poll() -> TranscriptDelta {
    let size: Int
    do {
      size = try statSize()
    } catch {
      return TranscriptDelta(appended: [], updated: [], reset: false)  // 文件暂不可读：下次再说
    }
    if size < offset {
      // 截断 = 会话重写：从头读，让调用方推 chat.reset
      rewind()
      _ = consume()
      rememberSnapshot()
      return TranscriptDelta(appended: normalizer.messages, updated: [], reset: true)
    }
    guard consume() else {
      // 没有新的完整记录进来：上次的归一化结果与快照都还有效
      return TranscriptDelta(appended: [], updated: [], reset: false)
    }
    return diff()
  }

  // MARK: - 内部

  private func rewind() {
    normalizer = TranscriptNormalizer(terminal: terminal)
    partial = Data()
    offset = 0
    snapshot = [:]
  }

  private func rememberSnapshot() {
    snapshot = Dictionary(normalizer.messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
  }

  private func statSize() throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: filePath)
    return (attributes[.size] as? NSNumber)?.intValue ?? 0
  }

  /// 每次读取的块大小：大会话逐块过，首读后内存里不留整份文件（203MB 的会话只剩最后的半行）。
  private static let chunkSize = 1 << 20

  /// 读一块：从当前文件位置读至多 chunkSize 字节；到头返回 nil，读不了抛错。
  typealias ChunkReader = (_ chunkSize: Int) throws -> Data?

  /// 从 offset 读到 EOF，补进行缓冲，把新出现的完整记录逐块喂给归一化。
  /// 返回有没有喂进归一化关心的记录（无关类型的行在解析前就被筛掉，见 ``TranscriptNormalizer/feed(_:mark:)``）。
  private func consume() -> Bool {
    // 句柄的创建与关闭也放进池里：首读不给调用线程留下任何延迟释放对象
    autoreleasepool { () -> Bool in
      guard let handle = FileHandle(forReadingAtPath: filePath) else { return false }
      defer { try? handle.close() }
      guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return false }
      return consume { try handle.read(upToCount: $0) }
    }
  }

  /// 逐块读取的核心：`read` 抛错即停，偏移与半行都停在最后一个成功的块之后，下次从这里接着读。
  func consume(from read: ChunkReader) -> Bool {
    var fed = false
    // carry = 上一块末尾的不完整行 + 这一块；最后一个换行之后的内容留到下一块拼
    var carry = partial
    var eof = false
    while !eof {
      // 一块一池，读取本身也在池内——read 返回的 Data 就是自动释放对象。否则 200MB 的会话
      // 读完，这些块全挂在调用线程上直到它让出（实测 212MB，是归一化结果的 40 倍）
      let next = try? autoreleasepool { () -> (carry: Data, read: Int, eof: Bool) in
        guard let chunk = try read(Self.chunkSize), !chunk.isEmpty else { return (carry, 0, true) }
        let carryStart = offset - carry.count
        let whole = carry + chunk
        guard let nlIndex = whole.lastIndex(of: UInt8(ascii: "\n")) else { return (whole, chunk.count, false) }
        for lineBytes in whole[..<nlIndex].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
          var bytes = lineBytes
          if bytes.last == UInt8(ascii: "\r") { bytes = bytes.dropLast() }
          // Data 切片的下标不一定从 0 起：按相对这一块起点的偏移算
          let mark = carryStart + (lineBytes.startIndex - whole.startIndex)
          if normalizer.feed(bytes, mark: mark) { fed = true }
        }
        // 半行物化成独立存储，不再钉住这一块
        return (Data(whole[whole.index(after: nlIndex)...]), chunk.count, false)
      }
      guard let next else {
        break  // 这一块没读成：下次从这里接着读
      }
      // 这一块读成功了才一起提交它的偏移与半行
      offset += next.read
      carry = next.carry
      partial = carry
      eof = next.eof
    }
    return fed
  }

  private func diff() -> TranscriptDelta {
    var appended: [ChatMsg] = []
    var updated: [ChatMsg] = []
    for m in normalizer.messages {
      if let prev = snapshot[m.id] {
        if prev != m {
          updated.append(m)
        }
      } else {
        appended.append(m)
      }
      snapshot[m.id] = m
    }
    return TranscriptDelta(appended: appended, updated: updated, reset: false)
  }
}
