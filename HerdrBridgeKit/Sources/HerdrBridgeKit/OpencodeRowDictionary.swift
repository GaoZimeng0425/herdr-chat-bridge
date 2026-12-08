import Foundation

/// opencode 的词典（ADR 0001；GLOSSARY「词典」）：把 opencode 本机服务给出的一条会话消息翻成中立行，只在这里认 opencode 的格式。
/// 历史侧（agent-adapters 11）：一条消息 → 中立行（至多三条：AI 的一步、它的工具结果、它的结束提示）。哪些消息显示、
/// 一步怎么结束算哪种提示，照 opencode 界面自己的读法（opencode 2.4.5 的界面，`packages/tui/src/routes/session/rows.ts`
/// 的 `reduceSessionRows` 与 `index.tsx` 里各类型的画法；2.4.4 与 2.4.5 的消息结构逐字相同）：
/// - `user`：你说的话。
/// - `assistant`：一次模型请求是一步——正文、思考、工具调用是同一条里的内容块，按先后；每个工具调用的结果就在那个块里
///   （`state`），紧跟在这一步后面另出一条结果行（结果要回填到卡上，投影只认结果行）。还在跑的工具是没有结果的卡。
///   怎么结束的看 `error` 与 `retry`：被打断的（`aborted`，界面页脚上的 interrupted）后面一行「已打断」；出错的在没排重试时
///   带原文出一行（排了重试的那一步界面不报错、后面接着有新的一步，这里也不出）。
/// - `idle`：一轮结束的标记，本身不显示；它带的出错原文跟上一步（或上一次压缩）已经报过的相同就不重复，
///   不一样的（整轮执行的失败）才出一行。outcome 是 interrupted、而前面没有哪一步已经出过「已打断」时出一行「已打断」
///   （界面不出这一行，手机上照 Claude、omp 的样子出）。
/// - `compaction`：完成后一行「已压缩上下文」，压缩前的历史照在（接口照样给；界面里是折叠的）；失败且不是被打断的
///   带原文出一行；被打断的、进行中的不出。
/// - `shell`：你在 opencode 里用 `!` 跑的一条命令（会话的 shell 只会由你发起），出一句话——与 omp 的 `!` 同一种画法。
/// - 不出：系统注入与通知（`system` 的「指令已更新」、`synthetic` 的子代理完成 / 读进指令 / 后台命令完成——与 Claude、omp
///   不出系统注入同一个口径）、`skill`（你亲手调用的那句已经在 `user` 里，模型调用的有它的工具卡）、换 agent / 换模型 /
///   换目录这三种切换、认不出的类型、没有编号的消息。
struct OpencodeRowDictionary: RowDictionary {
  typealias Record = [String: HcJSON]

  init() {}

  /// 整串消息（按先后）→ 中立行（没有撤销点）。结束标记出不出行要看它前面已经报过什么，所以读的时候带着 ``Reading`` 往下翻。
  func rows(from messages: [Record]) -> [NeutralRow] {
    rows(from: messages, revertedAt: nil)
  }

  /// 带撤销点的读法。`revertedAt`：在 opencode 里撤销后划的界（撤销点上那一条消息的编号）——界面只画它之前的消息
  /// （`rows.ts`：`message.id < boundary`），这里也一样。
  func rows(from messages: [Record], revertedAt boundary: String?) -> [NeutralRow] {
    var reading = Reading()
    let shown = messages.filter { message in
      guard let boundary else { return true }
      return (message["id"]?.string ?? "") < boundary
    }
    return shown.flatMap { reading.rows(for: $0) }
  }

  /// 一条消息 → 中立行（按先后），不带前后文（实时一侧单收一条消息时用；读一串走 `rows(from:)`）。
  static func rows(for message: Record) -> [NeutralRow] {
    var reading = Reading()
    return reading.rows(for: message)
  }

  /// 读一串消息时带着的两样，都照界面的 `reduceSessionRows`：已经报过的那一条出错（种类 + 原文），与上一行是不是紧挨着的
  /// 「已打断」。
  private struct Reading {
    var shownError: ShownError?
    var afterInterrupt = false

