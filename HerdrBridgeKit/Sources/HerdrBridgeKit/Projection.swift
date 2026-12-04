import Foundation
import HerdrBridgeKitProto

/// 投影层（message-model，GLOSSARY「投影」）：中立行序列 → 手机要画的整串。所有 agent 共用这一份画法规矩——
/// 成组、去重、回填、提示行排在哪，只在这里判断；这一行算什么、显不显示归各 agent 的词典（ADR 0001，agent-adapters 03），
/// 读文件的、搬运的、手机都不做判断。
///
/// 纯值类型：从空开始逐行 `apply`，任何时刻的 `entries` 就是到这一行为止的整串。打开会话时整读文件、逐行经词典翻好喂进来
/// （02）；实时一侧（03）把 Mods 原样转发的行经 `apply(mods:)` 还原成会话文件那一行的样子、暂借 Claude 词典翻成中立行接着喂
/// 同一个值——两条路走的是同一份规则（一致性性质测试钉；Mods 的行由词典直接翻是 agent-adapters 04 的事）。
/// 整串只会「末尾加一条」或「按编号改一条」：`takeChanges()` 交出上次以来的这两种变化。
///
/// 规则（spec「显示规则」；先后与分支选择 06 票起——分支归词典，这里按喂进来的先后）：
/// - `user` → 用户气泡（哪些记录是你说的话，词典已经认好）。同一句只出一次：按 `spokenId` 认，对上已出过的就不再出，
///   留在先到的位置。
/// - AI 块（正文、思考、工具卡）按行先后；相邻的 AI 块成一条，用户消息、带工具结果的行、提示行把它断开
///   （同一 `message.id` 被工具结果隔开就是两条；只认结果所属的调用出现过的——Code Mode 的 `script_…` 结果
///   在文件里是附件、在 Mods 那边是工具结果行，两边都不断组）。工具结果回填到它的那张卡上。
/// - 同一编号的行只认第一次。
struct TranscriptProjection: Sendable {
  private(set) var entries: [ProjectedEntry] = []
  /// 已认过的行编号（同一行写了两遍只认第一次）。
  private var seenRows: Set<String> = []
  /// 已出过气泡的「这一句」的编号（中立行的 `spokenId`）。
  private var spokenIds: Set<String> = []
  /// 正在接 AI 块的那一条（下标）；用户消息、工具结果、提示行把它断开。
  private var openAssistant: Int?
  /// 工具调用号 → 它的卡在哪一条的第几块。
  private var toolCards: [String: (entry: Int, part: Int)] = [:]
  /// 出现过的工具调用号（含不出卡的外壳）：结果行只有对得上它们才断开成组。
  private var toolCalls: Set<String> = []

  /// 出过卡的调用号 → 调用所在那一行、结果所在那一行（还没到 = nil）的编号（tool-detail：按引用从会话文件取详情）。
  private(set) var toolRows: [String: ToolRowRef] = [:]
  /// 上次 `takeChanges()` 时整串有几条；之后被改过的旧条目的下标。
  private var reported = 0
  private var touched: Set<Int> = []
  /// 实时一侧：入队了、还没被插入的那几句原文（queue 门报来的，按先后）；已被插入、等 queue 门报「移除」的。
  private var queued: [String] = []
  private var absorbed: [String] = []
  /// 进行中区域（message-model 04）：还没落盘的正文 / 思考 / 工具卡 + 这一轮是否在回复。
  private var liveArea = ProjectedLiveArea()
  /// 上次发给客户端的进行中快照（与 `liveSnapshot` 做差，决定发 `live_delta` 还是 `live_reset`）。
  private var reportedLive = ProjectedLiveSnapshot()
  /// 手动压缩（message-model 06）：command 门送来的 `/compact` 那一行先不接，等 bridge 从会话文件尾部补读到它
  /// （连同它前面 Mods 看不到的边界、摘要），按文件先后接上（`applyTail`）。
  private(set) var tailWanted: ModsRow?
  /// 入队原文最多记几句（转成下一轮却没对上的、引擎自己的排队，不让它无限长）。
  private static let queuedLimit = 32

