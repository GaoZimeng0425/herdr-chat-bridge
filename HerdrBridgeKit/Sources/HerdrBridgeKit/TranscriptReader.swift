import Foundation

/// 每次读取的块大小：大会话逐块过，读的过程中内存里只留当前块和最后的半行。
private let chunkSize = 1 << 20

/// 会话文件打不开，或者读到一半读不下去。半截会话不能当完整快照用，所以抛错而不是默默返回。
struct TranscriptReadError: Error, CustomStringConvertible {
  let path: String
  let reason: String

  var description: String { "会话文件读取失败: \(path)（\(reason)）" }
}

/// 整读后的归一化消息（`herdr-chat-dump --chat` 用；bridge 内部用带偏移的 ``readWholeTranscript``）。
public func readWholeTranscriptMessages(path: String, terminal: String) throws -> [ChatMsg] {
  try readWholeTranscript(path: path, terminal: terminal).messages
}

/// 一次性读完整份会话文件并归一化（技术方案 §4.3）。算完即弃：结果里只有归一化后的消息和每条
/// 消息首行记录的字节偏移（快照按 limit 截断时取更早一页的切点），不持有文件句柄，
/// 也没有留着等下次用的状态。
///
/// 按 1MB 分块读，跨块的半行拼起来再解析；文件末尾没有换行的半行（Claude 正在写）这一遍不算。
/// 文件打不开、或者读到一半读不下去，抛 ``TranscriptReadError``（会话还没落盘的情况到不了这里：
/// 那时连路径都没有）。
/// 归一化走 ``TranscriptNormalizer``（与倒读分页同一份合并逻辑）；无关类型的行在解析前就被筛掉。
func readWholeTranscript(path: String, terminal: String) throws -> IndexedTranscript {
  var normalizer = TranscriptNormalizer(terminal: terminal)
  try forEachTranscriptLine(path: path) { bytes, offset in normalizer.feed(bytes, mark: offset) }
  return IndexedTranscript(messages: normalizer.messages, offsets: normalizer.marks)
}

/// 一次性读完整份会话文件，逐行喂投影层（message-model 02），交出整串。与 `readWholeTranscript` 同一份逐行读取；
/// 投影层不关心的行（元数据、除排队附件外的附件…）在解析前就筛掉——只是省事，筛不筛结果一样。
func readProjection(path: String) throws -> [ProjectedEntry] {
  try readProjectionState(path: path).entries
}

/// 同 `readProjection`，交出投影值本身：打开会话后它跟着流留在内存，实时一侧（message-model 03）接着 apply。
///
/// 只取当前分支（message-model 06，`TranscriptBranch`）：边读边按文件先后喂投影，同时记下每一行在树上的位置
/// （投影不认的行只扫顶层的 uuid / parentUuid，不整行解析）。读完若喂过的行全在当前分支上（绝大多数会话：没改写过），
/// 结果就是它；有行落在被放弃的分支上，再读一遍、只喂当前分支上的行。
func readProjectionState(path: String) throws -> TranscriptProjection {
  try readProjectionRead(path: path).projection
}

/// 读出的整份投影，连同读到的位置（文件里最后一个完整行之后的字节偏移；压缩后补读尾部从这里起，06）。
struct ProjectionRead: Sendable {
  var projection: TranscriptProjection
  var endOffset: Int
  /// 带图片的行在文件里的位置（uuid → 字节偏移；message-model 08 按引用取图用）
  var imageRows: [String: Int] = [:]
}

func readProjectionRead(path: String) throws -> ProjectionRead {
  var projection = TranscriptProjection()
  var branch = TranscriptBranch()
  var fed: [String] = []
  var imageRows: [String: Int] = [:]
  let end = try forEachTranscriptLine(path: path) { bytes, offset in
    autoreleasepool {
      guard mayBeProjectionRow(bytes) else {
        let fields = topLevelStringFields(["uuid", "parentUuid"], in: bytes)
        if let uuid = fields["uuid"] { branch.record(uuid: uuid, parent: fields["parentUuid"], logicalParent: nil) }
        return
      }
      guard let row = HcJSON.parse(Data(bytes))?.object else { return }
      branch.record(row)
      if row["isSidechain"]?.bool != true, let uuid = row["uuid"]?.string { fed.append(uuid) }
      if ImageRefValue.rowHasImages(row), let uuid = row["uuid"]?.string { imageRows[uuid] = offset }
      projection.apply(row)
    }
  }
  guard let kept = branch.currentBranch(), !fed.allSatisfy(kept.contains) else {
    return ProjectionRead(projection: projection, endOffset: end, imageRows: imageRows)
  }
  var current = TranscriptProjection()
  try forEachTranscriptLine(path: path) { bytes, _ in
    autoreleasepool {
      guard mayBeProjectionRow(bytes), let row = HcJSON.parse(Data(bytes))?.object,
        let uuid = row["uuid"]?.string, kept.contains(uuid)
      else { return }
      current.apply(row)
    }
  }
  return ProjectionRead(projection: current, endOffset: end, imageRows: imageRows)
}

