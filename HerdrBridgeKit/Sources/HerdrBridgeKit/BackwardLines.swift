import Foundation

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
