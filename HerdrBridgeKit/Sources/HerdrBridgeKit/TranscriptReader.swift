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
/// 归一化始终对全量行重跑（normalizeRecords 是唯一合并逻辑），
/// 再按消息 id 与上次快照 diff 出 appended / updated。
/// 纯同步逻辑、非线程安全：每份实例只归一条 Open 流的私有游标（TranscriptFollower）或一次当场查询所有。
public final class TranscriptReader {

  public let filePath: String
  public let terminal: String

  private var lines: [String] = []
  private var lineOffsets: [Int] = []  // 每行行首的字节偏移（快照游标的切点）
  private var partial = Data()
  private var offset: Int = 0
  private var snapshot: [String: ChatMsg] = [:]  // message id → 上次形态
  private var messages: [ChatMsg] = []
  private var messageOffsets: [Int] = []

  public init(filePath: String, terminal: String) {
    self.filePath = filePath
    self.terminal = terminal
  }

  /// 首次打开：全量读，返回归一化消息。
  public func readAll() -> [ChatMsg] {
    rewind()
    consume(full: true)
    return messages
  }

  /// 最近一次归一化的全量消息（reset 事件携带新快照用）。
  public var currentMessages: [ChatMsg] {
    messages
  }

  /// 全量消息 + 各自首条记录的字节偏移（快照按 limit 截断时取更早一页的切点）。
  var currentTranscript: IndexedTranscript {
    IndexedTranscript(messages: messages, offsets: messageOffsets)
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
      consume(full: true)
      return TranscriptDelta(appended: messages, updated: [], reset: true)
    }
    consume(full: false)
    return diff()
  }

  // MARK: - 内部

  private func rewind() {
    lines = []
    lineOffsets = []
    partial = Data()
    offset = 0
    snapshot = [:]
    messages = []
    messageOffsets = []
  }

  private func statSize() throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: filePath)
    return (attributes[.size] as? NSNumber)?.intValue ?? 0
  }

  /// 从 offset 读到 EOF，补进行缓冲；normalize 重跑并 diff。
  private func consume(full: Bool) {
    if let handle = FileHandle(forReadingAtPath: filePath) {
      defer { try? handle.close() }
      do {
        try handle.seek(toOffset: UInt64(offset))
        if let chunk = try handle.readToEnd() {
          let wholeStart = offset - partial.count
          offset += chunk.count
          let whole = Array(partial + chunk)
          // 半行缓存：最后一个换行之后的内容等写完
          if let nlIndex = whole.lastIndex(of: UInt8(ascii: "\n")) {
            for lineBytes in whole[0...nlIndex].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true) {
              let lineStart = wholeStart + lineBytes.startIndex
              var bytes = lineBytes
              if bytes.last == UInt8(ascii: "\r") { bytes = bytes.dropLast() }
              let line = String(decoding: bytes, as: UTF8.self)
              if !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(line)
                lineOffsets.append(lineStart)
              }
            }
            partial = Data(whole[(nlIndex + 1)...])
          } else {
            partial = Data(whole)
          }
        }
      } catch {
        // 读失败：保持现状下次再试
      }
    }
    let indexed = normalizeIndexed(lines, terminal: terminal)
    messages = indexed.messages
    messageOffsets = indexed.firstLines.map { lineOffsets[$0] }
    if full {
      snapshot = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }
  }

  private func diff() -> TranscriptDelta {
    var appended: [ChatMsg] = []
    var updated: [ChatMsg] = []
    for m in messages {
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
