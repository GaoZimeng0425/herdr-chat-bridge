import Foundation

/// 权限请求 ↔ transcript 里的 tool_use 关联（stateless-bridge 10，01 spike 的关联规则）。
/// 易碎逻辑：jsonl 格式无公开约定，坏行、未知形状一律跳过，永不抛错。

/// 关联只倒读 transcript 末尾这么多字节（该 tool_use 刚落盘，不会埋得很深）。
let correlationScanBytes = 8 * 1024 * 1024
let correlationChunkBytes = 64 * 1024

/// 倒读 transcript，找最后一个还没有 tool_result、name 与 input 都和负载一致、且不在 excluding
/// （已被别的挂起认领）里的 tool_use。返回它的 id 与所在行的行首偏移（之后从这里往后盯
/// 它的 tool_result）。读不到就当关联不上。
func findPendingToolUse(
  path: URL, name: String, input: HcJSON, excluding: Set<String> = [],
  maxBytes: Int = correlationScanBytes, chunkSize: Int = correlationChunkBytes
) -> (id: String, offset: Int)? {
  guard
    let handle = FileHandle(forReadingAtPath: path.path),
    let size = try? handle.seekToEnd()
  else { return nil }
  defer { try? handle.close() }
  let end = Int(size)
  var answered = Set<String>()  // 比当前行更新的 tool_result
  var found: (id: String, offset: Int)?
  _ = forEachLineBackward(handle, end: end, chunkSize: chunkSize) { bytes, start in
    guard found == nil, end - start <= maxBytes else { return false }
    guard let record = HcJSON.parse(bytes), case .array(let blocks)? = record["message"]?["content"] else {
      return true
    }
    for block in blocks.reversed() {
      switch block["type"]?.string {
      case "tool_result":
        if let id = block["tool_use_id"]?.string { answered.insert(id) }
      case "tool_use":
        if let id = block["id"]?.string, !answered.contains(id), !excluding.contains(id),
          block["name"]?.string == name, block["input"] == input
        {
          found = (id, start)
          return false
        }
      default:
        continue
      }
    }
    return true
  }
  return found
}

/// 从某个行首偏移往后增量读，看某个 tool_use 的 tool_result 是否已落盘。
/// 只吃完整行（半行留到下次），文件被截断重写后不再报告。
struct ToolResultScanner {
  let path: URL
  private(set) var offset: Int
  let toolUseId: String

  init(path: URL, offset: Int, toolUseId: String) {
    self.path = path
    self.offset = offset
    self.toolUseId = toolUseId
  }

  mutating func sawResult() -> Bool {
    guard let handle = FileHandle(forReadingAtPath: path.path) else { return false }
    defer { try? handle.close() }
    guard
      let size = try? handle.seekToEnd(), Int(size) > offset,
      (try? handle.seek(toOffset: UInt64(offset))) != nil,
      let data = try? handle.readToEnd(),
      let lastNewline = data.lastIndex(of: UInt8(ascii: "\n"))
    else { return false }
    let complete = data[data.startIndex...lastNewline]
    offset += complete.count
    let needle = Data(toolUseId.utf8)
    for line in complete.split(separator: UInt8(ascii: "\n")) where line.range(of: needle) != nil {
      guard case .array(let blocks)? = HcJSON.parse(Data(line))?["message"]?["content"] else { continue }
      if blocks.contains(where: { $0["type"]?.string == "tool_result" && $0["tool_use_id"]?.string == toolUseId }) {
        return true
      }
    }
    return false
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
