import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// omp 的提问（`ask` 工具的入参：一张 HTML 表单，或旧格式的提问列表）解析后的形态（agent-adapters 09）。omp 的原生框照它自己解析出来的
/// 表单画，手机上的答案要靠按键落进那个框里，所以这里照 omp 的解析规矩（`tools/html-form/parse.ts`，19.4.7）读出「哪几行、高亮在哪」，
/// 但**只收保守的一小部分**：恰好一道题的单选 / 多选 / 下拉 / 文本框。收不了的不猜，给原文、让去 Mac 上答（``macOnly``）——
/// 数错一行就是替人选错一项。omp 压根没弹框（入参里没有表单）= 没有这个提问（``OmpQuestion/read(args:)`` 给 nil），不出卡。
///
/// 易碎逻辑：认不出的形状一律落到「去 Mac」，不报错。
enum OmpQuestionForm: Sendable, Equatable {

  /// 恰好一道题，手机上答得了。
  struct Answerable: Sendable, Equatable {
    /// 这道题的问题，与 omp 原生框里写的同一个算法算出来（控件自己的标签 → 紧挨在前面的那段文字 → 这一组的小标题 → 名字）。
    var question: String
    /// 问题之外的说明：omp 让模型把决策依据写进表单（段落 / 列表 / 表格 / 代码块），这里收成纯文字；没有 = 空串。
    var context: String
    var field: OmpQuestionField
  }

  /// 手机上答不了：原文（表单的文字，标签去掉）+ 去 Mac。`why` 只进日志。
  struct MacOnly: Sendable, Equatable {
    var raw: String
    var why: String
  }

  case answerable(Answerable)
  case macOnly(MacOnly)

  /// 原文与说明最多留多少字（超了截断，标一个「…」）。
  static let textLimit = 4000

  /// 手机上答得了（恰好一道题）。
  var isAnswerable: Bool {
    if case .answerable = self { return true }
    return false
  }

  /// omp 的 `recoverAskHtml`：字符串照用，`html` 字段，或者旧格式的 `questions` 列表拼成一张表单。
  /// `ask` 的入参里表单的那段 HTML（`recoverAskHtml`）：整个入参是字符串、`html` 字段，或旧格式的 `questions` 列表；都没有 = nil。
  static func html(of args: HcJSON?) -> String? {
    guard let args else { return nil }
    if let bare = args.string { return bare }
    guard let fields = args.object else { return nil }
    if let html = fields["html"]?.string { return html }
    if let questions = fields["questions"]?.array, !questions.isEmpty { return legacyQuestionsHtml(questions) }
    return nil
  }

