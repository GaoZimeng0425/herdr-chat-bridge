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
func readProjectionState(path: String) throws -> TranscriptProjection {
  var projection = TranscriptProjection()
  try forEachTranscriptLine(path: path) { bytes, _ in
    autoreleasepool {
      guard mayBeProjectionRow(bytes), let row = HcJSON.parse(Data(bytes))?.object else { return }
      projection.apply(row)
    }
  }
  return projection
}

/// 按 1MB 分块逐行读完整份文件：每个完整行（去掉行尾 \r）连同它在文件里的字节偏移交给 `body`；跨块的半行拼起来，
/// 文件末尾没有换行的半行（Claude 正在写）不算。打不开、读到一半读不下去 → `TranscriptReadError`。
private func forEachTranscriptLine(path: String, _ body: (Data, Int) -> Void) throws {
  // 整次读取一个池：文件句柄、最后那截半行这些自动释放对象在返回前排空，不挂在调用线程上。
  // 里面每一块再各自一池——read 返回的 Data 就是自动释放对象，不等函数返回就放掉
  // （200MB 的会话读完，这些块全堆到最后是归一化结果的 40 倍）
  try autoreleasepool {
    guard let handle = FileHandle(forReadingAtPath: path) else {
      throw TranscriptReadError(path: path, reason: "打不开（没有读权限，或者刚被删掉）")
    }
    defer { try? handle.close() }
    var partial = Data()  // 上一块末尾的不完整行
    var position = 0  // 下一块 whole 在文件里的起点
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
      guard let next else { return }
      partial = next.rest
      position += next.consumed
    }
  }
}