  init() {}

  /// 一次性投影整串中立行（纯函数入口）。
  static func project(_ rows: [NeutralRow]) -> [ProjectedEntry] {
    var projection = TranscriptProjection()
    for row in rows { projection.apply(row) }
    return projection.entries
  }

  /// 接上一行中立行。同一编号的行只认第一次。
  mutating func apply(_ row: NeutralRow) {
    guard seenRows.insert(row.id).inserted else { return }
    switch row.kind {
    case .user(let text, let images, let spokenId):
      openAssistant = nil
      guard spokenIds.insert(spokenId).inserted else { return }
      entries.append(ProjectedEntry(id: row.id, ts: row.ts, kind: .user(text, images: images)))
    case .assistant(let parts, let landedTools):
      applyAssistant(parts, landed: landedTools, id: row.id, ts: row.ts)
    case .toolResults(let results, let images):
      applyToolResults(results, images: images, id: row.id, ts: row.ts)
    case .notice(let notice):
      appendNotice(notice, id: row.id, ts: row.ts)
    }
  }

  /// 提示行：断开正在接的 AI 块，接在末尾。
  private mutating func appendNotice(_ notice: ProjectedNoticeValue, id: String, ts: String) {
    openAssistant = nil
    entries.append(ProjectedEntry(id: id, ts: ts, kind: .notice(notice)))
  }

  private mutating func applyAssistant(_ parts: [NeutralPart], landed: [String], id: String, ts: String) {
    // 外壳工具不出卡，但它的调用号照样记下：结果行只有对得上出现过的调用才断开成组，进行中区域据此撤掉同号的工具卡
    if !landed.isEmpty {
      toolCalls.formUnion(landed)
      liveArea.toolsLanded(Set(landed))
    }
    for part in parts {
      let shown = Self.chatPart(part)
      let index = assistantEntry(id: id, ts: ts)
      guard case .assistant(var blocks) = entries[index].kind else { continue }
      blocks.append(shown)
      entries[index].kind = .assistant(blocks)
      touched.insert(index)
      if case .tool(let call) = shown {
        toolCards[call.toolUseId] = (index, blocks.count - 1)
        if toolRows[call.toolUseId] == nil { toolRows[call.toolUseId] = ToolRowRef(call: id, result: nil) }
      }
    }
  }

  /// 正在接的那一条；没有就以这一行（编号、时间戳）开一条新的。
  private mutating func assistantEntry(id: String, ts: String) -> Int {
    if let open = openAssistant { return open }
    entries.append(ProjectedEntry(id: id, ts: ts, kind: .assistant([])))
    openAssistant = entries.count - 1
    return entries.count - 1
  }

  /// 中立行里的一个 AI 块 → 整串里的一块。思考按历史上的上限截断（05 票；折叠卡展开要能看实质内容）。
  private static func chatPart(_ part: NeutralPart) -> ChatPart {
    switch part {
    case .text(let text): return .text(text)
    case .thinking(let text): return .reasoning(ChatThinking(text: truncateThinking(text)))
    case .tool(let id, let name, let summary, let task):
      return .tool(ChatToolCall(toolUseId: id, name: name, summary: summary, task: task))
    }
  }

  private mutating func applyToolResults(_ results: [NeutralToolResult], images: [ImageRefValue], id: String, ts: String) {
    // 结果行只有对得上出现过的调用才断开成组；带图的（工具看的图）一定出
    guard results.contains(where: { toolCalls.contains($0.toolUseId) }) || !images.isEmpty else { return }
    openAssistant = nil
    for result in results {
      // 结果那一行的编号记到它的调用上（tool-detail）
      toolRows[result.toolUseId]?.result = id
      fillToolCard(result)
    }
    // 工具看的图（08）：接在那次工具调用之后，单独一条只有图的 AI 条目（Code Mode 下在 Poll 的结果里，那张外壳卡不出）
    if !images.isEmpty {
      entries.append(ProjectedEntry(id: id, ts: ts, kind: .assistant(images.map(ChatPart.image))))
    }
  }