    mutating func rows(for message: Record) -> [NeutralRow] {
      guard let id = message["id"]?.string else { return [] }
      let ts = opencodeTimestamp(message["time"]?["created"]?.int64)
      switch message["type"]?.string {
      case "user":
        afterInterrupt = false
        return OpencodeRowDictionary.spokenRows(message["text"]?.string, id: id, ts: ts)
      case "shell":
        afterInterrupt = false
        return OpencodeRowDictionary.spokenRows("! " + (message["command"]?.string ?? ""), id: id, ts: ts)
      case "assistant":
        afterInterrupt = false
        shownError = ShownError(message["error"])
        let rows = OpencodeRowDictionary.assistantRows(message, id: id, ts: ts)
        if case .notice(.interrupted)? = rows.last?.kind { afterInterrupt = true }
        return rows
      case "compaction":
        let rows = OpencodeRowDictionary.compactionRows(message, id: id, ts: ts)
        if message["status"]?.string != "running" {
          afterInterrupt = false
          shownError = message["status"]?.string == "failed" ? ShownError(message["error"]) : nil
        }
        return rows
      case "idle":
        defer { afterInterrupt = false }
        // 界面：结束标记带着跟上一步不一样的出错原文才画一行
        if let error = ShownError(message["error"]), error != shownError {
          shownError = nil
          return [NeutralRow(id: id, ts: ts, kind: .notice(.apiError(error.message)))]
        }
        if message["outcome"]?.string == "interrupted", !afterInterrupt {
          return [NeutralRow(id: id, ts: ts, kind: .notice(.interrupted))]
        }
        return []
      default:
        return []
      }
    }
  }

  /// 一条出错：种类与原文（界面按这两样认「同一条」）。
  private struct ShownError: Equatable {
    var type: String?
    var message: String

    init?(_ error: HcJSON?) {
      guard let message = error?["message"]?.string, !message.isEmpty else { return nil }
      self.type = error?["type"]?.string
      self.message = message
    }
  }

  /// 你说的一句话 / 你做的一件事：只有空白的不算。
  private static func spokenRows(_ text: String?, id: String, ts: String) -> [NeutralRow] {
    guard let text else { return [] }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    return [NeutralRow(id: id, ts: ts, kind: .user(text: trimmed, images: [], spokenId: id))]
  }

  /// 压缩：完成后一行提示；失败且不是被打断的带着原文出一行；被打断的、进行中的不出。
  private static func compactionRows(_ message: Record, id: String, ts: String) -> [NeutralRow] {
    switch message["status"]?.string {
    case "completed":
      return [NeutralRow(id: id, ts: ts, kind: .notice(.compacted))]
    case "failed":
      guard let error = ShownError(message["error"]), error.type != "aborted" else { return [] }
      return [NeutralRow(id: id, ts: ts, kind: .notice(.apiError(error.message)))]
    default:
      return []
    }
  }

  /// AI 的一步：内容块（空正文、空思考不出）连同这一步里出现过的全部工具调用号，接着它的工具结果，最后它的结束提示。
  /// 结果行与提示行的编号由这一条消息的编号加后缀派生；只有提示时它就用这一条消息自己的编号。
  private static func assistantRows(_ message: Record, id: String, ts: String) -> [NeutralRow] {
    var parts: [NeutralPart] = []
    var landed: [String] = []
    var results: [NeutralToolResult] = []
    for block in message["content"]?.array ?? [] {
      switch block["type"]?.string {
      case "text":
        if let part = visibleText(block["text"]?.string, thinking: false) { parts.append(part) }
      case "reasoning":
        if let part = visibleText(block["text"]?.string, thinking: true) { parts.append(part) }
      case "tool":
        guard let callId = block["id"]?.string else { continue }
        let state = block["state"]?.object ?? [:]
        let name = toolName(block["name"]?.string ?? "?")
        landed.append(callId)
        parts.append(.tool(id: callId, name: name, summary: summary(name: name, input: state["input"]), task: nil))
        if let result = toolResult(callId: callId, state: state) { results.append(result) }
      default:
        break
      }
    }
    var rows: [NeutralRow] = []
    let noticeId = parts.isEmpty && landed.isEmpty ? id : id + "#end"
    if let notice = stopNotice(message) { rows.append(NeutralRow(id: noticeId, ts: ts, kind: .notice(notice))) }
    if !results.isEmpty {
      rows.insert(
        NeutralRow(id: id + "#r", ts: ts, kind: .toolResults(results: results, images: [])), at: 0)
    }
    if !parts.isEmpty || !landed.isEmpty {
      rows.insert(NeutralRow(id: id, ts: ts, kind: .assistant(parts: parts, landedTools: landed)), at: 0)
    }
    return rows
  }

