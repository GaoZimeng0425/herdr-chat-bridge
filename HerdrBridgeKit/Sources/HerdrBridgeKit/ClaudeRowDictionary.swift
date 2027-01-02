import Foundation

/// Claude 的词典（ADR 0001；GLOSSARY「词典」）：把 Claude 的记录翻成投影认得的统一形状，只在这里认 Claude 的格式。
/// - 历史侧（agent-adapters 03）：会话文件的一行 → 中立行。这一行算什么（你说的话、斜杠命令、打断标记、压缩边界、API 出错、
///   AI 内容块、工具结果、排队附件）、哪些不该显示（压缩摘要、系统注入、任务通知、外壳工具、sidechain…）、Claude 的工具摘要
///   与任务变更、图片引用。当前分支的选择也归这里（会话文件是一棵树，`TranscriptBranch`）：阅读器逐行 `locate`，读完整份
///   文件后问 `currentBranch()`，只翻译当前分支上的行——投影只看到一线中立行。
/// - 实时侧（agent-adapters 04）：Mods 的一份上报 → 中立事件（`events(from:)`），排队的那几句也记在这里。
/// 成组、去重、回填、编号这些画法规矩不在这里（`TranscriptProjection`）。
struct ClaudeRowDictionary: RowDictionary {
  typealias Record = [String: HcJSON]

  /// 会话树：读完整份文件前逐行记位置。
  private var branch = TranscriptBranch()

  /// 实时侧——排队着的、还没插进这一轮的那几句原文（queue 门报来的，按先后）；已被插入的（之后 queue 门再报一次同文 =
  /// 吸收后的移除，忽略）。转成下一轮却没对上的、引擎自己的排队不让它无限长。
  private var queued: [String] = []
  private var absorbed: [String] = []
  private static let queuedLimit = 32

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
    // 别的会话 / 队友发来的：不是你说的话，出一行提示（带不带 isMeta 都一样，实时一侧拿不到 isMeta）
    if let sender = peerMessageSender(plainText(content)) {
      return NeutralRow(id: id, ts: ts, kind: .notice(.peerMessage(sender)))
    }
    // 切换模型 / effort 的命令不算你说的话（model-effort-picker 05）：换了什么由投影比较回复出提示行。输出行本来就不出条目
    // （`stripSystemTags` 剥光了）；记成 `local_command` 系统行的那种形态整个不出
    let command = slashCommand(row)
    if let command, isSwitchCommand(command) { return nil }
    if let text = command ?? spoken(userInputText(row)) ?? pastedImageText(row) {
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
    guard row["isMeta"]?.bool != true, case .string(let content)? = row["message"]?["content"] else { return nil }
    return commandLine(in: content)
  }

  /// 一段文字里的斜杠命令行，如 `/effort high`；不是命令行为 nil。
  static func commandLine(in text: String) -> String? {
    guard let name = tagged("command-name", in: text), !name.isEmpty else { return nil }
    let args = tagged("command-args", in: text) ?? ""
    return args.isEmpty ? name : "\(name) \(args)"
  }

  /// `/effort <level>` 的输出行说了什么；不是命令输出行为 nil。
  static func effortOutcome(in text: String, level: String) -> EffortOutcome? {
    guard let output = tagged("local-command-stdout", in: text) else { return nil }
    // 被环境变量或组织设置锁住时，命令会说没改成（原话各不相同）
    let applied = output.hasPrefix("Set effort level to \(level)") && !output.contains("CLAUDE_CODE_EFFORT_LEVEL")
    return applied ? .applied : .refused(output)
  }

  private static func isSwitchCommand(_ command: String) -> Bool {
    let name = command.prefix { $0 != " " }
    return name == "/model" || name == "/effort"
  }

  /// 这一行是一次真正的回复时用的模型与 effort：合成行（`<synthetic>`）与没有模型的不算。
  private static func replyConfig(_ row: Record) -> ReplyConfig? {
    guard let model = assistantModel(row) else { return nil }
    return ReplyConfig(
      model: model, modelName: modelDisplayName(row["message"]?["model"]?.string ?? model), effort: recordEffort(row))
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
    return NeutralRow(id: id, ts: ts, kind: .assistant(parts: parts, landedTools: landed, reply: replyConfig(row)))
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
      let text = spokenText(plainText(attachment["prompt"]))
    else { return nil }
    return NeutralRow(id: id, ts: ts, kind: .user(text: text, images: [], spokenId: attachment["source_uuid"]?.string ?? id))
  }

  // MARK: - 实时侧（agent-adapters 04）：Mods 的一份上报 → 中立事件