  /// 工具结果回填到它的卡（卡不在、或是外壳工具的结果：跳过）。
  private mutating func fillToolCard(_ result: NeutralToolResult) {
    guard let at = toolCards[result.toolUseId],
      case .assistant(var parts) = entries[at.entry].kind,
      case .tool(var call) = parts[at.part]
    else { return }
    call.result = ChatToolResult(ok: result.ok, preview: result.preview)
    if case .created(nil, let title, let description)? = call.task, let number = result.createdTaskId {
      call.task = .created(id: number, title: title, description: description)
    }
    parts[at.part] = .tool(call)
    entries[at.entry].kind = .assistant(parts)
    touched.insert(at.entry)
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
      // 合成行（REPL 层的工具调用、API 出错）认 model：Mods 放在 origin 里，文件放在 message 里
      applyClaude(Self.fileRow(type: "assistant", uuid: row.uuid, ts: ts, content: row.message["content"], model: row.origin["model"]))
    case "command" where Self.isCompactCommand(row) && row.uuid.map { !seenRows.contains($0) } == true:
      // 压缩已完成（01 实测：与文件里边界行的时刻相差约 20 毫秒，文件可能晚写）：这一行等补读时按文件先后接
      tailWanted = row
      return
    case "prompt", "command":
      let content = Self.promptContent(row.message["content"])
      if case .string(let text)? = content, let i = queued.firstIndex(of: text) {
        // 回复中途说的那句没赶上插入、这一轮结束后成了下一轮的开头（01 实测：没有 queue 门事件）
        queued.remove(at: i)
      }
      applyClaude(Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: content))
    case "tool-result":
      applyClaude(Self.fileRow(type: "user", uuid: row.uuid, ts: ts, content: row.message["content"]))
    case "queue":
      queueReported(plainText(row.message["content"]))
    case "delivery":
      delivered(row, ts: ts)
    default:
      break
    }
    // 进行中区域（04 / 05）看同一行：落盘行撤掉它取代的进行中块、上一轮的半截，你说的话的占位按门配对
    liveArea.apply(.row(row))
  }

  /// 补读到的会话文件尾部（到 `/compact` 那一行为止，按文件先后）：只接最后一道压缩边界起的行——Mods 看不到的边界出提示行，
  /// 看得到的按 uuid 只认一次；边界之前 Mods 没送来的行（例如打开后的自动压缩边界）此刻接在末尾位置就错了，留给重开会话。
  /// 补读不到（nil：文件迟迟没写出）就算了——那一行本来就不出条目，提示行等重开会话时出现。
  mutating func applyTail(_ rows: [NeutralRow]?) {
    tailWanted = nil
    let rows = rows ?? []
    guard let boundary = rows.lastIndex(where: { $0.kind == .notice(.compacted) }) else { return }
    for row in rows[boundary...] { apply(row) }
  }

  /// command 门的 `<command-name>/compact</command-name>` 那一行。
  private static func isCompactCommand(_ row: ModsRow) -> Bool {
    plainText(row.message["content"]).contains("<command-name>/compact</command-name>")
  }

  /// 这条 prompt 门的行是不是「你说的话」（用来在用户发下一句时撤掉上一轮留下的半截，与用户气泡同一口径）。
  static func isSpokenPromptRow(_ row: ModsRow) -> Bool {
    guard row.door == "prompt", row.agentId == nil else { return false }
    return ClaudeRowDictionary.isSpokenUserRow(
      fileRow(type: "user", uuid: row.uuid, ts: "", content: promptContent(row.message["content"])))
  }

  /// 新路（message-model 04）统一入口：处理行或流式片段 / 工具 / 心跳 / 轮结束 / 终端结束。
  mutating func apply(_ input: ProjectedInput) {
    switch input {
    case .row(let row):
      apply(mods: row)
    default:
      liveArea.apply(input)
    }
  }

  /// 装入订阅那一刻的进行中快照（打开会话补发全文），顺手记下历史里已落盘的工具调用（同号的卡滤掉）。
  mutating func seedLive(_ area: ProjectedLiveArea) {
    var seeded = area
    seeded.toolsLanded(toolCalls)
    liveArea = seeded
  }

  /// 此刻对外可见的进行中快照（进行中块列表 + 投影层算出的光标锚定）。
  var liveSnapshot: ProjectedLiveSnapshot {
    let visible = liveArea.visibleBlocks
    return ProjectedLiveSnapshot(blocks: visible, cursor: computeCursor(visible: visible))
  }

  /// 首条整串发出时调用：对齐已报告的进行中快照，之后只发增量或变化。
  mutating func syncReportedLive() {
    reportedLive = liveSnapshot
  }

  /// 上次以来进行中区域的变化：纯追加文本（块列表与光标不变）给 `delta`，其余变化给 `reset`，没变给 `none`。
  mutating func takeLiveChange() -> ProjectedLiveChange {
    let current = liveSnapshot
    guard current != reportedLive else { return .none }
    if current.cursor == reportedLive.cursor, current.blocks.count == reportedLive.blocks.count {
      let diffs = current.blocks.indices.filter { current.blocks[$0] != reportedLive.blocks[$0] }
      if diffs.count == 1, let idx = diffs.first {
        let before = reportedLive.blocks[idx]
        let after = current.blocks[idx]
        if before.id == after.id, let added = Self.appendedText(from: before.kind, to: after.kind) {
          reportedLive = current
          return .delta(id: after.id, text: added)
        }
      }
    }
    reportedLive = current
    return .reset(current)
  }

  private static func appendedText(
    from before: ProjectedLiveBlockValue.Kind, to after: ProjectedLiveBlockValue.Kind
  ) -> String? {
    switch (before, after) {
    case (.text(let b), .text(let a)), (.thinking(let b), .thinking(let a)):
      guard a.count > b.count, a.hasPrefix(b) else { return nil }
      return String(a.dropFirst(b.count))
    default:
      return nil
    }
  }

  /// 光标位置（message-model 04）：不在回复 → 不画；在回复时先看进行中末块，没有就看历史末条。
  /// 末项是思考块或工具卡时它们自带微光，不画打字光标（anchor = nil）；末项是用户消息、提示行或空列表时单独一行。
  private func computeCursor(visible: [ProjectedLiveBlockValue]) -> ProjectedCursorValue {
    guard liveArea.turnActive else { return ProjectedCursorValue(replying: false, anchor: nil) }
    // 你说的话的占位（05）排在最后、不是 Claude 在写的地方：光标只看 AI 的进行中块
    if let lastLive = visible.last(where: { if case .user = $0.kind { false } else { true } }) {
      switch lastLive.kind {
      case .text: return ProjectedCursorValue(replying: true, anchor: .liveBlock(lastLive.id))
      case .thinking, .tool, .user: return ProjectedCursorValue(replying: true, anchor: nil)
      }
    }
    guard let last = entries.last else {
      return ProjectedCursorValue(replying: true, anchor: .standalone)
    }
    switch last.kind {
    case .user, .notice:
      return ProjectedCursorValue(replying: true, anchor: .standalone)
    case .assistant(let parts):
      switch parts.last {
      case .text: return ProjectedCursorValue(replying: true, anchor: .entry(last.id))
      case .reasoning, .tool: return ProjectedCursorValue(replying: true, anchor: nil)
      // 末项是工具看的图（08）：图后面没有字可贴，单独一行
      case .image, nil: return ProjectedCursorValue(replying: true, anchor: .standalone)
      }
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
    let rendered = plainText(row.message["content"])
    let candidates = queued.indices.filter { rendered.contains(queued[$0]) }
    guard let i = candidates.max(by: { queued[$0].count < queued[$1].count || (queued[$0].count == queued[$1].count && $0 > $1) })
    else { return }
    let text = queued.remove(at: i)
    absorbed.append(text)
    if absorbed.count > Self.queuedLimit { absorbed.removeFirst() }
    applyClaude([
      "type": "attachment", "uuid": .string(uuid), "timestamp": .string(ts),
      "attachment": [
        "type": "queued_command", "commandMode": "prompt", "origin": ["kind": "human"], "prompt": .string(text),
      ],
    ])
  }

  private static func fileRow(
    type: String, uuid: String?, ts: String, content: HcJSON?, model: HcJSON? = nil
  ) -> [String: HcJSON] {
    var message: [String: HcJSON] = ["role": .string(type), "content": content ?? .null]
    if let model { message["model"] = model }
    var row: [String: HcJSON] = ["type": .string(type), "timestamp": .string(ts), "message": .object(message)]
    if let uuid { row["uuid"] = .string(uuid) }
    return row
  }

  /// 用户行的正文：全是文字块时拼成字符串（文件里是字符串）；带图片等别的块时原样（文件里也是块数组）。
  /// 用换行拼。
  private static func promptContent(_ content: HcJSON?) -> HcJSON? {
    guard let blocks = content?.array, !blocks.isEmpty,
      blocks.allSatisfy({ $0["type"]?.string == "text" && $0["text"]?.string != nil })
    else { return content }
    return .string(plainText(content))
  }

  /// 还原出的会话文件行经 Claude 词典翻成中立行再接；词典丢掉的（不该显示的、认不出编号的）不接。
  private mutating func applyClaude(_ fileRow: [String: HcJSON]) {
    if let neutral = ClaudeRowDictionary.row(fileRow) { apply(neutral) }
  }
}

