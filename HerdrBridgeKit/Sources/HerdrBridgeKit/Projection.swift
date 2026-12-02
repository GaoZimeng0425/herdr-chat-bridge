import Foundation
import HerdrBridgeKitProto

/// 投影层（message-model，GLOSSARY「投影」）：会话行序列 → 手机要画的整串。会话内容唯一的翻译处——
/// 这一行算什么、显不显示、怎么成组，都只在这里判断；读文件的、搬运的、手机都不做。
///
/// 纯值类型：从空开始逐行 `apply`，任何时刻的 `entries` 就是到这一行为止的整串。打开会话时整读文件逐行喂
/// （02）；实时一侧（03）把 Mods 原样转发的行经 `apply(mods:)` 还原成文件那一行的样子、接着喂同一个值——两条路
/// 走的是同一份规则（一致性性质测试钉）。整串只会「末尾加一条」或「按编号改一条」：`takeChanges()` 交出上次以来的这两种变化。
///
/// 规则（spec「显示规则」；排序与分支选择 06 票起，本票按文件里的先后）：
/// - 用户消息 = 普通用户行（字符串正文，剥掉系统标签后非空；不是 isMeta、任务通知、打断标记、命令的 caveat 说明；粘贴了图片的那句取其文字块）与插进这一轮的排队附件
///   （`queued_command`、命令模式 prompt、来源是人、不是 isMeta，正文取 `attachment.prompt`）→ 用户气泡。
///   同一句只出一次：附件的 `source_uuid` 对上已出过的用户行（或反过来）就不再出，留在先到的位置。
/// - AI 块（正文、思考、工具卡）按行在文件里的位置；相邻的 AI 块成一条，用户消息或带工具结果的行把它断开
///   （同一 `message.id` 被工具结果隔开就是两条；只认结果所属的调用出现过的——Code Mode 的 `script_…` 结果
///   在文件里是附件、在 Mods 那边是工具结果行，两边都不断组）。REPL / Poll 外壳不出卡。工具结果回填到它的那张卡上。
/// - 其它一律不出条目、也不断开成组：附件（hook、环境、任务通知…）、系统行、元数据行、isMeta、sidechain。
/// - 同一 `uuid` 的行只认第一次；没有 uuid 的行不认。
struct TranscriptProjection: Sendable {
  private(set) var entries: [ProjectedEntry] = []
  /// 已认过的行编号（同一行写了两遍只认第一次）。
  private var seenRows: Set<String> = []
  /// 已出过气泡的「这一句」的编号：用户行的 uuid、排队附件的 source_uuid。
  private var spokenIds: Set<String> = []
  /// 正在接 AI 块的那一条（下标）；用户消息、工具结果把它断开。
  private var openAssistant: Int?
  /// 工具调用号 → 它的卡在哪一条的第几块。
  private var toolCards: [String: (entry: Int, part: Int)] = [:]
  /// 出现过的工具调用号（含不出卡的外壳）：结果行只有对得上它们才断开成组。
  private var toolCalls: Set<String> = []
  /// 上次 `takeChanges()` 时整串有几条；之后被改过的旧条目的下标。
  private var reported = 0
  private var touched: Set<Int> = []
  /// 实时一侧：入队了、还没被插入的那几句原文（queue 门报来的，按先后）；已被插入、等 queue 门报「移除」的。
  private var queued: [String] = []
  private var absorbed: [String] = []
  /// 入队原文最多记几句（转成下一轮却没对上的、引擎自己的排队，不让它无限长）。
  private static let queuedLimit = 32

  init() {}

  /// 一次性投影整份行序列（纯函数入口）。
  static func project(_ rows: [[String: HcJSON]]) -> [ProjectedEntry] {
    var projection = TranscriptProjection()
    for row in rows { projection.apply(row) }
    return projection.entries
  }

