import Foundation
import HerdrBridgeKitProto

/// 工具调用详情的一段（tool-detail）。
struct ToolDetailSection: Equatable, Sendable {
  /// 怎么画：正文（等宽文字）、改动（统一差异，逐行按 + / - 着色）、失败（小标题用失败色）、说明（次级色的一两行）。
  enum Kind: Equatable, Sendable {
    case text
    case diff
    case failure
    case note
  }

  var kind: Kind
  /// 标题：命令 / 文件 / 参数 / 输出 / 错误输出 / 改动 / 内容 / 结果 / 失败 / 说明
  var title: String
  /// 正文全文（超长的留头尾，中间一行「…（中间省略 N 字）…」）
  var text: String
  /// 正文中间省略了多少字（0 = 没省略）
  var omitted: Int
}

/// 一次工具调用的完整详情（tool-detail）：先「它干了什么」、后结果，按先后分段；手机只照着画。
struct ToolDetailValue: Equatable, Sendable {
  var name: String
  /// 与卡片上同一句摘要
  var summary: String
  /// nil = 结果还没到
  var ok: Bool?
  var sections: [ToolDetailSection]
}

/// 一次调用的两行（投影层记的编号）：调用那一行、结果那一行（还没到 = nil）。
struct ToolRowRef: Equatable, Sendable {
  var call: String
  var result: String?

  /// 这一行（文件里的样子）带不带工具调用或工具结果：建按引用取行的索引用（出卡的调用；外壳工具不出卡、不记）。
  static func rowHasToolBlocks(_ row: [String: HcJSON]) -> Bool {
    guard row["isSidechain"]?.bool != true, let blocks = row["message"]?["content"]?.array else { return false }
    return blocks.contains { block in
      switch block["type"]?.string {
      case "tool_use": return !replShellTools.contains(block["name"]?.string ?? "")
      case "tool_result": return true
      default: return false
      }
    }
  }
}

// MARK: - 拼装

/// 每段正文的上限（字）：超了留头 4.5 万 + 尾 1.5 万。Bash 输出 Claude 自己截在 3 万字左右，碰不到上限；只有整文件读写会。
let detailSectionLimit = 60_000
let detailSectionHead = 45_000
let detailSectionTail = 15_000

/// 文件类工具：入参只出文件路径（规格只点了这三件；NotebookEdit 等仍按入参逐字段出）。
private let fileTools: Set<String> = ["Read", "Edit", "Write"]

/// 结果那一行里这次调用的东西：tool_result 块与行顶层的 `toolUseResult`。
struct ToolResultRow {
  var isError: Bool
  var content: HcJSON?
  var toolUseResult: HcJSON?
}

/// 拼出一次调用的详情（tool-detail，纯函数）：`name` / `input` 是调用块（tool_use）的，`result` 是结果那一行的，nil = 结果还没到。
///
/// 分段规则（spec `.scratch/tool-detail/spec.md`「bridge」）：
/// - 先「它干了什么」：Bash → 命令；Read / Edit / Write → 文件路径；其余 → 入参逐字段排版（见 `readableText`）。
/// - 结果还没到 → 不出结果段。失败 → 一段「失败」，正文是 tool_result 的全文（Code Mode 下成功的结果 `content` 为空、
///   真结果在 `toolUseResult`；失败的没有 `toolUseResult`，`content` 是错误全文）。
/// - 成功：带 `stdout` 的是命令类 → 「输出」+「错误输出」（非空才出），另存了文件再加一段「说明」；Write 新建 → 「内容」；
///   带 `structuredPatch` 的 → 「改动」（带 `@@` 行头的统一差异）；Read 的文本 → 「内容」，图片等非文本 → 一段「说明」；
///   其余 → 「结果」：字符串照给、文字块数组拼文字、对象 / 数组逐字段。
/// - 没有 `toolUseResult` 而 `content` 非空（Skill 的「Launching skill」、别的形状）→ 「结果」= content 全文。
/// - 形状不全时安静降级：结果里缺的字段不出、不拿占位符凑（工具名跟卡片同一个规则，见 `toolDetail(id:ref:)`）。
func makeToolDetail(name: String, input: HcJSON?, result: ToolResultRow?) -> ToolDetailValue {
  var sections = whatItDid(name: name, input: input)
  var ok: Bool?
  if let result {
    ok = !result.isError
    if result.isError {
      sections += section(.failure, "失败", resultText(content: result.content))
    } else {
      sections += outcome(toolUseResult: result.toolUseResult, content: result.content)
    }
  }
  return ToolDetailValue(name: name, summary: toolSummary(name: name, input: input), ok: ok, sections: sections)
}

