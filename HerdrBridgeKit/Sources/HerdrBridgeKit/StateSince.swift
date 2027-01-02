import Foundation

/// 会话文件末尾要取的几件事：同一次倒序扫描取齐，不新增读盘、不加定时器。
public struct TranscriptTail: Equatable, Sendable {
  /// 当前状态的起点（epoch 毫秒）；取不到为 0（客户端不显示计时）。
  public var stateSince: Int64
  /// 最近一条 assistant 消息的模型短名（去掉 claude- 前缀）；取不到为空串。
  public var model: String
  /// 最近一条带 effort 字段的记录值（如 "low" / "medium" / "high"）；取不到为空串。
  public var effort: String
  /// 最近一条真实 assistant 消息 usage 的 input + cache_creation + cache_read；取不到为 0。
  public var contextUsedTokens: Int64
  /// 按模型短名查表得出的上下文窗口；查不到为 0。
  public var contextWindowTokens: Int64
  /// `model` / `effort` 取自哪一刻的记录（epoch 毫秒），与 Mods 报的当前值比新旧用；取不到为 0。
  public var modelAt: Int64 = 0
  public var effortAt: Int64 = 0
  /// Mods 最近一次看到当前模型的 effort 的时刻；没报过为 0。
  public var effortReportedAt: Int64 = 0

  public init(
    stateSince: Int64 = 0,
    model: String = "",
    effort: String = "",
    contextUsedTokens: Int64 = 0,
    contextWindowTokens: Int64 = 0
  ) {
    self.stateSince = stateSince
    self.model = model
    self.effort = effort
    self.contextUsedTokens = contextUsedTokens
    self.contextWindowTokens = contextWindowTokens
  }
}

/// 状态起点 + 模型名 + effort + 上下文用量，一次倒序扫描取齐：从文件尾按块倒读，几样都命中即停；
/// 坏行、半行、未知格式一律跳过，永不抛错。
///
/// 状态起点（stateless-bridge 06：服务端不存锚，bridge 重启不归零）：
/// - working → 当前轮起点的时间戳：最后一条用户输入，或最后一条队友 / 别的会话发来的消息（它同样让 agent 开始干活）
/// - 其余状态 → 最后一条记录的时间戳（blocked 有挂起审批时由调用方改取其产生时刻，10 票）
/// - 会话文件不存在 / 无带时间戳的记录 → 0（客户端不显示计时）
///
/// 模型名、effort、上下文用量都搭状态起点那次读盘的便车，受 ``modelLookback`` / ``modelLookbackReplies`` 两道回看上限
/// 约束（超过任一道仍未命中即收手留空/0，绝不为它们读穿几百 MB 的大文件）；状态起点的扫描不受上限约束。
public func deriveTranscriptTail(
  pid: Int32?, state: HcAgentState?, claudeDir: URL? = nil
) -> TranscriptTail {
  guard
    let pid,
    let path = resolveSession(pid: pid, claudeDir: claudeDir)?.transcriptPath
  else { return TranscriptTail() }
  let accept: (HcJSON) -> Bool =
    state == .working ? { $0.object.map(startsTurn) == true } : { _ in true }
  var stateSince: Int64?
  var model: String?
  var effort: String?
  var contextUsed: Int64?
  var modelAt: Int64 = 0
  var effortAt: Int64 = 0
  var replies = 0
  scanBack(path: path) { record, scanned in
    if scanned <= modelLookback, replies < modelLookbackReplies {
      if let obj = record.object {
        if obj["type"]?.string == "assistant", obj["isSidechain"]?.bool != true { replies += 1 }
        if model == nil, let found = assistantModel(obj) {
          model = found
          modelAt = recordTime(record)
        }
        if effort == nil, let found = recordEffort(obj) {
          effort = found
          effortAt = recordTime(record)
        }
        if contextUsed == nil { contextUsed = assistantContextUsed(obj) }
      }
    } else {
      if model == nil { model = "" }
      if effort == nil { effort = "" }
      if contextUsed == nil { contextUsed = 0 }
    }
    if stateSince == nil, accept(record), let ms = record["timestamp"]?.string.flatMap(parseIsoMs) {
      stateSince = ms
    }
    return stateSince != nil && model != nil && effort != nil && contextUsed != nil
  }
  let resolvedModel = model ?? ""
  let resolvedUsed = contextUsed ?? 0
  // 取不到用量（没有真实 usage 或为 0）时窗口一并置 0，避免客户端画出全空进度条
  let resolvedWindow = resolvedUsed > 0 ? contextWindowTokens(forModel: resolvedModel) : 0
  var tail = TranscriptTail(
    stateSince: stateSince ?? 0,
    model: resolvedModel,
    effort: effort ?? "",
    contextUsedTokens: resolvedUsed,
    contextWindowTokens: resolvedWindow
  )
  tail.modelAt = modelAt
  tail.effortAt = effortAt
  return tail
}

