import Foundation

/// 会话记录里几样字段的读法，投影层、Claude 词典、omp 词典、Agent 视图、实时会话台共用：tool_use 摘要与 tool_result 预览的生成规则
/// （移植 summarize.ts，技术方案 §4.2）、「你说的话」的口径、正文的读法、模型 / effort / 上下文用量。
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

/// 工具结果的预览（截 500 字）：读文件与 Mods 实时两条路同一份截断规则。
func toolResultPreview(_ text: String) -> String {
  truncate(text, limit: previewLimit)
}

func truncate(_ s: String, limit: Int) -> String {
  s.count > limit ? String(s.prefix(limit)) + "…" : s
}

/// 一条记录是不是「用户输入」：type=user、非 sidechain、非 isMeta、不是后台任务通知、content 为
/// 字符串且剥掉系统标签后非空——返回剥好的正文，否则 nil。投影层的用户气泡与 state_since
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
  if peerMessageSender(content) != nil { return nil }
  // 后台任务完成通知：宿主以 user 身份写进 transcript，正文是 <task-notification> 块，外面还包着
  // 一段「[SYSTEM NOTIFICATION…]」说明——整条都不是用户说的话（2026-11-28 pad 真机：原样成了用户气泡）
  if content.contains("<task-notification>") { return nil }
  let text = stripSystemTags(content)
  return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
}

/// 别的会话、队友发来的消息：Claude Code 以 user 身份写进会话（队友那种连 isMeta 与来源都不带），开头是固定结构——
/// 可有可无的一句说明、紧接着带发送者的标签（一条里可以有好几段）、收尾标签之后要么没有字、要么是 Claude Code 加的
/// 一段说明（`peerMessageFootnotes`）。返回（第一个）发送者；不是这种消息 → nil。
/// 只认整条都是这个结构：你自己话里引用这些字样、贴一段再接着往下说，都不算。
func peerMessageSender(_ content: String) -> String? {
  var rest = Substring(content)
  let preamble = "Another Claude session sent a message:\n"
  if rest.hasPrefix(preamble) { rest = rest.dropFirst(preamble.count) }
  for (tag, attribute) in [("teammate-message", "teammate_id"), ("agent-message", "from")] {
    let open = "<\(tag) \(attribute)=\""
    guard rest.hasPrefix(open), let close = rest.range(of: "</\(tag)>", options: .backwards) else { continue }
    let tail = rest[close.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    guard tail.isEmpty || peerMessageFootnotes.contains(where: tail.hasPrefix) else { continue }
    let sender = rest.dropFirst(open.count).prefix { $0 != "\"" }
    return sender.isEmpty ? nil : String(sender)
  }
  return nil
}

/// Claude Code 在队友消息后面加的那段说明的固定开头，按标签种类各一种（2026-12-26 本机 1229 条实测，没有第三种）。
/// 认整句开头而不是认字样：接着说的话里提到「Claude session」的，还是你说的。
private let peerMessageFootnotes = [
  "This came from another Claude session",
  "That \"other Claude session\" is an agent",
]

/// 正文的文字（字符串正文，或块数组里文字块拼起来的文本，用换行拼）；别的形状 → 空串。
func plainText(_ content: HcJSON?) -> String {
  switch content {
  case .string(let s): s
  case .array(let blocks):
    blocks.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n")
  default: ""
  }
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

/// 模型号写成人看的样子（`claude-opus-5-6` → `Opus 5.6`，日期尾巴与 `[1m]` 不写）；认不出的原样给。
func modelDisplayName(_ model: String) -> String {
  let pattern = #/(?:claude-)?(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d{1,2}))?(?:[-@]\d{8})?(?:\[1m\])?/#
  guard let match = model.wholeMatch(of: pattern) else { return model }
  let (_, family, major, minor) = match.output
  return "\(family.capitalized) \(major)" + (minor.map { ".\($0)" } ?? "")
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
/// 表对照本机 Claude Code 内置模型能力表与真实状态栏核定（2026-12-01；5.6 据官方模型页，2027-01-01）：
/// - 5 系（含以后的小版本）/ opus-4-7 / opus-4-8 以及带 `[1m]` 后缀 = 1,000,000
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
  // 5 系至今都是 100 万，按系列认：逐个列的话，每出一个小版本手机上的上下文环就灰一次
  if base.range(of: #"^(opus|sonnet|haiku|fable|mythos)-5(-\d{1,2})?$"#, options: .regularExpression) != nil {
    return 1_000_000
  }
  switch base {
  case "opus-4-8", "opus-4-7":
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
