import Foundation

/// tool_use 摘要与 tool_result 预览的生成规则（移植 summarize.ts，技术方案 §4.2）。
let summaryLimit = 80
let previewLimit = 500

/// 一行可折叠的工具摘要：Bash 取 description/command，文件类工具取文件名，其余用工具名。
func toolSummary(name: String, input: HcJSON?) -> String {
  let inp = input ?? .object([:])
  if name == "Bash" {
    let picked = inp["description"]?.string ?? inp["command"]?.string
    return truncate(picked ?? name, limit: summaryLimit)
  }
  if let filePath = inp["file_path"]?.string ?? inp["path"]?.string ?? inp["notebook_path"]?.string {
    return filePath.split(separator: "/").last.map(String.init) ?? filePath
  }
  return name
}

/// REPL 模式的外壳工具（GLOSSARY「外壳工具与合成行」）：模型调 REPL 跑一段脚本、调 Poll 等它的结果，脚本里真正的
/// 工具调用由引擎补写成「合成行」（`message.model` 是 `<synthetic>`）。外壳本身不出卡——卡片上只有真正的工具（mods-live-channel 06，
/// 用户 2026-12-01 定；历史与实时同一口径）。外壳的结果因此也挂不上任何卡。
let replShellTools: Set<String> = ["REPL", "Poll"]

/// thinking 文本 → 前 2000 字符+…（05 票；折叠卡展开要能看实质内容）。
func truncateThinking(_ s: String) -> String {
  s.count > 2_000 ? String(s.prefix(2_000)) + "…" : s
}

/// tool_result.content（字符串或 [{type:"text",text}] 数组）→ 正文全文
/// （预览截 500 字；任务编号要从全文开头读）。
func resultText(content: HcJSON?) -> String {
  switch content {
  case .string(let s): s
  case .array(let blocks):
    blocks.map { block in
      block["type"]?.string == "text" ? (block["text"]?.string ?? "") : ""
    }.joined(separator: "\n")
  default: ""
  }
}

/// 工具结果的预览（截 500 字）：旧归一化与投影层同一份截断规则。
func toolResultPreview(_ text: String) -> String {
  truncate(text, limit: previewLimit)
}

private func truncate(_ s: String, limit: Int) -> String {
  s.count > limit ? String(s.prefix(limit)) + "…" : s
}

/// Claude 会话 jsonl 记录 → 归一化 ChatMsg（移植 normalize.ts，技术方案 §4.2）。
/// 独立易碎模块：格式没有公开约定，未知记录类型一律静默跳过，永不抛错。
///
/// 规则：
/// - user 且 content 是字符串 → user 气泡（剥离 command-name/system-reminder 等系统标签）
/// - user 数组里的 tool_result → 挂回对应 tool_use（按 tool_use_id）；数组里的 text 块是
///   系统注入（skill 展开等），跳过
/// - assistant 按 message.id 合并多行 block（thinking 跳过），消息 id 取首条记录 uuid
/// - isSidechain 子 agent 对话、未知 type（attachment/mode/ai-title/…）全部跳过
public func normalizeRecords(_ lines: [String], terminal: String) -> [ChatMsg] {
  normalizeIndexed(lines, terminal: terminal).messages
}

/// 一条记录若「开」一条消息，返回它所属消息组的键；不开消息的记录（tool_result / isMeta 的
/// user、未知类型、坏行、sidechain）返回 nil。与 ``normalizeIndexed`` 的建消息条件同源——
/// 倒读分页靠它计组，两边口径必须一致（stateless-bridge 05，spike 01 分组规则）。
/// 翻页逐行调用它，所以自己排空：剥系统标签会产生延迟释放对象。
func messageGroupKey(_ line: String) -> String? {
  autoreleasepool {
    guard mayBeChatRecord(line.utf8) else { return nil }  // 非 user / assistant 的记录不开消息
    guard let r = HcJSON.parse(Data(line.utf8))?.object else { return nil }
    return messageGroupKey(record: r)
  }
}