  /// 把 Mods 的一份上报翻成中立事件（可能没有；至多一条——流是按事件发布的，一份上报只发一次）。Mods 看到的是请求形态——没有 isMeta、timestamp、
  /// parentUuid，正文是块数组——落盘的行先还原成会话文件里那一行的样子，再走与读文件同一个翻译（`row(_:)`）。
  /// 按门（mods-live-channel 01 实测「门与文件行的对应」）：
  /// - response → AI 的一行；prompt / command → 用户行（全是文字块时拼成字符串正文，与文件一致：这两个门只送非 isMeta 的行）；
  ///   tool-result → 工具结果行（块数组原样）。
  /// - queue → 不是行：一句入队、撤回或「插入之后的移除」，同一句的先后报数区分（01 实测：queue 门不带操作类型）。
  /// - delivery → 插进这一轮的附件只带包给模型的渲染文本：来源是人（`origin.kind == composer`）的 `queued_command`，
  ///   正文取渲染文本里含着的那句入队原文（与文件 `attachment.prompt` 逐字相同）；对不上原文的（bridge 中途重启漏了入队）
  ///   这里不出那一条，重开才看得到。任务通知（unclassified）、poll_events 不出。
  /// - notice 及其它门不出条目。
  /// 子代理的上报（带 agentId）一份事件都不出；命令清单与用量不属于会话内容。
  mutating func events(from report: ModsReport) -> [NeutralEvent] {
    let main = report.agentId == nil
    switch report.event {
    case .row(let row):
      guard row.agentId == nil else { return [] }
      return landedEvents(from: row)
    case .hello(_, let blocks):
      return [.carried(blocks: blocks.filter { $0.agentId == nil }.map(Self.liveBlock))]
    case .delta(let step, let block, let kind, let text):
      guard main, kind == .text || kind == .thinking else { return [] }
      return [.delta(step: step, block: block, kind: kind, text: text)]
    case .tool(let id, let name, let summary):
      guard main else { return [] }
      return [.toolStarted(id: id, name: name, summary: summary)]
    case .prompt(let text, let queued):
      // 你说的话的占位由投影层出（message-model 05）；是不是你说的话（命令、任务通知、子代理的输入）在这里认
      guard main, Self.isSpeech(text) else { return [] }
      return [.promptSubmitted(text: text, queued: queued)]
    case .turnDone(let aborted):
      return [.turnDone(aborted: aborted)]
    case .commands, .usage:
      return []
    }
  }

