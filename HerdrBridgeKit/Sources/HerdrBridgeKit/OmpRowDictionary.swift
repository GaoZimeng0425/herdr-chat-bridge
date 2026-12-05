import Foundation

/// omp 的词典（ADR 0001；GLOSSARY「词典」）：把 omp 会话文件的一条记录翻成投影认得的统一形状，只在这里认 omp 的格式。
/// 历史侧（agent-adapters 06）：一条记录 → 中立行（至多两条：AI 的一轮连带它的结束提示）。记录是会话树上的节点
/// （`id` / `parentId`），哪一条在当前分支上不归这里（``OmpSessionTree``）；不该显示的记录在这里丢弃。
///
/// omp 会话里一段对话 = 你的一份记录、AI 的一份记录（思考、正文、工具调用是同一份里的内容块，按先后）、每个工具调用的
/// 结果各一份记录（靠调用号对上）。口径照 omp 自己读会话的算法（omp 19.4.1–19.4.4，`src/session/session-context.ts`、
/// `src/session/transcript/messages.ts`、`src/session/agent-session.ts` 的 `abort`）：
/// - `message`：`role` 是 user 就是你说的（agent 署名的不是）；assistant 是 AI 的内容块，出错与打断另出提示行；
///   toolResult 是工具结果。developer 与 custom 是系统注入，不出。
/// - `!` 跑的命令行（`role` 是 bashExecution）是你做的事，出一句话。
/// - `custom_message`：只有你亲手调用的技能（`skill-prompt`、署名 user）算你说的一句话，按 omp 自己的写法显示
///   `/skill:名字 参数`。其余是系统注入（后台任务的结果与通知、LSP 诊断、提醒），`display` 为假的本就不画。
/// - `compaction`：一行「已压缩上下文」。
/// - 其余（模型切换、思考档位、标题、凭据指纹、扩展自己的记录、子会话的任务书、标题模型的用量记录…）不出；认不出的跳过。
struct OmpRowDictionary: RowDictionary {
  typealias Record = [String: HcJSON]

  init() {}

  /// 一条记录 → 中立行（按先后）。没有编号的（标题槽、会话头）、不该显示的、认不出的 → 空。
  static func rows(for entry: Record) -> [NeutralRow] {
    guard let id = entry["id"]?.string else { return [] }
    let ts = entry["timestamp"]?.string ?? ""
    switch entry["type"]?.string {
    case "message": return messageRows(entry["message"], id: id, ts: ts)
    case "custom_message": return skillPromptRows(entry, id: id, ts: ts)
    case "compaction": return [NeutralRow(id: id, ts: ts, kind: .notice(.compacted))]
    default: return []
    }
  }

  func rows(from records: [Record]) -> [NeutralRow] { records.flatMap(Self.rows(for:)) }

  // MARK: - message

  private static func messageRows(_ message: HcJSON?, id: String, ts: String) -> [NeutralRow] {
    guard let message, let role = message["role"]?.string else { return [] }
    switch role {
    case "user":
      return spoken(plainText(message["content"]), attribution: message["attribution"], id: id, ts: ts).map { [$0] } ?? []
    case "bashExecution":
      return spoken("! " + (message["command"]?.string ?? ""), attribution: nil, id: id, ts: ts).map { [$0] } ?? []
    case "assistant":
      var parts: [NeutralPart] = []
      var landed: [String] = []
      for block in message["content"]?.array ?? [] {
        if block["type"]?.string == "toolCall", let toolId = block["id"]?.string { landed.append(toolId) }
        if let part = visiblePart(block) { parts.append(part) }
      }
      // 一轮连它的结束提示：内容在前、提示在后（提示行的编号加后缀）；只有提示时它就用这一条记录自己的编号
      var rows: [NeutralRow] = []
      let noticeId = parts.isEmpty && landed.isEmpty ? id : "\(id)#end"
      if let notice = stopNotice(message) { rows.append(NeutralRow(id: noticeId, ts: ts, kind: .notice(notice))) }
      if !parts.isEmpty || !landed.isEmpty {
        rows.insert(NeutralRow(id: id, ts: ts, kind: .assistant(parts: parts, landedTools: landed)), at: 0)
      }
      return rows
    case "toolResult":
      guard let toolUseId = message["toolCallId"]?.string else { return [] }
      return [
        NeutralRow(
          id: id, ts: ts,
          kind: .toolResults(
            results: [NeutralToolResult(
              toolUseId: toolUseId, ok: message["isError"]?.bool != true,
              preview: toolResultPreview(plainText(message["content"])), createdTaskId: nil)],
            images: []))
      ]
    default:
      return []
    }
  }