/// 整串 → 协议：取最后 limit 条（limit <= 0 = 全部），more = 前面还有；附此刻进行中区域与光标（有内容或在回复时带）。
func projectedList(
  _ entries: [ProjectedEntry], limit: Int, live: ProjectedLiveSnapshot = .init()
) -> Bridge_V1_ProjectedList {
  let tail = limit > 0 ? entries.suffix(limit) : entries[...]
  return .with {
    $0.entries = tail.map(toProto)
    $0.more = tail.count < entries.count
    if !live.blocks.isEmpty || live.cursor.replying {
      $0.live = toProto(live)
    }
  }
}

/// 翻页（message-model 07）：整串里编号 `id` 那条之前的至多 `limit` 条（旧 → 新），more = 前面还有。
/// 编号不在整串里（会话已换号、不是这条会话的编号）→ nil。纯函数：取自内存中的整份投影，不读文件。
func projectedPage(_ entries: [ProjectedEntry], before id: String, limit: Int) -> Bridge_V1_ProjectedHistoryReply? {
  guard let end = entries.firstIndex(where: { $0.id == id }) else { return nil }
  let start = max(0, end - limit)
  return .with {
    $0.entries = entries[start..<end].map(toProto)
    $0.more = start > 0
  }
}

func toProto(_ entry: ProjectedEntry) -> Bridge_V1_ProjectedEntry {
  .with {
    $0.id = entry.id
    $0.ts = entry.ts
    switch entry.kind {
    case .user(let text, let images):
      $0.user = .with {
        $0.text = text
        $0.images = images.map(toProto)
      }
    case .assistant(let parts): $0.assistant = .with { $0.parts = parts.map(toProto) }
    case .notice(let notice):
      $0.notice = .with {
        switch notice {
        case .compacted: $0.kind = .compacted
        case .interrupted: $0.kind = .interrupted
        case .apiError(let text):
          $0.kind = .apiError
          $0.text = text
        }
      }
    }
  }
}