/// 读文件里从 `offset` 起的那一行（到换行或文件末尾为止，不含换行）；偏移越界 → nil。
func readTranscriptLine(path: String, at offset: Int) throws -> Data? {
  guard let handle = FileHandle(forReadingAtPath: path) else {
    throw TranscriptReadError(path: path, reason: "打不开（没有读权限，或者刚被删掉）")
  }
  defer { try? handle.close() }
  do {
    try handle.seek(toOffset: UInt64(offset))
    var line = Data()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
      if let newline = chunk.firstIndex(of: UInt8(ascii: "\n")) {
        line.append(chunk[chunk.startIndex..<newline])
        return line
      }
      line.append(chunk)
    }
    return line.isEmpty ? nil : line
  } catch {
    throw TranscriptReadError(path: path, reason: String(describing: error))
  }
}

/// 手动压缩后补读会话文件尾部（message-model 06）：从上次读到的位置往后读，读到要等的那一行（`/compact`
/// 命令行，排在边界与摘要之后）为止，交出这一段里投影可能关心的行（按文件先后）。文件可能晚写：没读到就按 `waits`
/// 一次次等了再读（只在压缩那一刻、有限几次，不是定时轮询），全等完还没有 → nil。
public actor CompactionTailReader {
  /// 默认的等法：立即读一次，之后间隔翻倍，合计约 10 秒（Claude 写盘比 Mods 上报晚 0.1–8.7 秒，mods-live-channel 实测）。
  public static let defaultWaits: [Duration] = [0, 50, 100, 200, 400, 800, 1600, 3200, 3200].map { .milliseconds($0) }

  private let path: String
  private var offset: Int
  private let waits: [Duration]

  init(path: String, offset: Int, waits: [Duration] = CompactionTailReader.defaultWaits) {
    self.path = path
    self.offset = offset
    self.waits = waits
  }

  func rows(through uuid: String) async -> [[String: HcJSON]]? {
    for wait in waits {
      if wait > .zero { try? await Task.sleep(for: wait) }
      if let found = try? readThrough(uuid) { return found }
    }
    return nil
  }

  /// 读一遍：读到了就把位置挪到那一行之后、交出这一段；没读到位置不动。
  private func readThrough(_ uuid: String) throws -> [[String: HcJSON]]? {
    var rows: [[String: HcJSON]] = []
    var hit: Int?
    try forEachTranscriptLine(path: path, from: offset) { bytes, lineOffset in
      guard hit == nil else { return }
      autoreleasepool {
        guard mayBeProjectionRow(bytes), let row = HcJSON.parse(Data(bytes))?.object else { return }
        rows.append(row)
        if row["uuid"]?.string == uuid { hit = lineOffset + bytes.count + 1 }
      }
    }
    guard let hit else { return nil }
    offset = hit
    return rows
  }
}

/// 按 1MB 分块逐行读完整份文件：每个完整行（去掉行尾 \r）连同它在文件里的字节偏移交给 `body`；跨块的半行拼起来，
/// 文件末尾没有换行的半行（Claude 正在写）不算。打不开、读到一半读不下去 → `TranscriptReadError`。
/// 返回读到的位置：最后一个换行之后的字节偏移（末尾没写完的半行不算）。
@discardableResult
func forEachTranscriptLine(path: String, from start: Int = 0, _ body: (Data, Int) -> Void) throws -> Int {
  // 整次读取一个池：文件句柄、最后那截半行这些自动释放对象在返回前排空，不挂在调用线程上。
  // 里面每一块再各自一池——read 返回的 Data 就是自动释放对象，不等函数返回就放掉
  // （200MB 的会话读完，这些块全堆到最后是归一化结果的 40 倍）
  return try autoreleasepool {
    guard let handle = FileHandle(forReadingAtPath: path) else {
      throw TranscriptReadError(path: path, reason: "打不开（没有读权限，或者刚被删掉）")
    }
    defer { try? handle.close() }
    var partial = Data()  // 上一块末尾的不完整行
    var position = start  // 下一块 whole 在文件里的起点
    if start > 0 {
      do { try handle.seek(toOffset: UInt64(start)) } catch {
        throw TranscriptReadError(path: path, reason: String(describing: error))
      }
    }
    while true {
      // nil = 读到头了；读失败从 do 里抛出去
      let next: (rest: Data, consumed: Int)?
      do {
        next = try autoreleasepool {
          guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { return nil }
          // whole = 上一块末尾的不完整行（partial）+ 这一块；最后一个换行之后的内容留到下一块拼
          let whole = partial + chunk
          guard let nlIndex = whole.lastIndex(of: UInt8(ascii: "\n")) else { return (whole, 0) }
          for lineBytes in whole[..<nlIndex].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
            var bytes = lineBytes
            if bytes.last == UInt8(ascii: "\r") { bytes = bytes.dropLast() }
            // Data 切片的下标不一定从 0 起：按相对这一块起点的偏移算
            body(bytes, position + (lineBytes.startIndex - whole.startIndex))
          }
          // 半行物化成独立存储，不再钉住这一块
          return (Data(whole[whole.index(after: nlIndex)...]), whole.index(after: nlIndex) - whole.startIndex)
        }
      } catch {
        throw TranscriptReadError(path: path, reason: String(describing: error))
      }
      guard let next else { return position }
      partial = next.rest
      position += next.consumed
    }
  }
}