private func recordTime(_ record: HcJSON) -> Int64 {
  record["timestamp"]?.string.flatMap(parseIsoMs) ?? 0
}

/// 这一行开启新的一轮（手机上的耗时签同一口径：`DisplayBlock.startsTurn`）。
private func startsTurn(_ row: [String: HcJSON]) -> Bool {
  if userInputText(row) != nil { return true }
  return row["type"]?.string == "user" && row["isSidechain"]?.bool != true
    && peerMessageSender(plainText(row["message"]?["content"])) != nil
}

/// 找模型名最多回看的字节数（从文件末尾算）。读图的结果一行就有几百 KB 到一两 MB，末条助手消息离文件尾可以到
/// 好几 MB（2027-01-01 实测 2.5MB，原先的 512KB 够不着，手机上模型和上下文用量就时有时无）。平时第一条助手消息就命中，
/// 读不到这么远。
private let modelLookback = 32 * 1024 * 1024

/// 找模型名最多看的助手消息条数。防的是「字段一直认不出」（比如 Claude 改了字段名，或模型没有 effort）：
/// 没有它，每次出 Agent 视图都要读满上面那个字节数。
private let modelLookbackReplies = 40

/// 倒序扫完整行（64KB 一块；未读到文件头时块首的半行留给下一块拼接），逐行喂给 visit，
/// visit 返回 true 即停。scanned = 这一行所在块的块首离文件末尾的字节数（已回看的量）。
/// 读失败 / 无完整行 = 空扫，不抛错。
func scanBack(path: URL, until visit: (HcJSON, Int) -> Bool) {
  guard let handle = FileHandle(forReadingAtPath: path.path) else { return }
  defer { try? handle.close() }
  guard let fileEnd = try? handle.seekToEnd(), fileEnd > 0 else { return }
  var end = fileEnd
  let chunkSize: UInt64 = 64 * 1024
  var carry = Data()  // 上一块开头那段不完整的行（属于更前面的块）
  while end > 0 {
    let start = end > chunkSize ? end - chunkSize : 0
    try? handle.seek(toOffset: start)
    guard let chunk = try? handle.read(upToCount: Int(end - start)) else { return }
    var buffer = chunk + carry
    end = start
    // 未读到文件头时，首段可能是半行：留给下一块拼接。carry 里没有换行，只在新读的这块里找（一行几 MB 时不重复扫）
    if start > 0, let newline = chunk.firstIndex(of: UInt8(ascii: "\n")) {
      let firstNewline = buffer.startIndex + (newline - chunk.startIndex)
      carry = buffer[buffer.startIndex..<firstNewline]
      buffer = buffer[buffer.index(after: firstNewline)...]
    } else if start > 0 {
      carry = buffer
      continue
    } else {
      carry = Data()
    }
    for line in buffer.split(separator: UInt8(ascii: "\n")).reversed() {
      guard let record = HcJSON.parse(Data(line)) else { continue }
      if visit(record, Int(fileEnd - start)) { return }
    }
  }
}

func parseIsoMs(_ text: String) -> Int64? {
  let withFraction = ISO8601DateFormatter()
  withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  let plain = ISO8601DateFormatter()
  plain.formatOptions = [.withInternetDateTime]
  guard let date = withFraction.date(from: text) ?? plain.date(from: text) else { return nil }
  return Int64((date.timeIntervalSince1970 * 1000).rounded())
}
