import Foundation

/// Claude 的词典（ADR 0001；GLOSSARY「词典」）——历史侧（agent-adapters 03）：Claude Code 会话文件的一行 → 中立行。
/// 只在这里认 Claude 的行格式：这一行算什么（你说的话、斜杠命令、打断标记、压缩边界、API 出错、AI 内容块、工具结果、
/// 排队附件）、哪些不该显示（压缩摘要、系统注入、任务通知、外壳工具、sidechain…）、Claude 的工具摘要与任务变更、图片引用。
/// 成组、去重、回填、编号这些画法规矩不在这里（`TranscriptProjection`）。
///
/// 当前分支的选择也归这里：Claude 的会话文件是一棵树（`TranscriptBranch`）。阅读器逐行 `locate`，读完整份文件后问
/// `currentBranch()`，只翻译当前分支上的行——投影只看到一线中立行。
struct ClaudeRowDictionary: RowDictionary {
  typealias Record = [String: HcJSON]

  /// 会话树：读完整份文件前逐行记位置。
  private var branch = TranscriptBranch()

  init() {}

  // MARK: - 翻译

  /// 一行 → 中立行。不该显示的、认不出是哪一行的（sidechain、没有 uuid）→ nil。
  static func row(_ row: Record) -> NeutralRow? {
    guard row["isSidechain"]?.bool != true, let uuid = row["uuid"]?.string else { return nil }
    let ts = row["timestamp"]?.string ?? ""
    switch row["type"]?.string {
    case "user": return userRow(row, id: uuid, ts: ts)
    case "assistant": return assistantRow(row, id: uuid, ts: ts)
    case "attachment": return attachmentRow(row, id: uuid, ts: ts)
    // 系统行里只有压缩边界出条目：一行「已压缩上下文」（编号取边界行的 uuid）
    case "system" where row["subtype"]?.string == "compact_boundary":
      return NeutralRow(id: uuid, ts: ts, kind: .notice(.compacted))
    default: return nil
    }
  }

  func rows(from records: [Record]) -> [NeutralRow] { records.compactMap(Self.row) }

  /// 用户行：你说的一句话（字符串正文，剥掉系统标签后非空；粘贴了图片的那句取其文字块）或工具结果。
  private static func userRow(_ row: Record, id: String, ts: String) -> NeutralRow? {
    // 压缩摘要（给模型看的那段总结，终端里也折叠着）不是你说的话；压缩的提示行出在边界那一行
    if row["isCompactSummary"]?.bool == true { return nil }
    if isInterruptMarker(row) { return NeutralRow(id: id, ts: ts, kind: .notice(.interrupted)) }
    let content = row["message"]?["content"]
    if let text = slashCommand(row) ?? spoken(userInputText(row)) ?? pastedImageText(row) {
      // 你粘贴的图（08）：挂在这句话上，只给引用
      let images = row["isMeta"]?.bool == true ? [] : ImageRefValue.topLevel(content?.array ?? [], rowId: id)
      return NeutralRow(id: id, ts: ts, kind: .user(text: text, images: images, spokenId: id))
    }
    guard case .array(let blocks)? = content else { return nil }
    // 工具看的图（08）跟结果一起给；结果对不对得上出现过的调用，投影才知道
    let images = ImageRefValue.inToolResults(blocks, rowId: id)
    let results = blocks.filter { $0["type"]?.string == "tool_result" }.compactMap(toolResult)
    guard !results.isEmpty || !images.isEmpty else { return nil }
    return NeutralRow(id: id, ts: ts, kind: .toolResults(results: results, images: images))
  }