  /// 接上一行。
  /// 没有 uuid 的行认不出是哪一行（真实会话里用户 / 助手 / 附件行都带），不出条目。
  mutating func apply(_ row: [String: HcJSON]) {
    guard row["isSidechain"]?.bool != true, let uuid = row["uuid"]?.string else { return }
    guard seenRows.insert(uuid).inserted else { return }
    switch row["type"]?.string {
    case "user": applyUser(row, uuid: uuid)
    case "assistant": applyAssistant(row, uuid: uuid)
    case "attachment": applyAttachment(row, uuid: uuid)
    default: break
    }
  }

  private mutating func applyUser(_ row: [String: HcJSON], uuid: String) {
    if let text = Self.spoken(userInputText(row)) ?? Self.pastedImageText(row) {
      openAssistant = nil
      guard spokenIds.insert(uuid).inserted else { return }
      entries.append(ProjectedEntry(id: uuid, ts: row["timestamp"]?.string ?? "", kind: .user(text)))
      return
    }
    guard case .array(let blocks)? = row["message"]?["content"] else { return }
    let results = blocks.filter { $0["type"]?.string == "tool_result" }
    guard results.contains(where: { toolCalls.contains($0["tool_use_id"]?.string ?? "") }) else { return }
    openAssistant = nil
    for block in results { fillToolCard(block) }
  }

  /// 你粘贴了图片的那句（message-model 08 之前只出文字）：正文是块数组、顶层带图片块（工具看过的图在 tool_result
  /// 里面一层，不在顶层），不是 isMeta。取其中文字块。
  private static func pastedImageText(_ row: [String: HcJSON]) -> String? {
    guard
      row["isMeta"]?.bool != true,
      case .array(let blocks)? = row["message"]?["content"],
      blocks.contains(where: { $0["type"]?.string == "image" })
    else { return nil }
    return spokenText(blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n"))
  }

  /// 剥过系统标签的用户原文里，还不是「你说的话」的两种：打断标记（06 起变提示行）、命令的 caveat 说明
  /// （文件里它是 isMeta；Mods 的 command 门看得到它，却不带 isMeta——按正文认，两条路同一口径）。
  private static func spoken(_ text: String?) -> String? {
    guard let text else { return nil }
    if text.hasPrefix("<local-command-caveat>") { return nil }
    if text.hasPrefix("[Request interrupted by user"), text.hasSuffix("]") { return nil }
    return text
  }

  private mutating func applyAttachment(_ row: [String: HcJSON], uuid: String) {
    guard
      let attachment = row["attachment"], attachment["type"]?.string == "queued_command",
      attachment["commandMode"]?.string == "prompt",
      attachment["isMeta"]?.bool != true,
      (attachment["origin"]?["kind"]?.string ?? "human") == "human",
      let text = spokenText(promptText(attachment["prompt"]))
    else { return }
    openAssistant = nil
    let source = attachment["source_uuid"]?.string ?? uuid
    guard spokenIds.insert(source).inserted else { return }
    entries.append(ProjectedEntry(id: uuid, ts: row["timestamp"]?.string ?? "", kind: .user(text)))
  }

  private mutating func applyAssistant(_ row: [String: HcJSON], uuid: String) {
    guard case .array(let blocks)? = row["message"]?["content"] else { return }
    for block in blocks {
      if block["type"]?.string == "tool_use", let id = block["id"]?.string { toolCalls.insert(id) }
      guard let part = Self.visiblePart(block) else { continue }
      let index = assistantEntry(id: uuid, ts: row["timestamp"]?.string ?? "")
      guard case .assistant(var parts) = entries[index].kind else { continue }
      parts.append(part)
      entries[index].kind = .assistant(parts)
      touched.insert(index)
      if case .tool(let call) = part { toolCards[call.toolUseId] = (index, parts.count - 1) }
    }
  }

  /// 正在接的那一条；没有就以这一行（编号、时间戳）开一条新的。
  private mutating func assistantEntry(id: String, ts: String) -> Int {
    if let open = openAssistant { return open }
    entries.append(ProjectedEntry(id: id, ts: ts, kind: .assistant([])))
    openAssistant = entries.count - 1
    return entries.count - 1
  }

  /// 一个 AI 块显示成什么；不显示（空正文、空思考、外壳工具、不认识的块）→ nil。
  private static func visiblePart(_ block: HcJSON) -> ChatPart? {
    switch block["type"]?.string {
    case "text":
      let text = block["text"]?.string ?? ""
      return text.isEmpty ? nil : .text(text)
    case "thinking":
      let text = block["thinking"]?.string ?? ""
      return text.isEmpty ? nil : .reasoning(ChatThinking(text: truncateThinking(text)))
    case "tool_use":
      let name = block["name"]?.string ?? "?"
      guard !replShellTools.contains(name) else { return nil }
      return .tool(ChatToolCall(
        toolUseId: block["id"]?.string ?? UUID().uuidString, name: name,
        summary: toolSummary(name: name, input: block["input"]), task: taskChange(name: name, input: block["input"])))
    default:
      return nil
    }
  }

  /// 工具结果回填到它的卡（卡不在、或是外壳工具的结果：跳过）。
  private mutating func fillToolCard(_ block: HcJSON) {
    guard
      let id = block["tool_use_id"]?.string, let at = toolCards[id],
      case .assistant(var parts) = entries[at.entry].kind,
      case .tool(var call) = parts[at.part]
    else { return }
    let text = resultText(content: block["content"])
    call.result = ChatToolResult(ok: block["is_error"]?.bool != true, preview: toolResultPreview(text))
    if case .created(nil, let title, let description)? = call.task, let number = createdTaskId(text) {
      call.task = .created(id: number, title: title, description: description)
    }
    parts[at.part] = .tool(call)
    entries[at.entry].kind = .assistant(parts)
    touched.insert(at.entry)
  }

  /// 排队附件的 prompt：字符串，或 content 块数组（取其中的文字块）。
  private func promptText(_ prompt: HcJSON?) -> String {
    switch prompt {
    case .string(let s): s
    case .array(let blocks):
      blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
    default: ""
    }
  }
}

// MARK: - 实时（message-model 03）

extension TranscriptProjection {