  /// omp 的 `legacyQuestionsHtml`：每个问题一个 `<fieldset>`，选项文字当 `value`，`recommended` 是预选；没有选项的给一个文本域。
  static func legacyQuestionsHtml(_ questions: [HcJSON]) -> String? {
    var fieldsets: [String] = []
    for (index, item) in questions.enumerated() {
      guard let question = item["question"]?.string else { return nil }
      let id = item["id"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "q\(index + 1)"
      let kind = item["multi"]?.bool == true ? "checkbox" : "radio"
      let options = item["options"]?.array ?? []
      var inputs: [String] = []
      for (optionIndex, option) in options.enumerated() {
        let label = option.string ?? option["label"]?.string
        guard let label else { return nil }
        let description = option["description"]?.string.map { " — \(escape($0))" } ?? ""
        let checked = item["recommended"]?.intValue == optionIndex ? " checked" : ""
        inputs.append(
          "<label><input type=\"\(kind)\" name=\"\(escape(id))\" value=\"\(escape(label))\"\(checked)> "
            + "\(escape(label))\(description)</label>")
      }
      let control = inputs.isEmpty ? "<textarea name=\"\(escape(id))\"></textarea>" : inputs.joined()
      fieldsets.append("<fieldset><legend>\(escape(question))</legend>\(control)</fieldset>")
    }
    return "<form>\(fieldsets.joined())</form>"
  }

  private static func escape(_ text: String) -> String {
    var out = ""
    for ch in text {
      switch ch {
      case "&": out += "&amp;"
      case "<": out += "&lt;"
      case ">": out += "&gt;"
      case "\"": out += "&quot;"
      case "'": out += "&#39;"
      default: out.append(ch)
      }
    }
    return out
  }

  // MARK: - 收不收

  /// 收不收：恰好一道题的单选 / 多选 / 下拉 / 文本框答得了，其余一律去 Mac（原因只进日志）。
  static func decide(_ built: Built, raw: String) -> OmpQuestionForm {
    func no(_ why: String) -> OmpQuestionForm { .macOnly(MacOnly(raw: clip(raw), why: why)) }
    if built.cards { return no("表单里有 <booldeck> 卡片") }
    if built.decisionMatrix { return no("表单里的表格带着控件") }
    guard built.fields.count == 1, let field = built.fields.first else {
      return no("表单里有 \(built.fields.count) 道题，手机上只答恰好一道题的")
    }
    guard !field.name.isEmpty else { return no("控件没有名字，答了 omp 也不收") }

    let question = built.question(ofFieldAt: 0)
    let context = clip(built.context(excluding: question))
    switch field.kind {
    case .text(let value):
      return .answerable(Answerable(question: question, context: context, field: .text(prefilled: value)))
    case .choice(let options, let multi, let select, let other):
      guard !options.isEmpty else { return no("这道题一个选项都没有") }
      guard !options.contains(where: \.disabled) else { return no("这道题有置灰的选项，位次数不准") }
      let labels = options.map(\.label)
      guard Set(labels).count == labels.count else { return no("这道题有两个选项的文字一样，手机上分不清") }
      return .answerable(
        Answerable(
          question: question, context: context,
          field: .choice(options: options, multi: multi, dropdown: select && !multi, other: other)))
    }
  }

  static func clip(_ text: String) -> String {
    text.count <= textLimit ? text : String(text.prefix(textLimit)) + "…"
  }

  // MARK: - 原文

  /// 表单的纯文字（给「去 Mac」的卡看）：块与块之间换行，选项前带记号。
  static func plainText(_ form: HtmlLite.Element) -> String {
    let breaks: Set<String> = [
      "address", "article", "aside", "blockquote", "dd", "details", "div", "dl", "dt", "fieldset", "figcaption",
      "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "label", "legend", "li", "main",
      "nav", "ol", "option", "p", "pre", "section", "summary", "table", "tbody", "td", "tfoot", "th", "thead", "tr",
      "ul", "hr",
    ]
    let skipped: Set<String> = [
      "button", "head", "iframe", "link", "meta", "noscript", "script", "style", "template", "title", "svg",
    ]
    // 一块一行：块与块之间另起一行（`lineBreak`），块里面的文字原样攒着、最后照 HTML 的规矩收空白
    var lines: [String] = []
    var line = ""
    func lineBreak() {
      lines.append(line)
      line = ""
    }
    func walk(_ nodes: [HtmlLite.Node]) {
      for node in nodes {
        switch node {
        case .text(let text):
          line += text
        case .element(let element):
          if skipped.contains(element.name) { continue }
          let block = breaks.contains(element.name)
          if block || element.name == "br" { lineBreak() }
          switch element.name {
          case "input":
            let type = (element.attr("type") ?? "text").lowercased()
            if type == "radio" || type == "checkbox" { line += type == "radio" ? "○ " : "☐ " }
          case "select":
            for option in element.all("option") where option.name == "option" {
              lineBreak()
              line += "‹ " + HtmlLite.flatten(option.textContent) + " ›"
            }
            lineBreak()
          default:
            walk(element.children)
          }
          if block { lineBreak() }
        }
      }
    }
    walk(form.children)
    lineBreak()
    return clip(lines.map(HtmlLite.flatten).filter { !$0.isEmpty }.joined(separator: "\n"))
  }
}

/// omp 的一个提问（agent-adapters 09）：`ask` 的入参读出来的三样东西。omp 压根没弹框（入参里没有表单）= 没有这个提问。
struct OmpQuestion: Sendable, Equatable {
  /// 手机上答得了（恰好一道题），还是答不了（去 Mac）。
  var form: OmpQuestionForm
  /// 表单的纯文字：答不了的卡显示它；答得了的表单认不准 omp 开的是不是它时，卡也退成它。
  var raw: String
  /// omp 开着这道题的原生框时报给 hc 的提示文字：第一个有名字的控件的问题，照 omp 报出去时的规矩收过
  /// （``statusLine(_:)``）。卡片（`<booldeck>`）是另一套算法，算不出 = nil。
  var statusMessage: String?

  /// omp 的 `msg` 上限（字节，`encodeMsg`）：超了截到上限减 3、补一个省略号。
  static let statusLineLimit = 2048

  /// 读 `ask` 的入参。omp 的规矩：一个有名控件都没有、也没有卡片，它直接回一句错误、不弹框 → nil。
  static func read(args: HcJSON?) -> OmpQuestion? {
    guard let html = OmpQuestionForm.html(of: args) else { return nil }
    let document = HtmlLite.parse(html)
    let form = document.first("form") ?? document
    let built = FormBuilder.build(form)
    guard !built.fields.isEmpty || built.cards else { return nil }
    let raw = OmpQuestionForm.plainText(form)
    return OmpQuestion(
      form: OmpQuestionForm.decide(built, raw: raw), raw: OmpQuestionForm.clip(raw),
      statusMessage: built.cards
        ? nil : built.fields.firstIndex { !$0.name.isEmpty }.map { statusLine(built.question(ofFieldAt: $0)) })
  }