private func whatItDid(name: String, input: HcJSON?) -> [ToolDetailSection] {
  let input = input ?? .object([:])
  if name == "Bash" { return section(.text, "命令", input["command"]?.string) }
  if fileTools.contains(name) {
    return section(.text, "文件", input["file_path"]?.string ?? input["path"]?.string)
  }
  return section(.text, "参数", readableText(input))
}

private func outcome(toolUseResult: HcJSON?, content: HcJSON?) -> [ToolDetailSection] {
  if case .object(let fields)? = toolUseResult {
    if let stdout = fields["stdout"]?.string {
      var sections = section(.text, "输出", stdout) + section(.text, "错误输出", fields["stderr"]?.string)
      if let path = fields["persistedOutputPath"]?.string {
        let size = fields["persistedOutputSize"]?.double.map { "（\(grouped(Int($0))) 字节）" } ?? ""
        sections += section(.note, "说明", "输出太大，完整内容\(size)存在 Mac 上：\(path)")
      }
      return sections
    }
    if fields["type"]?.string == "create" { return section(.text, "内容", fields["content"]?.string) }
    if let hunks = fields["structuredPatch"]?.array { return section(.diff, "改动", unifiedDiff(hunks)) }
    if let file = fields["file"]?.object {
      if fields["type"]?.string == "text" { return section(.text, "内容", file["content"]?.string) }
      return section(.note, "说明", fileNote(file, kind: fields["type"]?.string))
    }
  }
  return section(.text, "结果", readableText(toolUseResult) ?? resultText(content: content))
}

/// 一段；正文为空就不出。超长的留头尾。
private func section(_ kind: ToolDetailSection.Kind, _ title: String, _ text: String?) -> [ToolDetailSection] {
  guard let text, !text.isEmpty else { return [] }
  let (kept, omitted) = clipped(text)
  return [ToolDetailSection(kind: kind, title: title, text: kept, omitted: omitted)]
}

/// 超过上限的正文：留头 `detailSectionHead` + 一行「…（中间省略 N 字）…」+ 尾 `detailSectionTail`，交出省略了多少字。
private func clipped(_ text: String) -> (text: String, omitted: Int) {
  let count = text.count
  guard count > detailSectionLimit else { return (text, 0) }
  let omitted = count - detailSectionHead - detailSectionTail
  return (
    String(text.prefix(detailSectionHead)) + "\n…（中间省略 \(grouped(omitted)) 字）…\n" + String(text.suffix(detailSectionTail)),
    omitted
  )
}

/// `structuredPatch`（diff 包的形状，每块的 lines 不带 `@@` 行头）→ 带行头的统一差异；行头的四个数缺任何一个就只给行。
private func unifiedDiff(_ hunks: [HcJSON]) -> String {
  hunks.flatMap { hunk -> [String] in
    let lines = (hunk["lines"]?.array ?? []).compactMap(\.string).filter { !$0.hasPrefix("@@") }
    guard let oldStart = whole(hunk["oldStart"]), let oldLines = whole(hunk["oldLines"]),
      let newStart = whole(hunk["newStart"]), let newLines = whole(hunk["newLines"])
    else { return lines }
    return ["@@ -\(oldStart),\(oldLines) +\(newStart),\(newLines) @@"] + lines
  }.joined(separator: "\n")
}

/// Read 到的不是文本：图片说格式、尺寸、大小（base64 不出；图片本身在对话里，message-model 08）；别的非文本只有类型
/// （真实形状没有采到，缺的字段不出）。
private func fileNote(_ file: [String: HcJSON], kind: String?) -> String {
  // 图片的 file.type 是格式（image/png）；别的（PDF 等）只有外层的类型；都没有就说「非文本文件」
  var note = (file["type"]?.string ?? kind).map { "文件类型 \($0)" } ?? "非文本文件"
  if let size = file["dimensions"]?.object, let width = size["originalWidth"]?.double,
    let height = size["originalHeight"]?.double
  {
    note += "，\(Int(width))×\(Int(height))"
  }
  if let bytes = file["originalSize"]?.double { note += "，\(grouped(Int(bytes))) 字节" }
  if kind == "image" { note += "（图片在对话里）" }
  return note
}

// MARK: - 通用排版

/// 一个结果值的可读排版：字符串照给；文字块数组（`[{type:"text",text}]`）拼文字；对象 / 对象数组逐字段；数字、布尔照给。
/// 空（空串、空对象、空数组、null）→ nil。
func readableText(_ value: HcJSON?) -> String? {
  guard let value else { return nil }
  switch value {
  case .string(let s): return s.isEmpty ? nil : s
  case .object(let fields): return fields.isEmpty ? nil : renderFields(fields, indent: 0)
  case .array(let items):
    if items.isEmpty { return nil }
    if let texts = textBlocks(items) { return texts.joined(separator: "\n") }
    return items.compactMap { readableText($0) }.joined(separator: "\n")
  case .number(let d): return numberText(d)
  case .bool(let b): return b ? "true" : "false"
  case .null: return nil
  }
}