  /// 你粘贴了图片的那句（message-model 08 之前只出文字）：正文是块数组、顶层带图片块（工具看过的图在 tool_result
  /// 里面一层，不在顶层），不是 isMeta。取其中文字块。
  private static func pastedImageText(_ row: Record) -> String? {
    guard
      row["isMeta"]?.bool != true,
      case .array(let blocks)? = row["message"]?["content"],
      blocks.contains(where: { $0["type"]?.string == "image" })
    else { return nil }
    return spokenText(blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n"))
  }

  /// 剥过系统标签的用户原文里，还不是「你说的话」的：打断标记（另出提示行）、命令的 caveat 说明
  /// （文件里它是 isMeta；Mods 的 command 门看得到它，却不带 isMeta——按正文认，两条路同一口径）。
  private static func spoken(_ text: String?) -> String? {
    guard let text else { return nil }
    if text.hasPrefix("<local-command-caveat>") { return nil }
    if isInterruptText(text) { return nil }
    return text
  }

  /// 斜杠命令那一行（`<command-name>/x</command-name>…<command-args>…</command-args>`）显示成「/命令名 参数」
  /// （06，用户拍板 2026-12-03：原样标签不可读，整行藏掉又看不到自己敲过的命令）；没参数就只有命令名。
  private static func slashCommand(_ row: Record) -> String? {
    guard row["isMeta"]?.bool != true, case .string(let content)? = row["message"]?["content"],
      let name = tagged("command-name", in: content), !name.isEmpty
    else { return nil }
    let args = tagged("command-args", in: content) ?? ""
    return args.isEmpty ? name : "\(name) \(args)"
  }

  /// `<tag>…</tag>` 里的文字（去掉首尾空白）；没有这个标签 → nil。
  private static func tagged(_ tag: String, in text: String) -> String? {
    guard let open = text.range(of: "<\(tag)>"),
      let close = text.range(of: "</\(tag)>", range: open.upperBound..<text.endIndex)
    else { return nil }
    return text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 打断标记：`[Request interrupted by user]` 或 `[Request interrupted by user for tool use]`。
  private static func isInterruptText(_ text: String) -> Bool {
    text.hasPrefix("[Request interrupted by user") && text.hasSuffix("]")
  }

  /// 打断标记那一行：用户行、不是 isMeta、正文（字符串，或只有文字块）就是打断标记。打断工具调用时工具结果里也是这句，
  /// 那是工具卡的出错结果，不算。
  private static func isInterruptMarker(_ row: Record) -> Bool {
    guard row["isMeta"]?.bool != true else { return false }
    let content = row["message"]?["content"]
    if let blocks = content?.array, !blocks.allSatisfy({ $0["type"]?.string == "text" }) { return false }
    return isInterruptText(plainText(content).trimmingCharacters(in: .whitespacesAndNewlines))
  }

  /// 一个 tool_result 块 → 中立的结果（预览截 500 字；TaskCreate 的编号从全文开头读）。没有调用号的挂不上任何卡，丢弃。
  private static func toolResult(_ block: HcJSON) -> NeutralToolResult? {
    guard let toolUseId = block["tool_use_id"]?.string else { return nil }
    let text = resultText(content: block["content"])
    return NeutralToolResult(
      toolUseId: toolUseId, ok: block["is_error"]?.bool != true, preview: toolResultPreview(text),
      createdTaskId: createdTaskId(text))
  }

  /// 助手行：AI 的内容块（正文、思考、出卡的工具调用），连同这一行里出现过的全部工具调用号（含不出卡的外壳）。
  private static func assistantRow(_ row: Record, id: String, ts: String) -> NeutralRow {
    if let text = apiErrorText(row) { return NeutralRow(id: id, ts: ts, kind: .notice(.apiError(text))) }
    var parts: [NeutralPart] = []
    var landed: [String] = []
    for block in row["message"]?["content"]?.array ?? [] {
      if block["type"]?.string == "tool_use", let toolId = block["id"]?.string { landed.append(toolId) }
      if let part = visiblePart(block) { parts.append(part) }
    }
    return NeutralRow(id: id, ts: ts, kind: .assistant(parts: parts, landedTools: landed))
  }

  /// API 出错那一行：Claude Code 合成的助手行（`<synthetic>`）、只有文字。文件里带 `isApiErrorMessage` 就以它为准；
  /// Mods 转发的行不带这个字段（请求形态），合成的纯文字行只有出错与「No response requested.」两种（本机 1,729 个会话实测），
  /// 后者照常是 AI 正文。
  private static func apiErrorText(_ row: Record) -> String? {
    guard row["message"]?["model"]?.string == "<synthetic>", let blocks = row["message"]?["content"]?.array,
      !blocks.isEmpty, blocks.allSatisfy({ $0["type"]?.string == "text" })
    else { return nil }
    let text = plainText(.array(blocks))
    switch row["isApiErrorMessage"]?.bool {
    case true?: return text
    case false?: return nil
    case nil: return text == "No response requested." ? nil : text
    }
  }

  /// 一个 AI 块显示成什么；不显示（空正文、空思考、外壳工具、不认识的块）→ nil。
  private static func visiblePart(_ block: HcJSON) -> NeutralPart? {
    switch block["type"]?.string {
    case "text":
      let text = block["text"]?.string ?? ""
      return text.isEmpty ? nil : .text(text)
    case "thinking":
      let text = block["thinking"]?.string ?? ""
      return text.isEmpty ? nil : .thinking(text)
    case "tool_use":
      let name = block["name"]?.string ?? "?"
      guard !replShellTools.contains(name) else { return nil }
      return .tool(
        id: block["id"]?.string ?? UUID().uuidString, name: name,
        summary: toolSummary(name: name, input: block["input"]), task: taskChange(name: name, input: block["input"]))
    default:
      return nil
    }
  }

  /// 插进这一轮的排队附件（`queued_command`、命令模式 prompt、来源是人、不是 isMeta，正文取 `attachment.prompt`）
  /// = 你说的一句话。「同一句只出一次」按它的来源行认：`spokenId` = `source_uuid`（没有就取附件行自己）。
  private static func attachmentRow(_ row: Record, id: String, ts: String) -> NeutralRow? {
    guard
      let attachment = row["attachment"], attachment["type"]?.string == "queued_command",
      attachment["commandMode"]?.string == "prompt",
      attachment["isMeta"]?.bool != true,
      (attachment["origin"]?["kind"]?.string ?? "human") == "human",
      let text = spokenText(promptText(attachment["prompt"]))
    else { return nil }
    return NeutralRow(id: id, ts: ts, kind: .user(text: text, images: [], spokenId: attachment["source_uuid"]?.string ?? id))
  }

  /// 排队附件的 prompt：字符串，或 content 块数组（取其中的文字块）。
  private static func promptText(_ prompt: HcJSON?) -> String {
    switch prompt {
    case .string(let s): s
    case .array(let blocks):
      blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
    default: ""
    }
  }

  // MARK: - 实时那条路暂借的入口（agent-adapters 04 换成词典直接吃 Mods 的行）

  /// 这条用户行（按会话文件那一行的样子）是不是「你说的话」：实时那条路用来在用户发下一句时撤掉上一轮留下的半截。
  static func isSpokenUserRow(_ row: Record) -> Bool {
    spoken(userInputText(row)) != nil || pastedImageText(row) != nil
  }

  // MARK: - 当前分支

  /// 记下一行（整行解析过的）在会话树上的位置。同一 uuid 只认第一次（与投影同一口径）。
  mutating func locate(_ row: Record) { branch.record(row) }

  /// 记下一行（只扫了顶层字段的：不该显示的附件、系统行，只需要它们在树上的位置）。
  mutating func locate(uuid: String, parent: String?, logicalParent: String?) {
    branch.record(uuid: uuid, parent: parent, logicalParent: logicalParent)
  }

  /// 当前分支上的行；nil = 没有可选的（文件里没有用户 / 助手行），全部照收。
  func currentBranch() -> Set<String>? { branch.currentBranch() }
}