  /// 一道题的问题 → omp 开着原生框时报给 hc 的那行字（`encodeMsg`）：控制字符去掉、空白收成空格、两头修齐、超长截断。
  static func statusLine(_ question: String) -> String {
    var line = ""
    for ch in HtmlLite.flatten(question) where !CharacterSet.controlCharacters.contains(ch.unicodeScalars.first ?? " ") {
      line.append(ch)
    }
    let limit = statusLineLimit
    guard line.utf8.count > limit else { return line }
    var head = ""
    var bytes = 0
    for ch in line {
      let size = ch.utf8.count
      guard bytes + size <= limit - 3 else { break }
      head.append(ch)
      bytes += size
    }
    return head + "…"
  }

}

// MARK: - 一道题与按键

/// 提问里手机上答得了的那一道题。
enum OmpQuestionField: Sendable, Equatable {
  struct Option: Sendable, Equatable {
    var value: String
    var label: String
    var checked: Bool
    var disabled: Bool
  }

  /// 一组单选 / 复选，或一个 `<select>`。`dropdown` = 单选的下拉（一行、用 ←/→ 换）；`other` = omp 在最后一行自动加的
  /// 「Other: type your own」。
  case choice(options: [Option], multi: Bool, dropdown: Bool, other: Bool)
  /// 文本框；`prefilled` 是表单预填的文字（没有 = 空串）。
  case text(prefilled: String)

  /// 填空最多打多少个字。
  static let textLengthLimit = 256

  /// 手机的作答（选项的文字，或填的文字；二选一）→ 发给 omp 的按键与 omp 那头应当收到的答案。对不上这道题 → INVALID_ARGUMENT。
  func plan(labels: [String], text: String) throws -> OmpQuestionKeys {
    switch self {
    case .choice(let options, let multi, let dropdown, let other):
      let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      if !labels.isEmpty, !typed.isEmpty { throw Self.invalid("要么选选项、要么填文字") }
      if typed.isEmpty {
        return try pick(labels, options: options, multi: multi, dropdown: dropdown)
      }
      guard other, !dropdown else { throw Self.invalid("这道题只能从列出的选项里选") }
      return try typeOther(typed, options: options, multi: multi)
    case .text(let prefilled):
      guard labels.isEmpty else { throw Self.invalid("这道题要填文字，不能选") }
      return try typeText(text, prefilled: prefilled)
    }
  }

  private func pick(_ labels: [String], options: [Option], multi: Bool, dropdown: Bool) throws -> OmpQuestionKeys {
    let known = options.map(\.label)
    let chosen = Set(labels)
    guard !labels.isEmpty else { throw Self.invalid("还没选") }
    guard chosen.count == labels.count, chosen.isSubset(of: Set(known)) else {
      throw Self.invalid("选项不在列表里或重复")
    }
    guard multi || labels.count == 1 else { throw Self.invalid("这是单选") }
    let target = known.filter(chosen.contains).compactMap { known.firstIndex(of: $0) }
    let expected = multi && options.count > 1 ? target.map { options[$0].label }.joined(separator: ", ") : options[target[0]].label
    // 高亮起点：下拉与单选取预选的那一项（单选预选了几个算最后一个），多选取第一个预选的；都没有 = 第一项
    let checked = options.indices.filter { options[$0].checked }
    let initial = dropdown ? (checked.first ?? 0) : multi ? (checked.first ?? 0) : (checked.last ?? 0)

    if dropdown {
      let moves = target[0] > initial
        ? Array(repeating: "right", count: target[0] - initial)
        : Array(repeating: "left", count: initial - target[0])
      return OmpQuestionKeys(steps: [moves, ["enter"]].filter { !$0.isEmpty }, expected: expected)
    }
    if !multi {
      let moves = Self.moves(from: initial, to: target[0])
      return OmpQuestionKeys(steps: [moves, ["enter"]].filter { !$0.isEmpty }, expected: expected)
    }
    // 多选：要与预选的合成手机选的那一组，所以「选中状态要变」的才按空格，从上到下各按一次；最后 Tab 到提交行
    var step: [String] = []
    var row = initial
    for index in options.indices where target.contains(index) != options[index].checked {
      step += Self.moves(from: row, to: index)
      step.append("space")
      row = index
    }
    return OmpQuestionKeys(steps: [step, ["tab"], ["enter"]].filter { !$0.isEmpty }, expected: expected)
  }