/// 已解析记录的分组键，不经预筛——预筛的契约测试拿它当基准，所以不设 private。
func messageGroupKey(record r: [String: HcJSON]) -> String? {
  if r["isSidechain"]?.bool == true { return nil }
  let message = r["message"]
  switch r["type"]?.string {
  case "user":
    guard userInputText(r) != nil else { return nil }
    return "u:" + (r["uuid"]?.string ?? line(r))
  case "assistant":
    guard case .array? = message?["content"] else { return nil }
    return "a:" + (message?["id"]?.string ?? r["uuid"]?.string ?? line(r))
  default:
    return nil
  }
}

/// 无 id 的记录：用整条记录当键（不与别的记录合并）。
private func line(_ r: [String: HcJSON]) -> String {
  String(decoding: HcJSON.object(r).encoded(), as: UTF8.self)
}

/// ``normalizeRecords`` 加上每条消息首条记录在 lines 里的下标（分页切点）。
func normalizeIndexed(_ lines: [String], terminal: String) -> (messages: [ChatMsg], firstLines: [Int]) {
  var normalizer = TranscriptNormalizer(terminal: terminal)
  for (index, line) in lines.enumerated() { normalizer.feed(line.utf8, mark: index) }
  return (normalizer.messages, normalizer.marks)
}

/// 归一化的可恢复状态：逐条喂入完整记录，随时可取当前消息。整读
/// （``readWholeTranscript``）与倒读分页（``normalizeIndexed``）共用它——合并规则只有这一份。
struct TranscriptNormalizer {
  private let terminal: String
  private var messageIndexById: [String: Int] = [:]  // message.id → messages 下标
  private var partIndexByToolUseId: [String: (msg: Int, part: Int)] = [:]
  /// 归一化消息；marks 与之一一对应（每条消息首条记录的标记，由喂入方定：行下标或字节偏移）
  private(set) var messages: [ChatMsg] = []
  private(set) var marks: [Int] = []

  init(terminal: String) {
    self.terminal = terminal
  }

  /// 这个调用号的工具调用已经在某条消息里了（那一行已落盘）。
  func hasTool(_ toolUseId: String) -> Bool {
    partIndexByToolUseId[toolUseId] != nil
  }

  /// 喂一条完整记录（一行的 UTF-8 字节）。无关类型的行（请求体、文件快照…）在解析前就筛掉，
  /// 坏行解析失败同样跳过——两者都不会动到消息。
  mutating func feed(_ bytes: some Collection<UInt8>, mark: Int) {
    autoreleasepool {
      guard mayBeChatRecord(bytes), let record = HcJSON.parse(Data(bytes))?.object else { return }
      apply(record, mark: mark)
    }
  }

  /// 一条已解析的记录并入现有消息（``normalizeRecords`` 列的规则全在这里）。不经预筛——
  /// 预筛的契约测试拿它当基准，所以不设 private。
  /// 返回这次动到的消息在 `messages` 里的下标（新建的，或被追加内容 / 回填结果的那条）；这条记录
  /// 没动任何消息（未知类型、sidechain、结果先于调用）返回 nil。实时会话台靠它知道该发哪条消息的落盘取代。
  @discardableResult
  mutating func apply(_ r: [String: HcJSON], mark: Int) -> Int? {
    if r["isSidechain"]?.bool == true { return nil }
    let type = r["type"]?.string
    let message = r["message"]

    if type == "user", let message {
      if let text = userInputText(r) {
        marks.append(mark)
        messages.append(ChatMsg(
          id: r["uuid"]?.string ?? UUID().uuidString,
          terminal: terminal,
          role: .user,
          ts: r["timestamp"]?.string ?? "",
          parts: [.text(text)],
          queued: r["promptSource"]?.string == "queued" ? true : nil
        ))
        return messages.count - 1
      }
      var touched: Int?
      if case .array(let blocks)? = message["content"] {
        for block in blocks {
          if let attached = attachToolResult(block, partIndexByToolUseId: &partIndexByToolUseId, messages: &messages) {
            touched = attached
          }
        }
      }
      return touched
    }

    if type == "assistant", let message, case .array(let content)? = message["content"] {
      let key = message["id"]?.string ?? r["uuid"]?.string ?? UUID().uuidString
      var index = messageIndexById[key]
      if index == nil {
        marks.append(mark)
        messages.append(ChatMsg(
          id: r["uuid"]?.string ?? UUID().uuidString,
          terminal: terminal,
          role: .assistant,
          ts: r["timestamp"]?.string ?? "",
          parts: []
        ))
        index = messages.count - 1
        messageIndexById[key] = index
      }
      for block in content {
        let blockType = block["type"]?.string
        if blockType == "text" {
          messages[index!].parts.append(.text(block["text"]?.string ?? ""))
        } else if blockType == "thinking" {
          // 05 票：思考块透传（此前跳过）；text 截 2000、signature 忽略、无时长
          let text = block["thinking"]?.string ?? ""
          if !text.isEmpty {
            messages[index!].parts.append(.reasoning(ChatThinking(text: truncateThinking(text))))
          }
        } else if blockType == "tool_use" {
          let name = block["name"]?.string ?? "?"
          if replShellTools.contains(name) { continue }
          let call = ChatToolCall(
            toolUseId: block["id"]?.string ?? UUID().uuidString,
            name: name,
            summary: toolSummary(name: name, input: block["input"]),
            task: taskChange(name: name, input: block["input"])
          )
          messages[index!].parts.append(.tool(call))
          partIndexByToolUseId[call.toolUseId] = (index!, messages[index!].parts.count - 1)
        }
        // thinking 等其他 block：跳过
      }
      return index
    }
    // 未知 type：跳过
    return nil
  }
}