func toProto(_ live: ProjectedLiveSnapshot) -> Bridge_V1_ProjectedLiveState {
  .with {
    $0.blocks = live.blocks.map(toProto)
    $0.cursor = toProto(live.cursor)
  }
}

func toProto(_ block: ProjectedLiveBlockValue) -> Bridge_V1_ProjectedLiveBlock {
  .with {
    $0.id = block.id
    switch block.kind {
    case .text(let s): $0.text = s
    case .thinking(let s): $0.thinking = s
    case .tool(let name, let summary):
      $0.tool = .with { $0.name = name; $0.summary = summary }
    case .user(let text, let waiting):
      $0.user = .with { $0.text = text; $0.waiting = waiting }
    }
  }
}

func toProto(_ cursor: ProjectedCursorValue) -> Bridge_V1_ProjectedCursor {
  .with {
    $0.replying = cursor.replying
    switch cursor.anchor {
    case .entry(let id): $0.entryID = id
    case .liveBlock(let id): $0.liveBlockID = id
    case .standalone: $0.standalone = true
    case nil: break
    }
  }
}

// MARK: - 进行中的块与光标（message-model 04）

/// 新路（OpenProjected）的实时输入：实时会话台只原样搬运，所有判断归投影层。
public enum ProjectedInput: Sendable, Equatable {
  case row(ModsRow)
  /// `agentId`（Mods 0.11.0 起）：子代理的片段 / 工具 / 输入带着它原样搬来（nil = 主会话），显不显示归投影层。
  case delta(step: ModsStep, block: Int, kind: ModsBlockKind, text: String, agentId: String? = nil)
  case tool(id: String, name: String, summary: String, agentId: String? = nil)
  /// Mods 手上进行中的各块的全文（每块自带 `agentId`）。
  case hello(blocks: [ModsLiveBlock])
  case turnDone(aborted: Bool)
  case terminalGone
  /// 手机发了一句（message-model 05）：bridge 记下的待落盘的发送；发送没送到终端时撤回它。
  case phoneSent(String)
  case phoneSendFailed(String)
  /// prompt.submit 的原文（05）；`queued` = 事件带着 turnId（回复进行中说的，排队）。Mods 0.11.0 起命令、任务通知、
  /// 子代理的输入也报来——是不是你说的话由投影层判断。
  case promptSubmitted(text: String, queued: Bool, agentId: String? = nil)
}