/// 对象逐字段，每行一个 `键: 值`。字符串不带换行的写在同一行，带的另起一行缩进；嵌套对象另起一行缩进；
/// 对象数组每个一块、首行以「- 」起头；其余（数字、布尔、标量数组）给紧凑 JSON。键名排序（字典不保序）。
private func renderFields(_ fields: [String: HcJSON], indent: Int) -> String {
  let pad = String(repeating: "  ", count: indent)
  return fields.keys.sorted().map { key in
    let line = "\(pad)\(key):"
    switch fields[key]! {
    case .string(let s):
      return s.contains("\n") ? line + "\n" + indented(s, pad + "  ") : line + " \(s)"
    case .object(let nested):
      return line + "\n" + renderFields(nested, indent: indent + 1)
    case .array(let items) where textBlocks(items) != nil:
      return line + "\n" + indented(textBlocks(items)!.joined(separator: "\n"), pad + "  ")
    case .array(let items) where !items.isEmpty && items.allSatisfy({ $0.object != nil }):
      let inner = pad + "  "
      let bullets = items.map { item -> String in
        renderFields(item.object!, indent: indent + 1).split(separator: "\n", omittingEmptySubsequences: false)
          .enumerated()
          .map { pair in
            let body = pair.element.dropFirst(inner.count)
            return pair.offset == 0 ? inner + "- " + body : inner + "  " + body
          }
          .joined(separator: "\n")
      }
      return line + "\n" + bullets.joined(separator: "\n")
    case let other:
      return line + " \(String(decoding: other.encoded(), as: UTF8.self))"
    }
  }.joined(separator: "\n")
}

private func indented(_ text: String, _ pad: String) -> String {
  text.split(separator: "\n", omittingEmptySubsequences: false).map { pad + $0 }.joined(separator: "\n")
}

/// 文字块数组里各个块的文字；不全是文字块 → nil。
private func textBlocks(_ items: [HcJSON]) -> [String]? {
  let texts = items.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
  return texts.count == items.count ? texts : nil
}

private func whole(_ value: HcJSON?) -> Int? {
  value?.double.flatMap { Int(exactly: $0) }
}

private func numberText(_ d: Double) -> String {
  d.rounded() == d && abs(d) < 1e15 ? String(Int64(d)) : String(d)
}

/// 千分位：219995 → 219,995。
private func grouped(_ n: Int) -> String {
  var out = ""
  for (i, digit) in String(n).reversed().enumerated() {
    if i > 0 && i % 3 == 0 { out.append(",") }
    out.append(digit)
  }
  return String(out.reversed())
}

// MARK: - 从会话文件取

extension ProjectedFileSource {

  /// 取一次调用的详情（tool-detail）：调用那一行里找这个调用号的 tool_use 块；结果已到（`ref.result`）就在结果那一行里找它的
  /// tool_result 块与行顶层的 `toolUseResult`。调用那一行不在、或结果那一行还没写进文件 → nil；取到的行核对过编号。
  func toolDetail(id: String, ref: ToolRowRef) throws -> ToolDetailValue? {
    guard let callRow = try row(ref.call), let call = block("tool_use", id: id, in: callRow) else { return nil }
    var result: ToolResultRow?
    if let resultUuid = ref.result {
      guard let resultRow = try row(resultUuid), let block = block("tool_result", id: id, in: resultRow) else { return nil }
      result = ToolResultRow(
        isError: block["is_error"]?.bool == true, content: block["content"], toolUseResult: resultRow["toolUseResult"])
    }
    // 工具名跟卡片同一个规则（`TranscriptProjection.visiblePart`）：没有名字的块记作「?」
    return makeToolDetail(name: call["name"]?.string ?? "?", input: call["input"], result: result)
  }

  /// 这一行 message.content 里这一种、带这个调用号的块（tool_use 的 `id` / tool_result 的 `tool_use_id`）。
  private func block(_ type: String, id: String, in row: [String: HcJSON]) -> HcJSON? {
    (row["message"]?["content"]?.array ?? []).first { block in
      block["type"]?.string == type && (block["id"]?.string ?? block["tool_use_id"]?.string) == id
    }
  }
}

func toProto(_ detail: ToolDetailValue) -> Bridge_V1_ProjectedToolDetailReply {
  .with {
    $0.name = detail.name
    $0.summary = detail.summary
    if let ok = detail.ok { $0.ok = ok }
    $0.sections = detail.sections.map { section in
      .with {
        switch section.kind {
        case .text: $0.kind = .text
        case .diff: $0.kind = .diff
        case .failure: $0.kind = .failure
        case .note: $0.kind = .note
        }
        $0.title = section.title
        $0.text = section.text
        $0.omitted = Int64(section.omitted)
      }
    }
  }
}