/// 把一个 tool_result 块挂回对应的工具调用；返回被回填的消息下标，没挂上（非 tool_result、
/// 结果先于调用或来自被过滤的 sidechain）返回 nil。
private func attachToolResult(
  _ block: HcJSON,
  partIndexByToolUseId: inout [String: (msg: Int, part: Int)],
  messages: inout [ChatMsg]
) -> Int? {
  guard block["type"]?.string == "tool_result",
    let toolUseId = block["tool_use_id"]?.string,
    let target = partIndexByToolUseId[toolUseId]
  else {
    return nil
  }
  guard case .tool(var call) = messages[target.msg].parts[target.part] else { return nil }
  let text = resultText(content: block["content"])
  call.result = ChatToolResult(ok: block["is_error"]?.bool != true, preview: toolResultPreview(text))
  // TaskCreate 的编号只在结果文本里，到这里才凑齐；认不出就保持没有编号（不上线）
  if case .created(nil, let title, let description)? = call.task, let id = createdTaskId(text) {
    call.task = .created(id: id, title: title, description: description)
  }
  messages[target.msg].parts[target.part] = .tool(call)
  return target.msg
}

/// 一条记录是不是「用户输入」：type=user、非 sidechain、非 isMeta、不是后台任务通知、content 为
/// 字符串且剥掉系统标签后非空——返回剥好的正文，否则 nil。normalize 的 user 气泡与 state_since
/// 的轮起点共用此口径。
func userInputText(_ r: [String: HcJSON]) -> String? {
  guard
    r["isSidechain"]?.bool != true,
    r["isMeta"]?.bool != true,  // 系统注入（图片元信息、local-command-caveat 等），不是用户说的话
    r["type"]?.string == "user",
    case .string(let content)? = r["message"]?["content"]
  else { return nil }
  return spokenText(content)
}

/// 一段用户原文里「你说的话」：剥掉系统标签后的正文；剥完是空的、或整条是后台任务通知，就不是你说的话（nil）。
/// 历史（`userInputText`）与实时（Mods 报来的输入，mods-live-channel 05）共用这一个口径。
func spokenText(_ content: String) -> String? {
  // 后台任务完成通知：宿主以 user 身份写进 transcript，正文是 <task-notification> 块，外面还包着
  // 一段「[SYSTEM NOTIFICATION…]」说明——整条都不是用户说的话（2026-11-28 pad 真机：原样成了用户气泡）
  if content.contains("<task-notification>") { return nil }
  let text = stripSystemTags(content)
  return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
}