struct ProjectedLiveBlockValue: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case text(String)
    case thinking(String)
    case tool(name: String, summary: String)
    /// 你说的话还没落盘的占位（05）：`waiting` = 等待中，否则发送中
    case user(text: String, waiting: Bool)
  }

  let id: String
  let kind: Kind
}

struct ProjectedCursorValue: Equatable, Sendable {
  enum Anchor: Equatable, Sendable {
    case entry(String)
    case liveBlock(String)
    case standalone
  }

  var replying = false
  var anchor: Anchor?
}

struct ProjectedLiveSnapshot: Equatable, Sendable {
  var blocks: [ProjectedLiveBlockValue] = []
  var cursor = ProjectedCursorValue()
}

enum ProjectedLiveChange: Equatable, Sendable {
  case none
  case delta(id: String, text: String)
  case reset(ProjectedLiveSnapshot)
}

/// 投影层的进行中区域（纯值类型）：既留在 `TranscriptProjection` 里，也在 `LiveSessions` 的会话条目里留一份
/// 供后来打开会话的流补发全文，两边走的是同一套规则。
struct ProjectedLiveArea: Equatable, Sendable {
  struct Block: Equatable, Sendable {
    var id: String
    var key: ModsBlockKey
    var kind: ModsBlockKind
    /// 到目前为止的全文（hello 对前缀用完整文本，不截）。
    var text: String
    var toolName = ""
    var summary = ""
    /// 上一轮留下的半截（GLOSSARY「进行中的块」）：一轮结束含被打断时已显示却没落盘的（有字的正文 / 思考、工具卡）
    /// 留在屏幕上，直到下一轮开始才撤；期间迟到落盘的正式行照常取代它；心跳不按「Mods 已没有」撤它。
    var leftover = false

    /// 发给手机的文本：思考按历史上限（2000 字 + …）截断，其余原样。
    var shown: String { kind == .thinking ? truncateThinking(text) : text }
  }