  /// 上次以来整串的变化：新接在末尾的条目、被改过的旧条目（按下标先后）。交出后从零记起。
  mutating func takeChanges() -> (appended: [ProjectedEntry], updated: [ProjectedEntry]) {
    let updated = touched.filter { $0 < reported }.sorted().map { entries[$0] }
    let appended = Array(entries[reported...])
    touched = []
    reported = entries.count
    return (appended, updated)
  }

  /// 接上 Mods 原样转发的一行（`ModsRow`）。Mods 看到的是请求形态——没有 isMeta、timestamp、parentUuid，
  /// 正文是块数组——这里还原成会话文件里那一行的样子，再走同一个 `apply`。按门（01 实测「门与文件行的对应」）：
  /// - response → 助手行；prompt / command → 用户行（全是文字块时拼成字符串正文，与文件一致：这两个门只送非
  ///   isMeta 的行）；tool-result → 工具结果行（块数组原样）。
  /// - queue → 不是行：一句入队、撤回或「插入之后的移除」，同一句的先后报数区分（01 实测：queue 门不带操作类型）。
  /// - delivery → 插进这一轮的附件只带包给模型的渲染文本：来源是人（`origin.kind == composer`）的
  ///   `queued_command`，正文取渲染文本里含着的那句入队原文（与文件 `attachment.prompt` 逐字相同）；对不上原文的
  ///   （bridge 中途重启漏了入队）这里不出，重开才看得到。任务通知（unclassified）、poll_events 不出。
  /// - notice 及其它：本票不出（06 起提示行）。子代理的行（带 agentId）不进主列表。
  mutating func apply(mods row: ModsRow) {
    guard row.agentId == nil else { return }
    let ts = row.time.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
    switch row.door {
    case "response":
      apply(Self.fileRow(type: "assistant", uuid: row.uuid, ts: ts, content: row.message["content"]))
    case "prompt", "command":
      let content = Self.promptContent(row.message["content"])
      if case .string(let text)? = content, let i = queued.firstIndex(of: text) {
        // 回复中途说的那句没赶上插入、这一轮结束后成了下一轮的开头（01 实测：没有 queue 门事件）
        queued.remove(at: i)
      }
      apply(Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: content))
    case "tool-result":
      apply(Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: row.message["content"]))
    case "queue":
      queueReported(Self.plainText(row.message["content"]))
    case "delivery":
      delivered(row, ts: ts)
    default:
      break
    }
  }

  /// queue 门报来一句：插入之后再报 = 吸收后的移除（忽略）；还在等着又报 = 撤回（去掉）；否则 = 入队。
  private mutating func queueReported(_ text: String) {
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

  private mutating func delivered(_ row: ModsRow, ts: String) {
    guard
      row.message["name"]?.string == "queued_command", row.origin["kind"]?.string == "composer",
      let uuid = row.uuid
    else { return }
    // 渲染文本里含着的入队原文可能不止一句（「好」也含在「好的」的渲染文本里）：取最长的，一样长取先入队的
    let rendered = Self.plainText(row.message["content"])
    let candidates = queued.indices.filter { rendered.contains(queued[$0]) }
    guard let i = candidates.max(by: { queued[$0].count < queued[$1].count || (queued[$0].count == queued[$1].count && $0 > $1) })
    else { return }
    let text = queued.remove(at: i)
    absorbed.append(text)
    if absorbed.count > Self.queuedLimit { absorbed.removeFirst() }
    apply([
      "type": "attachment", "uuid": .string(uuid), "timestamp": .string(ts),
      "attachment": [
        "type": "queued_command", "commandMode": "prompt", "origin": ["kind": "human"], "prompt": .string(text),
      ],
    ])
  }

  private static func fileRow(type: String, uuid: String?, ts: String, content: HcJSON?) -> [String: HcJSON] {
    var row: [String: HcJSON] = [
      "type": .string(type), "timestamp": .string(ts),
      "message": ["role": .string(type), "content": content ?? .null],
    ]
    if let uuid { row["uuid"] = .string(uuid) }
    return row
  }

  /// 用户行的正文：全是文字块时拼成字符串（文件里是字符串）；带图片等别的块时原样（文件里也是块数组）。
  /// 用换行拼，与 Mods 旧路配原文的拼法（register.js 的 contentText）相同。
  private static func promptContent(_ content: HcJSON?) -> HcJSON? {
    guard let blocks = content?.array, !blocks.isEmpty,
      blocks.allSatisfy({ $0["type"]?.string == "text" && $0["text"]?.string != nil })
    else { return content }
    return .string(plainText(content))
  }

  /// 字符串正文，或块数组里文字块拼起来的文本。
  private static func plainText(_ content: HcJSON?) -> String {
    switch content {
    case .string(let s): s
    case .array(let blocks):
      blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
    default: ""
    }
  }
}

/// 整串 → 协议：取最后 limit 条（limit <= 0 = 全部），more = 前面还有。
func projectedList(_ entries: [ProjectedEntry], limit: Int) -> Bridge_V1_ProjectedList {
  let tail = limit > 0 ? entries.suffix(limit) : entries[...]
  return .with {
    $0.entries = tail.map(toProto)
    $0.more = tail.count < entries.count
  }
}

func toProto(_ entry: ProjectedEntry) -> Bridge_V1_ProjectedEntry {
  .with {
    $0.id = entry.id
    $0.ts = entry.ts
    switch entry.kind {
    case .user(let text): $0.user = .with { $0.text = text }
    case .assistant(let parts): $0.assistant = .with { $0.parts = parts.map(toProto) }
    }
  }
}

/// 整串里的一条：稳定编号 + 怎么画。
struct ProjectedEntry: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// 用户气泡：你说的原文
    case user(String)
    /// AI 块：正文 / 思考 / 工具卡，按在文件里的先后
    case assistant([ChatPart])
  }

  /// 这一条第一行的 uuid（排队附件取附件行自己的）
  let id: String
  /// 第一行的时间戳，只用于显示
  let ts: String
  var kind: Kind
}