/// 一条记录是不是「这个会话的助手消息」、用的什么模型：type=assistant、非 sidechain（子 agent 的
/// 对话不算这个会话的模型）、message.model 去掉 claude- 前缀（`claude-opus-5-5` → `opus-5-5`）。
/// 宿主自己合成的助手记录（API 出错提示、「No response requested.」）model 是 `<synthetic>`——
/// 尖括号包着的都是占位符，不算模型名，调用方接着往前找。
func assistantModel(_ r: [String: HcJSON]) -> String? {
  guard
    r["isSidechain"]?.bool != true,
    r["type"]?.string == "assistant",
    let model = r["message"]?["model"]?.string,
    !model.isEmpty, !model.hasPrefix("<")
  else { return nil }
  return model.hasPrefix("claude-") ? String(model.dropFirst("claude-".count)) : model
}

/// 一条非 sidechain 记录里带的推理强度（effort，如 "low" / "medium" / "high"）。空串或缺失归 nil。
func recordEffort(_ r: [String: HcJSON]) -> String? {
  guard r["isSidechain"]?.bool != true else { return nil }
  guard let effort = r["effort"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !effort.isEmpty else {
    return nil
  }
  return effort
}

/// 最近一条真实助手消息的上下文已用 token 数：input_tokens + cache_creation_input_tokens + cache_read_input_tokens
/// （不含 output_tokens，与 Claude Code 状态栏 / claude-hud 同口径）。跳过 sidechain 与 `<synthetic>` 合成行。
func assistantContextUsed(_ r: [String: HcJSON]) -> Int64? {
  guard
    assistantModel(r) != nil,
    let usage = r["message"]?["usage"]?.object
  else { return nil }
  let input = usage["input_tokens"]?.int64 ?? 0
  let cacheCreate = usage["cache_creation_input_tokens"]?.int64 ?? 0
  let cacheRead = usage["cache_read_input_tokens"]?.int64 ?? 0
  return max(0, input + cacheCreate + cacheRead)
}

/// 按模型短名（已去掉 `claude-` 前缀）查上下文窗口大小；查不到为 0（客户端不显示进度条）。
/// 表对照本机 Claude Code 内置模型能力表与真实状态栏核定（2026-12-01）：
/// - 5.x / opus-4-7 / opus-4-8 / fable-5* / mythos-5* 以及带 `[1m]` 后缀 = 1,000,000
/// - 4.0–4.6 系默认 = 200,000
public func contextWindowTokens(forModel model: String) -> Int64 {
  let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  guard !trimmed.isEmpty else { return 0 }
  if trimmed.contains("[1m]") { return 1_000_000 }
  let strippedPrefix = trimmed.hasPrefix("claude-") ? String(trimmed.dropFirst("claude-".count)) : trimmed
  // 剥掉日期版本尾巴（如 opus-4-5-20251101 / sonnet-4-5@20250929）
  let base = strippedPrefix.replacingOccurrences(
    of: #"[-@]\d{8}$"#, with: "", options: .regularExpression
  )
  switch base {
  case "opus-5-5", "opus-5", "opus-4-8", "opus-4-7",
    "sonnet-5-5", "sonnet-5",
    "haiku-5-5",
    "fable-5", "fable-5-1", "fable-5-2",
    "mythos-5", "mythos-5-1", "mythos-5-2":
    return 1_000_000
  case "opus-4-6", "opus-4-5", "opus-4-1", "opus-4-0", "opus-4",
    "sonnet-4-6", "sonnet-4-5", "sonnet-4-0", "sonnet-4",
    "haiku-4-5":
    return 200_000
  default:
    return 0
  }
}

/// 剥离系统注入标签块，余下内容 trim。
public func stripSystemTags(_ text: String) -> String {
  let regex = try? NSRegularExpression(
    pattern: #"<(command-name|command-message|system-reminder|local-command-stdout|task-notification)>[\s\S]*?</\1>"#
  )
  var result = text
  if let regex {
    result = regex.stringByReplacingMatches(
      in: result, range: NSRange(result.startIndex..., in: result), withTemplate: ""
    )
  }
  return result.trimmingCharacters(in: .whitespacesAndNewlines)
}