  private mutating func landedEvents(from row: ModsRow) -> [NeutralEvent] {
    let ts = row.time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    let content = row.message["content"]
    switch row.door {
    case "response":
      // 合成行（REPL 层的工具调用、API 出错）认 model：Mods 放在 origin 里，文件放在 message 里
      var file = Self.fileRow(type: "assistant", uuid: row.uuid, ts: ts, content: content, model: row.origin["model"])
      // 文件里 effort 在行的顶层；Mods 放在信封里（取自这次请求）
      if let effort = row.effort { file["effort"] = .string(effort) }
      return [
        .landed(LandedRow(
          id: row.uuid, row: Self.row(file),
          effect: .assistant(step: row.step, frontier: Self.frontier(of: row.message), toolIds: Self.toolUseIds(in: row.message))))
      ]
    case "prompt", "command":
      let userContent = Self.promptContent(content)
      if case .string(let text)? = userContent, let i = queued.firstIndex(of: text) {
        // 回复中途说的那句没赶上插入、这一轮结束后成了下一轮的开头（01 实测：没有 queue 门事件）
        queued.remove(at: i)
      }
      let file = Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: userContent)
      return [
        .landed(LandedRow(
          id: row.uuid, row: Self.row(file),
          effect: .user(
            spoken: row.door == "prompt" && Self.isSpokenUserRow(file) ? plainText(content) : nil,
            compaction: row.door == "command" && Self.isCompactCommand(row))))
      ]
    case "tool-result":
      let file = Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: content)
      return [.landed(LandedRow(id: row.uuid, row: Self.row(file), effect: .entryOnly))]
    case "queue":
      let text = plainText(content)
      // 队友的消息排队不是「你说的话在等」
      guard peerMessageSender(text) == nil else { return [] }
      noteQueued(text)
      return [.queueReported(text)]
    case "delivery":
      guard row.message["name"]?.string == "queued_command", row.origin["kind"]?.string == "composer" else { return [] }
      let rendered = plainText(content)
      // 对得上入队原文的出一条用户行（与文件 `attachment.prompt` 逐字相同）；对不上的只撤占位
      var inserted: NeutralRow?
      if let uuid = row.uuid, let text = takeQueued(containedIn: rendered) {
        inserted = Self.row([
          "type": "attachment", "uuid": .string(uuid), "timestamp": .string(ts),
          "attachment": [
            "type": "queued_command", "commandMode": "prompt", "origin": ["kind": "human"], "prompt": .string(text),
          ],
        ])
      }
      return [.landed(LandedRow(id: row.uuid, row: inserted, effect: .inserted(rendered: rendered)))]
    default:
      return []
    }
  }

  /// queue 门报来一句：插入之后再报 = 吸收后的移除（忽略）；还在等着又报 = 撤回（去掉）；否则 = 入队。
  private mutating func noteQueued(_ text: String) {
    guard !text.isEmpty else { return }
    if let i = absorbed.firstIndex(of: text) {
      absorbed.remove(at: i)
    } else if let i = queued.firstIndex(of: text) {
      queued.remove(at: i)
    } else {
      queued.append(text)
      if queued.count > Self.queuedLimit { queued.removeFirst() }
    }
  }

  /// 渲染文本里含着的入队原文可能不止一句（「好」也含在「好的」的渲染文本里）：取最长的，一样长取先入队的；取走它。
  private mutating func takeQueued(containedIn rendered: String) -> String? {
    let candidates = queued.indices.filter { rendered.contains(queued[$0]) }
    guard
      let i = candidates.max(by: { queued[$0].count < queued[$1].count || (queued[$0].count == queued[$1].count && $0 > $1) })
    else { return nil }
    let text = queued.remove(at: i)
    absorbed.append(text)
    if absorbed.count > Self.queuedLimit { absorbed.removeFirst() }
    return text
  }

  /// 这条用户行（按会话文件那一行的样子）是不是「你说的话」：落盘时占位对上、上一轮留下的半截撤掉，与用户气泡同一口径。
  private static func isSpokenUserRow(_ row: Record) -> Bool {
    spoken(userInputText(row)) != nil || pastedImageText(row) != nil
  }

  /// 一句输入是不是你说的话（才出占位）：以 `/` 开头的命令不落成一句话、挂上就撤不掉；后台任务通知、剥掉系统标签后
  /// 只剩空白的，与历史同一口径（`spokenText`）。
  static func isSpeech(_ text: String) -> Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") && spokenText(text) != nil
  }

  /// command 门的 `<command-name>/compact</command-name>` 那一行（手动压缩，message-model 06）。
  private static func isCompactCommand(_ row: ModsRow) -> Bool {
    plainText(row.message["content"]).contains("<command-name>/compact</command-name>")
  }

  /// 这一行（落盘的 AI 行）的内容块里最靠后的那一种（思考 0 / 正文 1 / 工具 2）；一块都没有 → -1。
  private static func frontier(of message: [String: HcJSON]) -> Int {
    (message["content"]?.array ?? []).compactMap { block -> LiveBlockKind? in
      switch block["type"]?.string {
      case "thinking": return .thinking
      case "text": return .text
      case "tool_use": return .tool
      default: return nil
      }
    }.map(\.rank).max() ?? -1
  }

  private static func toolUseIds(in message: [String: HcJSON]) -> Set<String> {
    Set((message["content"]?.array ?? []).compactMap { block in
      block["type"]?.string == "tool_use" ? block["id"]?.string : nil
    })
  }

  /// Mods 的一块进行中内容（报到时交代的）→ 中立的。
  private static func liveBlock(_ block: ModsLiveBlock) -> LiveBlock {
    LiveBlock(key: block.key, kind: block.kind, text: block.text, toolName: block.toolName, summary: block.summary)
  }

  /// Mods 的请求形态还原成会话文件里那一行的样子：`timestamp` 取 Mods 的钟（实时一侧的条目时间戳用它，只用于显示）。
  private static func fileRow(
    type: String, uuid: String?, ts: String, content: HcJSON?, model: HcJSON? = nil
  ) -> Record {
    var message: Record = ["role": .string(type), "content": content ?? .null]
    if let model { message["model"] = model }
    var row: Record = ["type": .string(type), "timestamp": .string(ts), "message": .object(message)]
    if let uuid { row["uuid"] = .string(uuid) }
    return row
  }

  /// 用户行的正文：全是文字块时拼成字符串（文件里是字符串）；带图片等别的块时原样（文件里也是块数组）。用换行拼。
  private static func promptContent(_ content: HcJSON?) -> HcJSON? {
    guard let blocks = content?.array, !blocks.isEmpty,
      blocks.allSatisfy({ $0["type"]?.string == "text" && $0["text"]?.string != nil })
    else { return content }
    return .string(plainText(content))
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
