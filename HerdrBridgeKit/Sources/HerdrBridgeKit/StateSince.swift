import Foundation

/// 状态起点从会话 jsonl 推导（stateless-bridge 06：服务端不存锚，bridge 重启不归零）。
/// - working → 当前轮最后一条用户输入的时间戳
/// - 其余状态 → 最后一条记录的时间戳（blocked 有挂起审批时由调用方改取其产生时刻，10 票）
/// - 会话文件不存在 / 无带时间戳的记录 → 0（客户端不显示计时）
/// 从文件尾倒序按块读，命中即停；坏行、半行、未知格式一律跳过，永不抛错。
public func deriveStateSince(pid: Int32?, state: HcAgentState?, claudeDir: URL? = nil) -> Int64 {
  guard
    let pid,
    let path = resolveSession(pid: pid, claudeDir: claudeDir)?.transcriptPath
  else { return 0 }
  let accept: (HcJSON) -> Bool =
    state == .working ? { $0.object.flatMap(userInputText) != nil } : { _ in true }
  return lastTimestamp(path: path, accept: accept) ?? 0
}

/// 倒序扫完整行，返回首个满足 accept 且带可解析 timestamp 的记录时间（epoch ms）。
func lastTimestamp(path: URL, accept: (HcJSON) -> Bool) -> Int64? {
  guard let handle = FileHandle(forReadingAtPath: path.path) else { return nil }
  defer { try? handle.close() }
  guard var end = try? handle.seekToEnd(), end > 0 else { return nil }
  let chunkSize: UInt64 = 64 * 1024
  var carry = Data()  // 上一块开头那段不完整的行（属于更前面的块）
  while end > 0 {
    let start = end > chunkSize ? end - chunkSize : 0
    try? handle.seek(toOffset: start)
    guard let chunk = try? handle.read(upToCount: Int(end - start)) else { return nil }
    var buffer = chunk + carry
    end = start
    // 未读到文件头时，首段可能是半行：留给下一块拼接
    if start > 0, let firstNewline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
      carry = buffer[buffer.startIndex..<firstNewline]
      buffer = buffer[buffer.index(after: firstNewline)...]
    } else if start > 0 {
      carry = buffer
      continue
    } else {
      carry = Data()
    }
    for line in buffer.split(separator: UInt8(ascii: "\n")).reversed() {
      guard
        let record = HcJSON.parse(Data(line)),
        accept(record),
        let ms = record["timestamp"]?.string.flatMap(parseIsoMs)
      else { continue }
      return ms
    }
  }
  return nil
}

private func parseIsoMs(_ text: String) -> Int64? {
  let withFraction = ISO8601DateFormatter()
  withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  let plain = ISO8601DateFormatter()
  plain.formatOptions = [.withInternetDateTime]
  guard let date = withFraction.date(from: text) ?? plain.date(from: text) else { return nil }
  return Int64((date.timeIntervalSince1970 * 1000).rounded())
}