  private func typeOther(_ typed: String, options: [Option], multi: Bool) throws -> OmpQuestionKeys {
    let keys = try Self.typing(typed)
    let row = options.count
    let checked = options.indices.filter { options[$0].checked }
    let initial = multi ? (checked.first ?? 0) : (checked.last ?? 0)
    // omp 把填的文字当一个值：正好等于某个选项的 value 时显示那个选项的文字，否则是「Other: <文字>」
    let expected = options.first(where: { $0.value == typed })?.label ?? "Other: \(typed)"
    var step = [String]()
    var at = initial
    // 多选时在 Other 行打字不取消预选的选项（omp 的规矩；单选会自己取消）。手机上答的是「只填了文字」：先把预选的从上到下逐个取消，
    // 不然 omp 把预选的也一起收下
    if multi {
      for index in checked {
        step += Self.moves(from: at, to: index)
        step.append("space")
        at = index
      }
    }
    step += Self.moves(from: at, to: row)
    var steps = [[String]]()
    if !step.isEmpty { steps.append(step) }
    steps.append(keys)
    // 单选：在 Other 行上回车就是选中并提交（实测）；多选：Tab 到提交行再回车（实测）
    steps.append(contentsOf: multi ? [["tab"], ["enter"]] : [["enter"]])
    return OmpQuestionKeys(steps: steps, expected: expected)
  }

  private func typeText(_ text: String, prefilled: String) throws -> OmpQuestionKeys {
    if text == prefilled { return OmpQuestionKeys(steps: [["enter"]], expected: text) }
    var steps = [[String]]()
    // 光标停在预填文字的开头：先一个一个往后删掉，再从头打
    if !prefilled.isEmpty { steps.append(Array(repeating: "delete", count: prefilled.count)) }
    steps.append(try Self.typing(text))
    steps.append(["enter"])
    return OmpQuestionKeys(steps: steps, expected: text)
  }

  /// 从 `from` 行移到 `to` 行的上下键（一行一个）。
  private static func moves(from: Int, to: Int) -> [String] {
    to > from ? Array(repeating: "down", count: to - from) : Array(repeating: "up", count: from - to)
  }

  /// `hc keys` 打得进去的字 → 键名；其余打不进去。
  static func keyName(for character: Character) -> String? {
    switch character {
    case "a"..."z", "0"..."9", "`", "-", "=", "[", "]", ";", "'", ",", ".", "/": String(character)
    case "A"..."Z": "shift+" + String(character).lowercased()
    case " ": "space"
    case "\\": "backslash"
    default: nil
    }
  }

  /// 一段文字 → 键名。有打不进去的字（中文、要按 shift 的符号、换行……）→ INVALID_ARGUMENT，说明是哪几个。
  private static func typing(_ text: String) throws -> [String] {
    guard text.count <= textLengthLimit else { throw invalid("太长了，最多 \(textLengthLimit) 个字") }
    var seen: Set<Character> = []
    let lost = text.filter { keyName(for: $0) == nil && seen.insert($0).inserted }.prefix(10).map(Self.describe)
    guard lost.isEmpty else {
      throw invalid(
        "omp 的原生框只能一个键一个键地打，「\(lost.joined(separator: "」「"))」打不进去：只能用英文、数字、空格和 "
          + "` - = [ ] ; ' , . / \\")
    }
    return text.map { keyName(for: $0)! }
  }

  /// 报错里怎么称呼一个字：换行、制表符这类看不见的说成词。
  private static func describe(_ character: Character) -> String {
    switch character {
    case "\n", "\r", "\r\n": "换行"
    case "\t": "制表符"
    case let other where other.unicodeScalars.allSatisfy({ CharacterSet.controlCharacters.contains($0) }): "控制字符"
    default: String(character)
    }
  }

  private static func invalid(_ reason: String) -> RPCError {
    RPCError(code: .invalidArgument, message: "bad_request: 这道题答不了：\(reason)")
  }
}

/// 手机的一道题的作答 → 发给 omp 的按键，与 omp 那头应当收到的答案。
struct OmpQuestionKeys: Sendable, Equatable {
  /// 每一步一批键（一次 `hc keys`），步与步之间核对提问还开着（卡还挂着、hc 报「需要你」且是提问）；最后一步是提交的回车。
  var steps: [[String]]
  /// omp 这次 `ask` 调用的结果里 `details.answers[0].answer` 应当是这个（选项的文字、`Other: <文字>` 或填的文字）。
  var expected: String
}

extension OmpQuestionForm.Answerable {

  /// 手机上的选择题卡：一道题，选项照 omp 的行序（填空没有选项，答案走文字）；说明是表单里问题之外的话。
  var card: Bridge_V1_Question {
    .with {
      $0.question = question
      $0.context = context
      if case .choice(let options, let multi, _, _) = field {
        $0.options = options.map { option in .with { $0.label = option.label } }
        $0.multiSelect = multi
      }
    }
  }
}
