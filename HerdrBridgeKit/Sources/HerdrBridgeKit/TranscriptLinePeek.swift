/// 只扫字节、不建对象地取出一行 JSON 顶层某个字符串键的值（如记录的 `"type"`）——
/// 给「解析前先看类型」的预筛用。真实大会话里三分之二的行是与聊天无关的记录（钩子结果、
/// 请求体、文件快照…），一行行完整解析它们是翻页的主要成本之一。
///
/// 它只许否定，不许肯定出错：任何拿不准的情况一律返回 nil，调用方照旧完整解析。拿不准包括
/// 顶层不是对象、键名含转义、值不是字符串或含转义、该键出现不止一次、结构中途断了（半行）。
/// 所以它最坏只会慢，不会让归一化结果变样。
///
/// `earlyExit`：读到的值命中就立即返回，不再扫完这一行去确认该键后面没有重复。调用方只在
/// 「这个值意味着要完整解析」时才这样用——那种行的最终结果由解析器说了算。
func topLevelStringField(
  _ key: String,
  in bytes: some Collection<UInt8>,
  earlyExit: ((String) -> Bool)? = nil
) -> String? {
  var scanner = TopLevelFieldScanner(bytes)
  guard let value = scanner.run(matching: Array(key.utf8), earlyExit: earlyExit) else { return nil }
  return String(decoding: value, as: UTF8.self)
}

/// 一次扫完顶层，取出几个字符串字段（message-model 06：当前分支只需要投影不认的行的 uuid / parentUuid）。
/// 值不是字符串（null 等）的键当没有；拿不准的行（转义、坏结构）给空表。
func topLevelStringFields(_ keys: Set<String>, in bytes: some Collection<UInt8>) -> [String: String] {
  var scanner = TopLevelFieldScanner(bytes)
  return scanner.collect(Dictionary(uniqueKeysWithValues: keys.map { (Array($0.utf8), $0) })) ?? [:]
}

/// 一行是不是归一化可能关心的记录（`type` 为 user / assistant）。拿不准按「可能相关」处理。
func mayBeChatRecord(_ bytes: some Collection<UInt8>) -> Bool {
  guard let type = topLevelStringField("type", in: bytes, earlyExit: isChatRecordType) else { return true }
  return isChatRecordType(type)
}

/// 一行是不是投影层可能关心的记录（message-model 02）：user / assistant，排队附件（`queued_command`），
/// 压缩边界（`compact_boundary` 系统行，06）。其余附件、系统行、元数据行投影层一律不出条目、也不断开成组，
/// 筛掉它们结果不变。拿不准按「可能相关」处理。
func mayBeProjectionRow(_ bytes: some Collection<UInt8>) -> Bool {
  guard let type = topLevelStringField("type", in: bytes, earlyExit: isChatRecordType) else { return true }
  if isChatRecordType(type) { return true }
  if type == "system" { return topLevelStringField("subtype", in: bytes) == "compact_boundary" }
  return type == "attachment" && contains(bytes, Array("queued_command".utf8))
}

/// 字节里有没有这一段（朴素查找；只在附件行上用）。
private func contains(_ bytes: some Collection<UInt8>, _ needle: [UInt8]) -> Bool {
  let haystack = Array(bytes)
  guard haystack.count >= needle.count else { return false }
  return (0...(haystack.count - needle.count)).contains { start in
    haystack[start..<(start + needle.count)].elementsEqual(needle)
  }
}

/// 归一化只认这两种记录（与 ``TranscriptNormalizer`` 的判断同源）。
private func isChatRecordType(_ type: String) -> Bool {
  type == "user" || type == "assistant"
}

/// 扫描器关心的 JSON 结构字节。
private enum JsonByte {
  static let quote: UInt8 = 0x22
  static let backslash: UInt8 = 0x5C
  static let colon: UInt8 = 0x3A
  static let comma: UInt8 = 0x2C
  static let openCurly: UInt8 = 0x7B
  static let closeCurly: UInt8 = 0x7D
  static let openBracket: UInt8 = 0x5B
  static let closeBracket: UInt8 = 0x5D
}

/// 顶层字段扫描器：`byte` 是待看的那个字节，`next` 是它之后的来源。
private struct TopLevelFieldScanner<Bytes: Collection<UInt8>> {
  private var next: Bytes.Iterator
  private var byte: UInt8?

  init(_ bytes: Bytes) {
    next = bytes.makeIterator()
    byte = next.next()
  }