  var blocks: [Block] = []
  var nextBlock = 1
  var turnActive = false
  /// 已落盘的工具调用号（主会话 response 门的行里出现过的；投影里还含读文件时的历史）：挡住先落盘后到的
  /// `tool.call` 与 hello 重开工具卡。调用号全会话唯一，不随一轮结束清。
  private(set) var landedTools: Set<String> = []
  /// 你说的话还没落盘的占位（message-model 05）：永远排在 AI 的进行中块之后。
  var pending = PendingUserMessages()

  /// 什么都没有（实时会话台据此判断这份状态能不能清掉）。
  var isEmpty: Bool { blocks.isEmpty && pending.isEmpty }

  /// 对外可见的块：正文出了字才上屏（空正文不占位），思考与工具一开始就上屏；你说的话的占位排在最后。
  var visibleBlocks: [ProjectedLiveBlockValue] {
    let reply = blocks.compactMap { block -> ProjectedLiveBlockValue? in
      switch block.kind {
      case .text: return block.text.isEmpty ? nil : ProjectedLiveBlockValue(id: block.id, kind: .text(block.text))
      case .thinking: return ProjectedLiveBlockValue(id: block.id, kind: .thinking(block.shown))
      case .tool: return ProjectedLiveBlockValue(id: block.id, kind: .tool(name: block.toolName, summary: block.summary))
      }
    }
    return reply + pending.items.map { ProjectedLiveBlockValue(id: $0.id, kind: .user(text: $0.text, waiting: $0.waiting)) }
  }

  mutating func clearLeftovers() {
    blocks.removeAll(where: \.leftover)
  }

  /// 这些工具调用已经落盘：记下来，挂着的同号工具卡撤掉。
  mutating func toolsLanded(_ ids: Set<String>) {
    landedTools.formUnion(ids)
    blocks.removeAll { block in
      if case .tool(let id) = block.key { return ids.contains(id) }
      return false
    }
  }

  /// 进行中区域只放主会话的东西：子代理（带 `agentId`）的片段、工具、输入、hello 里它的块一律不出（Mods 原样报来）。
  mutating func apply(_ input: ProjectedInput) {
    switch input {
    case .delta(let step, let blockIndex, let kind, let text, let agentId):
      guard agentId == nil, kind == .text || kind == .thinking else { return }
      beginTurn()
      let key = ModsBlockKey.response(step: step, block: blockIndex)
      if let i = blocks.firstIndex(where: { $0.key == key }) {
        blocks[i].text += text
      } else {
        append(key: key, kind: kind, text: text)
      }
    case .tool(let id, let name, let summary, let agentId):
      guard agentId == nil else { return }
      beginTurn()
      let key = ModsBlockKey.tool(id)
      guard !blocks.contains(where: { $0.key == key }), !landedTools.contains(id) else { return }
      append(key: key, kind: .tool, text: "", toolName: name, summary: summary)
    case .hello(let all):
      let carried = all.filter { $0.agentId == nil }
      if !carried.isEmpty { turnActive = true }
      let kept = Set(carried.map(\.key))
      blocks.removeAll { !$0.leftover && !kept.contains($0.key) }
      for block in carried {
        if case .tool(let id) = block.key, landedTools.contains(id) { continue }
        if let i = blocks.firstIndex(where: { !$0.leftover && $0.key == block.key }) {
          if block.kind == blocks[i].kind && block.text.hasPrefix(blocks[i].text) {
            blocks[i].text = block.text
            continue
          }
          blocks.remove(at: i)
        }
        append(key: block.key, kind: block.kind, text: block.text, toolName: block.toolName, summary: block.summary)
      }
    case .phoneSent(let text):
      guard Self.isSpeech(text) else { return }
      pending.sent(text, id: takeId(), replying: turnActive)
    case .phoneSendFailed(let text):
      pending.sendFailed(text)
    case .promptSubmitted(let text, let queued, let agentId):
      guard agentId == nil, Self.isSpeech(text) else { return }
      // 编号只在真要新开占位时才用掉
      if pending.submitted(text, queued: queued, id: "b\(nextBlock)") { nextBlock += 1 }
    case .turnDone:
      turnActive = false
      pending.turnEnded()
      blocks = blocks.compactMap { block in
        guard Self.lingers(block) else { return nil }
        var left = block
        left.leftover = true
        return left
      }
    case .terminalGone:
      turnActive = false
      blocks = []
      pending.clear()
    case .row(let row):
      guard row.agentId == nil else { return }
      if row.door == "response" {
        let frontier = Self.frontier(of: row.message) ?? -1
        let calls = Self.toolUseIds(in: row.message)
        landedTools.formUnion(calls)
        blocks.removeAll { block in
          if case .tool(let id) = block.key { return calls.contains(id) }
          return row.step != nil && block.key.step == row.step && Self.order(block.kind) <= frontier
        }
      } else if row.door == "prompt", TranscriptProjection.isSpokenPromptRow(row) {
        clearLeftovers()
        pending.landed(plainText(row.message["content"]))
      } else if row.door == "queue" {
        pending.queueReported(plainText(row.message["content"]))
      } else if row.door == "delivery", row.message["name"]?.string == "queued_command",
        row.origin["kind"]?.string == "composer"
      {
        pending.delivered(rendered: plainText(row.message["content"]))
      }
    }
  }