  /// 正文 / 思考显示成什么；空白的、不显示 → nil。
  private static func visibleText(_ text: String?, thinking: Bool) -> NeutralPart? {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return thinking ? .thinking(text) : .text(text)
  }

  /// 工具现在的名字：从 v1 迁来的会话里存着旧名（界面的 `toolName`，`packages/session-ui/src/timeline/facts.ts`）。
  private static func toolName(_ name: String) -> String {
    switch name {
    case "bash": "shell"
    case "task": "subagent"
    case "apply_patch": "patch"
    default: name
    }
  }

  /// 工具调用的摘要，取这次调用的主角（照 opencode 自己给一次调用标的题，`packages/tui/src/util/permission.ts`）：模型给这次
  /// 调用写的描述（`description`），没写时命令取命令、搜索取样式、抓页取网址，带路径的取文件名，其余用工具名。截 80 字。
  private static func summary(name: String, input: HcJSON?) -> String {
    let args = input?.object ?? [:]
    func pick(_ keys: [String]) -> String? {
      for key in keys {
        if let value = args[key]?.string, !value.isEmpty { return value }
      }
      return nil
    }
    if let described = pick(["description"]) { return truncate(described, limit: summaryLimit) }
    if let command = pick(["command"]) { return truncate(command, limit: summaryLimit) }
    if let subject = pick(["pattern", "url", "query"]) { return truncate(subject, limit: summaryLimit) }
    if let path = pick(["path", "filePath", "file_path", "filepath"]) {
      return path.split(separator: "/").last.map(String.init) ?? path
    }
    return name
  }

  /// 一个工具块的结果：完成了的取输出文字（截 500 字），出错的取出错原文（原文为空才退到输出文字）；还在跑的（`running`）、
  /// 入参还在流的（`streaming`）没有结果。
  private static func toolResult(callId: String, state: [String: HcJSON]) -> NeutralToolResult? {
    let output = plainText(.array(state["content"]?.array ?? []))
    switch state["status"]?.string {
    case "completed":
      return NeutralToolResult(toolUseId: callId, ok: true, preview: toolResultPreview(output), createdTaskId: nil)
    case "error":
      let reason = state["error"]?["message"]?.string ?? ""
      return NeutralToolResult(
        toolUseId: callId, ok: false, preview: toolResultPreview(reason.isEmpty ? output : reason), createdTaskId: nil)
    default:
      return nil
    }
  }

  /// 这一步怎么结束的 → 要不要出提示行。被打断的（`aborted`，界面页脚上的 interrupted）出「已打断」；出错的在没排重试时
  /// 带原文出——排了重试的那一步界面不报错（后面接着有新的一步）。
  private static func stopNotice(_ message: Record) -> ProjectedNoticeValue? {
    let error = message["error"]?.object ?? [:]
    guard let reason = error["message"]?.string, !reason.isEmpty else { return nil }
    if error["type"]?.string == "aborted" { return .interrupted }
    if message["retry"] != nil { return nil }
    return .apiError(reason)
  }
}

/// opencode 的时间是毫秒数；翻成与别的 agent 的记录同一种写法（`2026-12-04T09:00:00.000Z`，UTC）——手机按 ISO 时刻读它。
/// 没有或不是整数 → 空串。
func opencodeTimestamp(_ ms: Int64?) -> String {
  guard let ms else { return "" }
  func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
  }
  let seconds = floorDiv(ms, 1_000)
  let millis = ms - seconds * 1_000
  let days = floorDiv(seconds, 86_400)
  var secs = seconds - days * 86_400
  let hour = secs / 3_600
  secs -= hour * 3_600
  // 公历日期从天数算出来（Howard Hinnant 的 civil_from_days），不依赖时区与 locale
  let z = days + 719_468
  let era = floorDiv(z, 146_097)
  let doe = z - era * 146_097
  let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
  let y = yoe + era * 400
  let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
  let mp = (5 * doy + 2) / 153
  let day = doy - (153 * mp + 2) / 5 + 1
  let month = mp + (mp < 10 ? 3 : -9)
  let year = y + (month <= 2 ? 1 : 0)
  return String(
    format: "%04lld-%02lld-%02lldT%02lld:%02lld:%02lld.%03lldZ",
    year, month, day, hour, secs / 60, secs % 60, millis)
}