  /// 扫完一个顶层对象，返回目标键的值字节；任何拿不准的地方返回 nil。
  mutating func run(matching key: [UInt8], earlyExit: ((String) -> Bool)?) -> [UInt8]? {
    skipSpace()
    guard byte == JsonByte.openCurly else { return nil }  // 顶层不是对象
    byte = next.next()
    var found: [UInt8]?
    while true {
      skipSpace()
      if byte == JsonByte.closeCurly { return found }  // 对象闭合：整行扫完，没出过问题
      guard byte == JsonByte.quote, let isTarget = readKey(matching: key) else { return nil }
      skipSpace()
      guard byte == JsonByte.colon else { return nil }
      byte = next.next()
      skipSpace()
      if isTarget {
        guard found == nil, byte == JsonByte.quote, let value = readStringValue() else { return nil }
        found = value
        if let earlyExit, earlyExit(String(decoding: value, as: UTF8.self)) { return value }
      } else {
        guard skipValue() else { return nil }
      }
      skipSpace()
      guard byte == JsonByte.comma else { continue }  // 不是逗号：下一轮只接受对象闭合，否则 nil
      byte = next.next()
    }
  }

  /// 扫完一个顶层对象，收集 keys 里各键的字符串值；值不是字符串的跳过。拿不准 → nil。
  mutating func collect(_ keys: [[UInt8]: String]) -> [String: String]? {
    skipSpace()
    guard byte == JsonByte.openCurly else { return nil }
    byte = next.next()
    var found: [String: String] = [:]
    while true {
      skipSpace()
      if byte == JsonByte.closeCurly { return found }
      guard byte == JsonByte.quote, let key = readRawKey() else { return nil }
      skipSpace()
      guard byte == JsonByte.colon else { return nil }
      byte = next.next()
      skipSpace()
      if let name = keys[key], byte == JsonByte.quote {
        guard let value = readStringValue() else { return nil }
        found[name] = String(decoding: value, as: UTF8.self)
      } else {
        guard skipValue() else { return nil }
      }
      skipSpace()
      guard byte == JsonByte.comma else { continue }
      byte = next.next()
    }
  }

  /// 读一个键的原始字节。键含转义或没闭合 → nil。
  private mutating func readRawKey() -> [UInt8]? {
    byte = next.next()
    var key: [UInt8] = []
    while let b = byte {
      if b == JsonByte.backslash { return nil }
      if b == JsonByte.quote {
        byte = next.next()
        return key
      }
      key.append(b)
      byte = next.next()
    }
    return nil
  }

  private mutating func skipSpace() {
    while let b = byte, b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { byte = next.next() }
  }

  /// 读一个键并与 key 逐字节比（不分配）。键含转义或没闭合 → nil。
  private mutating func readKey(matching key: [UInt8]) -> Bool? {
    byte = next.next()  // 越过开引号
    var index = 0
    var same = true
    while let b = byte {
      if b == JsonByte.backslash { return nil }
      if b == JsonByte.quote {
        byte = next.next()
        return same && index == key.count
      }
      if index >= key.count || key[index] != b { same = false }
      index += 1
      byte = next.next()
    }
    return nil
  }

  /// 读一个字符串值的原始字节。进入时 byte 是开引号。含转义或没闭合 → nil。
  private mutating func readStringValue() -> [UInt8]? {
    byte = next.next()
    var value: [UInt8] = []
    while let b = byte {
      if b == JsonByte.backslash { return nil }
      if b == JsonByte.quote {
        byte = next.next()
        return value
      }
      value.append(b)
      byte = next.next()
    }
    return nil
  }

  /// 跳过一个值（标量、字符串、数组、对象），停在它之后。容器没闭合 → false。
  private mutating func skipValue() -> Bool {
    var depth = 0
    while let b = byte {
      switch b {
      case JsonByte.quote:
        guard skipQuoted() else { return false }
        if depth == 0 { return true }
      case JsonByte.openCurly, JsonByte.openBracket:
        depth += 1
        byte = next.next()
      case JsonByte.closeCurly, JsonByte.closeBracket:
        guard depth > 0 else { return true }  // 值是空的（坏结构）：交给调用方判定
        depth -= 1
        byte = next.next()
        if depth == 0 { return true }
      default:
        if depth == 0 {  // 标量：读到分隔符或到头
          while let c = byte, c != JsonByte.comma, c != JsonByte.closeCurly, c != JsonByte.closeBracket {
            byte = next.next()
          }
          return true
        }
        byte = next.next()
      }
    }
    return depth == 0
  }

  /// 跳过一个带引号的字符串（认转义对），byte 停在闭引号之后。没闭合 → false。
  private mutating func skipQuoted() -> Bool {
    byte = next.next()
    while let b = byte {
      if b == JsonByte.backslash {
        byte = next.next()
        byte = next.next()
        continue
      }
      if b == JsonByte.quote {
        byte = next.next()
        return true
      }
      byte = next.next()
    }
    return false
  }
}