  /// 你做的一件事 → 用户消息：agent 署名的不是你说的（子会话的任务书、agent 触发的技能…），只有空白的不算。
  private static func spoken(_ text: String, attribution: HcJSON?, id: String, ts: String) -> NeutralRow? {
    guard attribution?.string != "agent" else { return nil }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return NeutralRow(id: id, ts: ts, kind: .user(text: trimmed, images: [], spokenId: id))
  }

  /// AI 的一轮怎么结束的 → 要不要出提示行。你打断的出「已打断」（终端里不出这一行；手机上照 Claude 的样子出）；
  /// omp 内部过渡用的静默中止不出；API 出错与带了别的原因的中止带着原文出。
  /// `errorId` 是 pi-ai 的错误标志位（`src/error/flags.ts`）：0x0400_0000 UserInterrupt、0x0200_0000 SilentAbort。
  private static func stopNotice(_ message: HcJSON) -> ProjectedNoticeValue? {
    let reason = message["errorMessage"]?.string ?? ""
    let flags = message["errorId"]?.int64 ?? 0
    if flags & 0x0400_0000 != 0 || reason == "Interrupted by user" || reason == "Stopped by parent agent" {
      return .interrupted
    }
    if flags & 0x0200_0000 != 0 || reason == "__omp.silent_abort__" { return nil }
    switch message["stopReason"]?.string {
    case "error":
      return reason.isEmpty ? nil : .apiError(reason)
    case "aborted":
      // 没带原因的、或只有那句通用的「请求被中止」的，算打断
      return reason.isEmpty || reason == "Request was aborted" ? .interrupted : .apiError(reason)
    default:
      return nil
    }
  }

  /// 一个内容块显示成什么；不显示（空正文、空思考、不认识的块）→ nil。
  private static func visiblePart(_ block: HcJSON) -> NeutralPart? {
    switch block["type"]?.string {
    case "text":
      let text = block["text"]?.string ?? ""
      return text.isEmpty ? nil : .text(text)
    case "thinking":
      let text = block["thinking"]?.string ?? ""
      return text.isEmpty ? nil : .thinking(text)
    case "toolCall":
      let name = block["name"]?.string ?? "?"
      return .tool(
        id: block["id"]?.string ?? UUID().uuidString, name: name,
        summary: toolSummary(name: name, block: block), task: nil)
    default:
      return nil
    }
  }

  /// 工具调用的摘要：模型每次调用都写的意图（`intent`，相当于 Claude 工具调用的 description）；没写时 bash 取命令、
  /// 带路径的取文件名，其余用工具名。截 80 字。
  private static func toolSummary(name: String, block: HcJSON) -> String {
    let args = block["arguments"]?.object ?? [:]
    let intent = block["intent"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !intent.isEmpty { return truncate(intent, limit: summaryLimit) }
    if name == "bash", let command = args["command"]?.string { return truncate(command, limit: summaryLimit) }
    if let path = args["path"]?.string ?? args["file_path"]?.string {
      return path.split(separator: "/").last.map(String.init) ?? path
    }
    return name
  }

  // MARK: - 你调用的技能

  /// 你亲手调用的技能（`custom_message`，`skill-prompt`、署名 user）：一句话，按 omp 自己的写法——你交上去的草稿
  /// （`details.prompt`，技能名是 `/skill:名字`），没有草稿时用名字和参数拼。
  private static func skillPromptRows(_ entry: Record, id: String, ts: String) -> [NeutralRow] {
    guard
      entry["customType"]?.string == "skill-prompt", entry["attribution"]?.string == "user",
      entry["display"]?.bool != false
    else { return [] }
    let details = entry["details"]?.object ?? [:]
    let name = details["name"]?.string ?? ""
    let args = details["args"]?.string ?? ""
    let draft = details["prompt"]?.string ?? (args.isEmpty ? "/skill:\(name)" : "/skill:\(name) \(args)")
    return spoken(draft, attribution: nil, id: id, ts: ts).map { [$0] } ?? []
  }
}