  /// 一句输入是不是你说的话（才出占位）：以 `/` 开头的命令不落成一句话、挂上就撤不掉；后台任务通知、剥掉系统标签后
  /// 只剩空白的，与历史同一口径（`spokenText`）。
  static func isSpeech(_ text: String) -> Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") && spokenText(text) != nil
  }

  private mutating func beginTurn() {
    // 新的一轮开始：上一轮结束前就挂着、到现在还没配上的占位去掉（兜底，05）
    if !turnActive { pending.turnStarted() }
    turnActive = true
    clearLeftovers()
  }

  private mutating func takeId() -> String {
    defer { nextBlock += 1 }
    return "b\(nextBlock)"
  }

  private mutating func append(
    key: ModsBlockKey, kind: ModsBlockKind, text: String, toolName: String = "", summary: String = ""
  ) {
    blocks.append(Block(id: takeId(), key: key, kind: kind, text: text, toolName: toolName, summary: summary))
  }

  private static func lingers(_ block: Block) -> Bool {
    switch block.kind {
    case .tool: return true
    case .text, .thinking: return !block.text.isEmpty
    }
  }

  private static func order(_ kind: ModsBlockKind) -> Int {
    switch kind {
    case .thinking: return 0
    case .text: return 1
    case .tool: return 2
    }
  }

  private static func frontier(of message: [String: HcJSON]) -> Int? {
    (message["content"]?.array ?? []).compactMap { block -> ModsBlockKind? in
      switch block["type"]?.string {
      case "text": return .text
      case "thinking": return .thinking
      case "tool_use": return .tool
      default: return nil
      }
    }.map(order).max()
  }

  static func toolUseIds(in message: [String: HcJSON]) -> Set<String> {
    Set((message["content"]?.array ?? []).compactMap { block in
      block["type"]?.string == "tool_use" ? block["id"]?.string : nil
    })
  }
}

/// 提示行的种类（message-model 06）。
enum ProjectedNoticeValue: Equatable, Sendable {
  /// 压缩边界：一行「已压缩上下文」
  case compacted
  /// 打断标记：一行「已打断」
  case interrupted
  /// Claude Code 合成的出错行，带原文
  case apiError(String)
}

/// 整串里的一条：稳定编号 + 怎么画。
struct ProjectedEntry: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// 用户气泡：你说的原文，与你粘贴的图片的引用（08）
    case user(String, images: [ImageRefValue] = [])
    /// AI 块：正文 / 思考 / 工具卡，按在文件里的先后
    case assistant([ChatPart])
    /// 提示行（06）：已压缩上下文、打断、API 出错
    case notice(ProjectedNoticeValue)
  }

  /// 这一条第一行的 uuid（排队附件取附件行自己的）
  let id: String
  /// 第一行的时间戳，只用于显示
  let ts: String
  var kind: Kind
}
